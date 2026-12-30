// The system's speech synthesizer as a SpeechEngine, never leaving a failure silent.
import AVFoundation
import ReaderCore

/// How long speech may take to begin.
private let startLimit: Duration = .seconds(3)
/// The system sometimes ignores a stop sent within a few milliseconds of `speak`; none sent 10 ms
/// or more after it was ignored when measured, so no stop is sent sooner than this.
private let earliestStop: Duration = .milliseconds(50)

/// An utterance that can say which request it was, from whatever thread it is reported on.
private final class NumberedUtterance: AVSpeechUtterance {
    let id: Int

    init(_ text: String, id: Int) {
        self.id = id
        super.init(string: text)
    }

    required init?(coder: NSCoder) {
        fatalError("Utterances are never decoded")
    }
}

final class SystemSpeechEngine: NSObject, SpeechEngine {
    var onStart: ((Int) -> Void)?
    var onRange: ((Int, NSRange) -> Void)?
    var onDone: ((Int) -> Void)?
    var onError: ((Int, String) -> Void)?

    private var synthesizer = AVSpeechSynthesizer()
    /// Stopped synthesizers, by the id of what they were saying, until they report its end.
    private var stopping: [Int: AVSpeechSynthesizer] = [:]
    /// Those that have, ready for reuse. None is released: the system can crash delivering a late
    /// report to a synthesizer that has gone.
    private var spares: [AVSpeechSynthesizer] = []
    /// The utterance whose reports count.
    private var currentID: Int?
    private var spokenAt = ContinuousClock.now
    /// How long the current utterance may go without a report once it has started.
    private var silenceLimit = Duration.zero
    private var watchdog: Task<Void, Never>?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    static func installedVoices() -> [VoiceInfo] {
        AVSpeechSynthesisVoice.speechVoices().map {
            VoiceInfo(
                id: $0.identifier, name: $0.name, language: $0.language,
                quality: $0.quality.rawValue)
        }
    }

    func speak(_ text: String, id: Int, voiceID: String, speed: Double) {
        stop()
        guard let voice = AVSpeechSynthesisVoice(identifier: voiceID) else {
            onError?(id, noVoiceMessage)
            return
        }
        let utterance = NumberedUtterance(text, id: id)
        utterance.voice = voice
        utterance.rate = speechRate(forSpeed: speed)
        currentID = id
        // Far longer than the text takes to say, at ten characters a second at 1x.
        silenceLimit = .seconds(10 + Double(text.utf16.count) / (10 * speed))
        watch(for: startLimit, message: "Speech did not start.")
        synthesizer.speak(utterance)
        spokenAt = .now
    }

    /// A synthesizer with something to say is set aside until it ends, so that stopping it, now or
    /// shortly, cannot touch what is spoken next.
    func stop() {
        guard let id = currentID else { return }
        forget()
        stopping[id] = synthesizer
        synthesizer = spares.popLast() ?? AVSpeechSynthesizer()
        synthesizer.delegate = self
        let wait = earliestStop - (.now - spokenAt)
        if wait <= .zero {
            silence(id)
        } else {
            Task {
                try? await Task.sleep(for: wait)
                silence(id)
            }
        }
    }

    private func silence(_ id: Int) {
        stopping[id]?.stopSpeaking(at: .immediate)
    }

    private func forget() {
        currentID = nil
        watchdog?.cancel()
        watchdog = nil
    }

    private func fail(_ message: String) {
        guard let id = currentID else { return }
        stop()
        onError?(id, message)
    }

    /// Fails unless something else is heard within `limit`. Time asleep does not count.
    private func watch(for limit: Duration, message: String) {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: limit, clock: .suspending)
            if !Task.isCancelled { self?.fail(message) }
        }
    }

    private func heardFromCurrent() {
        watch(for: silenceLimit, message: "Speech stopped unexpectedly.")
    }
}

extension SystemSpeechEngine: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance
    ) {
        report(utterance) { engine, id in
            engine.heardFromCurrent()
            engine.onStart?(id)
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        report(utterance) { engine, id in
            engine.heardFromCurrent()
            engine.onRange?(id, characterRange)
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
    ) {
        report(utterance, isEnd: true) { engine, id in
            engine.forget()
            engine.onDone?(id)
        }
    }

    /// Our own stops have already forgotten the utterance, so this one came from elsewhere.
    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
    ) {
        report(utterance, isEnd: true) { engine, id in
            // Its end has been reported, so the synthesizer is not set aside to wait for one.
            engine.forget()
            engine.onError?(id, "Speech was interrupted.")
        }
    }

    /// Hands a report to the main actor, keeping the order of arrival.
    private nonisolated func report(
        _ utterance: AVSpeechUtterance, isEnd: Bool = false,
        _ body: @escaping @MainActor (SystemSpeechEngine, Int) -> Void
    ) {
        guard let id = (utterance as? NumberedUtterance)?.id else { return }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.currentID == id {
                    body(self, id)
                } else if isEnd, let ended = self.stopping.removeValue(forKey: id) {
                    self.spares.append(ended)
                }
            }
        }
    }
}

// Kokoro's offline voices as a SpeechEngine, never leaving a failure silent.
import AVFoundation
import AppKit
import ReaderCore

/// How long making a sentence's sound may take. The first use of a new build takes several
/// seconds, so this is far more than any Mac should need.
private let synthesisLimit: Duration = .seconds(60)
/// How much longer than its sound a sentence may take to play.
private let playbackGrace = 5.0
/// How often the highlight is brought up to date.
private let trackingInterval: Duration = .milliseconds(20)
/// How long the audio output is kept open with nothing to play. While open it stops an idle Mac
/// from sleeping.
private let idleLimit: Duration = .seconds(5)

private let missingMessage = "Kokoro's files are missing. Run its installer again."
private let damagedMessage = "Kokoro's files are damaged. Run its installer again."
private let synthesisMessage = "Kokoro could not speak this text."
private let soundMessage = "The sound could not be played."

final class KokoroSpeechEngine: SpeechEngine {
    var onStart: ((Int) -> Void)?
    var onRange: ((Int, NSRange) -> Void)?
    var onDone: ((Int) -> Void)?
    var onError: ((Int, String) -> Void)?

    private struct Request: Equatable {
        let text, voiceID: String
        let speed: Double
    }

    /// The sentence now being played.
    private struct Playback {
        let speech: KokoroSpeech
        /// The sample the scheduled buffer starts at: not the first after a change of output.
        var from = 0
        /// The sample last known to have been heard.
        var reached = 0
        /// How many of the words have been reported.
        var shown = 0
    }

    private let synthesizer: KokoroSynthesizer
    /// The utterance whose reports count.
    private var currentID: Int?
    private var synthesis: Task<Void, Never>?
    /// Speech made, or being made, before it is asked for.
    private var early: (request: Request, task: Task<KokoroSpeech, any Error>)?
    private var playback: Playback?
    /// Made when there is first something to play.
    private var audio: (engine: AVAudioEngine, player: AVAudioPlayerNode)?
    /// Counts the buffers scheduled, so that the end of an old one is not taken for the current.
    private var run = 0
    private var tracker: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var idle: Task<Void, Never>?

    // `volume` and `audioEngine` are not used by the app, only to measure the engine while muted.
    var volume: Float = 1 {
        didSet { audio?.player.volume = volume }
    }

    /// Nil until something has been played.
    var audioEngine: AVAudioEngine? { audio?.engine }

    init(
        modelURL: URL = KokoroVoiceStore.modelURL,
        voiceURL: @escaping @Sendable (String) -> URL = { KokoroVoiceStore.voiceURL(key: $0) }
    ) {
        synthesizer = KokoroSynthesizer(modelURL: modelURL, voiceURL: voiceURL)
        // Quitting falls silent, then waits for the sentence being made. The token is not kept, as
        // the observer is wanted for as long as the app runs.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self, synthesizer] _ in
            MainActor.assumeIsolated { self?.stop() }
            synthesizer.close()
        }
    }

    func speak(_ text: String, id: Int, voiceID: String, speed: Double) {
        stop()
        guard let key = kokoroVoiceKey(id: voiceID) else {
            onError?(id, noVoiceMessage)
            return
        }
        currentID = id
        let spoken = KokoroText(text)
        guard spoken.hasSpeech else {
            // Kokoro makes a noise of punctuation alone. Reported later, as the next sentence is
            // asked for from inside the report, which would go ever deeper from in here.
            synthesis = Task { [weak self] in self?.skip(id) }
            return
        }
        let ready = takeEarly(Request(text: text, voiceID: voiceID, speed: speed))
        // And as long again as the text takes to say, at ten characters a second at 1x.
        let limit = synthesisLimit + .seconds(Double(text.utf16.count) / (10 * speed))
        watch(for: limit, message: "Speech did not start.")
        synthesis = Task { [weak self, synthesizer] in
            do {
                var speech: KokoroSpeech?
                if let ready {
                    // A failure is left to the second try below to report.
                    speech = await withTaskCancellationHandler {
                        try? await ready.value
                    } onCancel: {
                        ready.cancel()
                    }
                }
                if speech == nil {
                    speech = try await synthesizer.speech(for: spoken, voiceKey: key, speed: speed)
                }
                if let speech { self?.begin(speech, id: id) }
            } catch {
                self?.failed(id, with: error)
            }
        }
    }

    /// Makes the speech for a sentence expected next, so that it can start without a gap. Only the
    /// latest is kept. A jump made while it is being made waits for it, as synthesis cannot be
    /// interrupted.
    func prefetch(_ text: String, voiceID: String, speed: Double) {
        let request = Request(text: text, voiceID: voiceID, speed: speed)
        let spoken = KokoroText(text)
        guard early?.request != request, let key = kokoroVoiceKey(id: voiceID), spoken.hasSpeech
        else { return }
        early?.task.cancel()
        let task = Task { [synthesizer] in
            try await synthesizer.speech(for: spoken, voiceKey: key, speed: speed)
        }
        early = (request, task)
    }

    /// Lets go of speech made early, for when it will not be asked for.
    func dropPrefetched() {
        early?.task.cancel()
        early = nil
    }

    /// Leaves speech made early, as `speak` begins by stopping and then takes it.
    func stop() {
        guard currentID != nil else { return }
        forget()
        audio?.player.stop()
    }

    /// The speech made early for this request. Any other is stale, and dropped.
    private func takeEarly(_ request: Request) -> Task<KokoroSpeech, any Error>? {
        defer { early = nil }
        if early?.request == request { return early?.task }
        early?.task.cancel()
        return nil
    }

    private func forget() {
        currentID = nil
        synthesis?.cancel()
        synthesis = nil
        tracker?.cancel()
        tracker = nil
        watchdog?.cancel()
        watchdog = nil
        playback = nil
        closeWhenIdle()
    }

    private func skip(_ id: Int) {
        guard currentID == id else { return }
        onStart?(id)
        finish(id)
    }

    private func finish(_ id: Int) {
        // A report may stop the speech, so each is checked.
        while currentID == id, let playback, playback.shown < playback.speech.words.count {
            showNextWord(id)
        }
        guard currentID == id else { return }
        forget()
        onDone?(id)
    }

    private func failed(_ id: Int, with error: any Error) {
        guard currentID == id else { return }
        switch error {
        case KokoroFileError.unreadable: fail(missingMessage)
        case is KokoroFileError: fail(damagedMessage)
        default: fail(synthesisMessage)
        }
    }

    private func fail(_ message: String) {
        guard let id = currentID else { return }
        stop()
        // So that the next try opens the output afresh.
        audio?.engine.stop()
        onError?(id, message)
    }

    /// Fails unless cancelled or replaced within `limit`. Time asleep does not count.
    private func watch(for limit: Duration, message: String) {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: limit, clock: .suspending)
            if !Task.isCancelled { self?.fail(message) }
        }
    }

    // MARK: Playing

    private func begin(_ speech: KokoroSpeech, id: Int) {
        guard currentID == id else { return }
        guard !speech.samples.isEmpty else {
            fail(synthesisMessage)
            return
        }
        playback = Playback(speech: speech)
        guard play(from: 0) else { return }
        onStart?(id)
        guard currentID == id else { return }
        tracker = Task { [weak self] in
            while !Task.isCancelled {
                self?.follow(id)
                try? await Task.sleep(for: trackingInterval)
            }
        }
    }

    /// Plays the current sentence from a sample on, or fails.
    private func play(from sample: Int) -> Bool {
        guard let id = currentID, var current = playback else { return false }
        let samples = current.speech.samples
        let first = min(max(sample, 0), samples.count - 1)
        idle?.cancel()
        guard
            let format = AVAudioFormat(
                standardFormatWithSampleRate: KokoroSpeech.sampleRate, channels: 1),
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count - first))
        else {
            fail(soundMessage)
            return false
        }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer {
            buffer.floatChannelData![0].update(
                from: $0.baseAddress! + first, count: samples.count - first)
        }
        // Opened last, as the system may stop the engine at any time.
        guard let (engine, player) = openOutput(format) else {
            fail(soundMessage)
            return false
        }
        // A player left running would count its time from the sentence before.
        player.stop()
        run += 1
        current.from = first
        current.reached = first
        playback = current
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) {
            @Sendable [weak self, run] _ in
            Task { @MainActor in self?.played(run, id: id) }
        }
        // Playing on a stopped engine raises an exception that cannot be caught.
        guard engine.isRunning else {
            fail(soundMessage)
            return false
        }
        player.play()
        let length = Double(samples.count - first) / KokoroSpeech.sampleRate
        watch(for: .seconds(length + playbackGrace), message: "Speech stopped unexpectedly.")
        return true
    }

    /// The audio output, running. Nil if there is none to be had.
    private func openOutput(_ format: AVAudioFormat) -> (AVAudioEngine, AVAudioPlayerNode)? {
        if audio == nil {
            let engine = AVAudioEngine()
            guard hasOutput(engine) else { return nil }
            let player = AVAudioPlayerNode()
            player.volume = volume
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.outputChanged() }
            }
            audio = (engine, player)
        }
        guard let (engine, player) = audio, hasOutput(engine) else { return nil }
        if !engine.isRunning {
            // The mixer keeps an old output's format unless connected again.
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
            do { try engine.start() } catch { return nil }
        }
        return (engine, player)
    }

    /// Connecting, on a Mac with no output at all, raises an exception.
    private func hasOutput(_ engine: AVAudioEngine) -> Bool {
        engine.outputNode.outputFormat(forBus: 0).sampleRate > 0
    }

    /// The system has stopped the engine, as when headphones are plugged in: carry on from the
    /// place reached.
    private func outputChanged() {
        guard let audio else { return }
        audio.player.stop()
        audio.engine.stop()
        if let playback { _ = play(from: playback.reached) }
    }

    private func played(_ finished: Int, id: Int) {
        // An engine that has stopped did not play to the end; `outputChanged` takes over.
        guard finished == run, audio?.engine.isRunning == true else { return }
        finish(id)
    }

    /// Reports the words that have been reached.
    private func follow(_ id: Int) {
        guard currentID == id, var current = playback, let (engine, player) = audio,
            engine.isRunning, let rendered = player.lastRenderTime,
            let time = player.playerTime(forNodeTime: rendered)
        else { return }
        // What is being rendered is heard a little later, by much over Bluetooth.
        let seconds =
            Double(current.from) / KokoroSpeech.sampleRate + Double(time.sampleTime) / time.sampleRate
            - engine.outputNode.presentationLatency
        current.reached = max(current.reached, Int(seconds * KokoroSpeech.sampleRate))
        playback = current
        while currentID == id, let playback, playback.shown < playback.speech.words.count,
            playback.speech.words[playback.shown].time <= seconds
        {
            showNextWord(id)
        }
    }

    private func showNextWord(_ id: Int) {
        guard var current = playback else { return }
        let word = current.speech.words[current.shown]
        current.shown += 1
        playback = current
        onRange?(id, word.range)
    }

    private func closeWhenIdle() {
        idle?.cancel()
        idle = Task { [weak self] in
            try? await Task.sleep(for: idleLimit)
            if !Task.isCancelled { self?.audio?.engine.stop() }
        }
    }
}

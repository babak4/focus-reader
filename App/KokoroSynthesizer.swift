// Turns text into Kokoro's audio, away from the main actor, with the time of each word.
import Foundation
import KokoroSwift
import MLX
import MLXUtilsLibrary
import ReaderCore
import Synchronization

/// How much freed memory MLX keeps to use again. Left alone it grew to 11 GB.
private let cacheLimit = 64 << 20
/// How long quitting waits for work under way, so that a stuck GPU cannot keep the app open.
private let closeLimit = DispatchTimeInterval.seconds(10)

/// A sentence as sound, and when each word of the text it was made from is heard.
struct KokoroSpeech: Sendable {
    static let sampleRate = Double(KokoroTTS.Constants.samplingRate)

    let samples: [Float]
    /// In order of time, in seconds from the start, with UTF-16 ranges.
    let words: [(time: TimeInterval, range: NSRange)]
}

/// Makes speech one request at a time. There should be only one, as the Kokoro package and MLX keep
/// state for the whole process. It has its own queue, so that the seconds of work do not hold up
/// a thread of the shared pool.
actor KokoroSynthesizer {
    private let queue = DispatchSerialQueue(label: "com.focusreader.kokoro", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let closed = Atomic(false)
    private let modelURL: URL
    private let voiceURL: @Sendable (String) -> URL
    private var tts: KokoroTTS?
    private var voices: [String: MLXArray] = [:]

    init(modelURL: URL, voiceURL: @escaping @Sendable (String) -> URL) {
        self.modelURL = modelURL
        self.voiceURL = voiceURL
    }

    /// Lets no more work start, and waits for any under way, up to `closeLimit`. The process
    /// crashes if it ends while MLX is at work.
    nonisolated func close() {
        closed.store(true, ordering: .relaxed)
        let finished = DispatchSemaphore(value: 0)
        queue.async { finished.signal() }
        _ = finished.wait(timeout: .now() + closeLimit)
    }

    private func checkStillWanted() throws {
        try Task.checkCancellation()
        if closed.load(ordering: .relaxed) { throw CancellationError() }
    }

    /// Throws a `KokoroFileError` for a file that is missing or bad. The work cannot be stopped
    /// part way, so cancellation is looked for before it starts.
    func speech(for text: KokoroText, voiceKey: String, speed: Double) throws -> KokoroSpeech {
        try checkStillWanted()
        let tts = try model()
        let voice = try voice(voiceKey)
        // British voices' keys start with "b".
        let language: Language = voiceKey.hasPrefix("b") ? .enGB : .enUS
        let speed = Float(min(max(speed, 0.5), 2))
        let (samples, tokens) = try generate(text.spoken) {
            try tts.generateAudio(voice: voice, language: language, text: $0, speed: speed)
        }
        let duration = Double(samples.count) / KokoroSpeech.sampleRate
        var words: [(time: TimeInterval, range: NSRange)] = []
        for word in wordTimings(for: text.spoken, tokens: tokens, totalDuration: duration) {
            let range = text.sourceRange(of: word.range)
            // The words of a rewrite all stand for the same part of the source.
            if range != words.last?.range { words.append((word.time, range)) }
        }
        return KokoroSpeech(samples: samples, words: words)
    }

    /// Speaks a text too long for the model in two parts, as often as it takes.
    private func generate(
        _ text: String, with make: (String) throws -> ([Float], [MToken]?)
    ) throws -> ([Float], [TimedToken]) {
        try checkStillWanted()
        do {
            let (samples, tokens) = try MLX.withError { try make(text) }
            let timed = (tokens ?? []).compactMap { token -> TimedToken? in
                guard let start = token.start_ts, let end = token.end_ts else { return nil }
                return TimedToken(text: token.text, start: start, end: end)
            }
            return (samples, timed)
        } catch KokoroTTS.KokoroTTSError.tooManyTokens {
            guard let (first, second) = halves(of: text) else {
                throw KokoroTTS.KokoroTTSError.tooManyTokens
            }
            var (samples, tokens) = try generate((text as NSString).substring(with: first), with: make)
            let later = try generate((text as NSString).substring(with: second), with: make)
            let offset = Double(samples.count) / KokoroSpeech.sampleRate
            samples += later.0
            tokens += later.1.map {
                TimedToken(text: $0.text, start: $0.start + offset, end: $0.end + offset)
            }
            return (samples, tokens)
        }
    }

    /// Loaded on first use, and kept. A failed load is tried afresh the next time.
    private func model() throws -> KokoroTTS {
        if let tts { return tts }
        Memory.cacheLimit = cacheLimit
        // The package ends the process on most bad files, so they must not reach it.
        try checkKokoroModel(at: modelURL)
        let loaded = KokoroTTS(modelPath: modelURL, g2p: .misaki)
        tts = loaded
        return loaded
    }

    private func voice(_ key: String) throws -> MLXArray {
        if let voice = voices[key] { return voice }
        let url = voiceURL(key)
        try checkKokoroVoice(at: url)
        do {
            let voice = try MLX.withError {
                let voice = try MLX.loadArray(url: url)
                voice.eval()
                return voice
            }
            guard voice.shape == [510, 1, 256], voice.dtype == .float32 else {
                throw KokoroFileError.damaged
            }
            voices[key] = voice
            return voice
        } catch {
            throw KokoroFileError.damaged
        }
    }
}

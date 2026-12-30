// Apple's voices and Kokoro's behind one SpeechEngine.
import Foundation

public final class HybridSpeechEngine<Kokoro: SpeechEngine>: SpeechEngine {
    public var onStart: ((Int) -> Void)?
    public var onRange: ((Int, NSRange) -> Void)?
    public var onDone: ((Int) -> Void)?
    public var onError: ((Int, String) -> Void)?

    private let makeSystem: () -> any SpeechEngine
    private let makeKokoro: () -> Kokoro
    private let release: (Kokoro) -> Void
    private var madeSystem: (any SpeechEngine)?
    /// Made for the first Kokoro voice, so that a reader without one pays nothing.
    private var madeKokoro: Kokoro?
    /// The engine last asked to speak, and the only one whose reports are passed on.
    private var active: (any SpeechEngine)?

    /// Each engine is made when first needed. `release` is to let go of what Kokoro made early.
    public init(
        system: @escaping () -> any SpeechEngine, kokoro: @escaping () -> Kokoro,
        release: @escaping (Kokoro) -> Void
    ) {
        makeSystem = system
        makeKokoro = kokoro
        self.release = release
    }

    public func speak(_ text: String, id: Int, voiceID: String, speed: Double) {
        let engine: any SpeechEngine
        if voiceID.hasPrefix(kokoroVoicePrefix) {
            engine = kokoro
        } else {
            engine = system
            // Or a sentence of sound would be held for as long as Apple's voice is used.
            if let madeKokoro { release(madeKokoro) }
        }
        // Or the two would be heard at once after a change of voice.
        if engine !== active { active?.stop() }
        active = engine
        engine.speak(text, id: id, voiceID: voiceID, speed: speed)
    }

    public func stop() {
        active?.stop()
    }

    /// Apple's voices start at once, so only Kokoro's are made early.
    public func prefetch(_ text: String, voiceID: String, speed: Double) {
        guard voiceID.hasPrefix(kokoroVoicePrefix) else { return }
        kokoro.prefetch(text, voiceID: voiceID, speed: speed)
    }

    private var system: any SpeechEngine {
        if let madeSystem { return madeSystem }
        let engine = forwarding(makeSystem())
        madeSystem = engine
        return engine
    }

    private var kokoro: Kokoro {
        if let madeKokoro { return madeKokoro }
        let engine = forwarding(makeKokoro())
        madeKokoro = engine
        return engine
    }

    /// Passes on what an engine reports while it is the active one.
    private func forwarding<Engine: SpeechEngine>(_ engine: Engine) -> Engine {
        engine.onStart = { [weak self, weak engine] id in
            if let self, engine === self.active { self.onStart?(id) }
        }
        engine.onRange = { [weak self, weak engine] id, range in
            if let self, engine === self.active { self.onRange?(id, range) }
        }
        engine.onDone = { [weak self, weak engine] id in
            if let self, engine === self.active { self.onDone?(id) }
        }
        engine.onError = { [weak self, weak engine] id, message in
            if let self, engine === self.active { self.onError?(id, message) }
        }
        return engine
    }
}

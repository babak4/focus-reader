// Apple's voices and Kokoro's behind one SpeechEngine.
import Foundation
import ReaderCore

final class HybridSpeechEngine: SpeechEngine {
    var onStart: ((Int) -> Void)?
    var onRange: ((Int, NSRange) -> Void)?
    var onDone: ((Int) -> Void)?
    var onError: ((Int, String) -> Void)?

    private lazy var system = forwarding(SystemSpeechEngine())
    /// Made for the first Kokoro voice, so that a reader without one pays nothing.
    private lazy var kokoro = forwarding(KokoroSpeechEngine())
    /// The engine last asked to speak, and the only one whose reports are passed on.
    private var active: (any SpeechEngine)?

    func speak(_ text: String, id: Int, voiceID: String, speed: Double) {
        let engine: any SpeechEngine = voiceID.hasPrefix(kokoroVoicePrefix) ? kokoro : system
        // Or the two would be heard at once after a change of voice.
        if engine !== active { active?.stop() }
        active = engine
        engine.speak(text, id: id, voiceID: voiceID, speed: speed)
    }

    func stop() {
        active?.stop()
    }

    /// Apple's voices start at once, so only Kokoro's are made early.
    func prefetch(_ text: String, voiceID: String, speed: Double) {
        guard voiceID.hasPrefix(kokoroVoicePrefix) else { return }
        kokoro.prefetch(text, voiceID: voiceID, speed: speed)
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

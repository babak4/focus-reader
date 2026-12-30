import Foundation
import Testing

@testable import ReaderCore

private let apple = "com.apple.voice.compact.en-GB.Daniel"
private let kokoro = "kokoro.en-US.af_heart"

/// A hybrid over two fake engines, keeping what it passes on.
@MainActor private final class Rig {
    let system = FakeEngine()
    let neural = FakeEngine()
    var systemsMade = 0
    var neuralsMade = 0
    var releases = 0
    var reports: [String] = []
    lazy var hybrid = HybridSpeechEngine(
        system: { [unowned self] in
            systemsMade += 1
            return system
        },
        kokoro: { [unowned self] in
            neuralsMade += 1
            return neural
        },
        release: { [unowned self] _ in releases += 1 })

    init() {
        hybrid.onStart = { [unowned self] in reports.append("start \($0)") }
        hybrid.onRange = { [unowned self] id, _ in reports.append("range \(id)") }
        hybrid.onDone = { [unowned self] in reports.append("done \($0)") }
        hybrid.onError = { [unowned self] id, message in reports.append("error \(id) \(message)") }
    }

    func speak(_ id: Int, voiceID: String) {
        hybrid.speak("Some words.", id: id, voiceID: voiceID, speed: 1.5)
    }

    /// Everything an engine can say of an utterance.
    func report(_ engine: FakeEngine, _ id: Int) {
        engine.onStart?(id)
        engine.onRange?(id, NSRange(location: 0, length: 4))
        engine.onDone?(id)
        engine.onError?(id, "failed")
    }
}

@MainActor struct HybridSpeechEngineTests {
    @Test func theVoicesPrefixChoosesTheEngine() {
        let rig = Rig()

        rig.speak(1, voiceID: apple)
        rig.speak(2, voiceID: kokoro)

        #expect(rig.system.spoken.map(\.id) == [1])
        #expect(rig.neural.spoken.map(\.id) == [2])
        #expect(rig.neural.spoken.map(\.text) == ["Some words."])
        #expect(rig.neural.spoken.map(\.voiceID) == [kokoro])
        #expect(rig.neural.spoken.map(\.speed) == [1.5])
    }

    @Test func eachEngineIsMadeOnceAndOnlyWhenFirstNeeded() {
        let rig = Rig()

        rig.hybrid.stop()
        rig.hybrid.prefetch("Next.", voiceID: apple, speed: 1)
        #expect(rig.systemsMade == 0)
        rig.speak(1, voiceID: apple)
        rig.speak(2, voiceID: apple)
        #expect(rig.neuralsMade == 0)
        rig.speak(3, voiceID: kokoro)
        rig.speak(4, voiceID: kokoro)

        #expect(rig.systemsMade == 1)
        #expect(rig.neuralsMade == 1)
    }

    @Test func theOtherEngineIsStoppedBeforeTheNewOneSpeaks() {
        let rig = Rig()
        var stillSpeaking: [Bool] = []
        rig.neural.onSpeak = { [unowned rig] in stillSpeaking.append(rig.system.speaking) }
        rig.system.onSpeak = { [unowned rig] in stillSpeaking.append(rig.neural.speaking) }

        rig.speak(1, voiceID: apple)
        rig.speak(2, voiceID: kokoro)
        rig.speak(3, voiceID: apple)

        #expect(stillSpeaking == [false, false, false])
    }

    @Test func onlyTheActiveEnginesReportsArePassedOn() {
        let rig = Rig()
        rig.speak(1, voiceID: apple)
        rig.speak(2, voiceID: kokoro)

        rig.report(rig.system, 1)
        #expect(rig.reports.isEmpty)
        rig.report(rig.neural, 2)

        #expect(rig.reports == ["start 2", "range 2", "done 2", "error 2 failed"])
    }

    @Test func anErrorReportedFromInsideSpeakIsPassedOn() {
        let rig = Rig()
        rig.neural.missingVoice = kokoro

        rig.speak(1, voiceID: kokoro)

        #expect(rig.reports == ["error 1 \(noVoiceMessage)"])
    }

    @Test func stopReachesOnlyTheActiveEngine() {
        let rig = Rig()
        rig.speak(1, voiceID: apple)
        rig.speak(2, voiceID: kokoro)
        let before = (rig.system.stops, rig.neural.stops)

        rig.hybrid.stop()

        #expect(rig.system.stops == before.0)
        #expect(rig.neural.stops == before.1 + 1)
    }

    @Test func onlyKokoroVoicesArePrefetched() {
        let rig = Rig()
        rig.speak(1, voiceID: kokoro)

        rig.hybrid.prefetch("Apple.", voiceID: apple, speed: 1)
        rig.hybrid.prefetch("Next.", voiceID: kokoro, speed: 2)

        #expect(rig.neural.prefetched.map(\.text) == ["Next."])
        #expect(rig.neural.prefetched.map(\.voiceID) == [kokoro])
        #expect(rig.neural.prefetched.map(\.speed) == [2])
        #expect(rig.system.prefetched.isEmpty)
    }

    @Test func speechMadeEarlyIsLetGoOnASwitchToAnAppleVoice() {
        let rig = Rig()

        rig.speak(1, voiceID: apple)
        #expect(rig.releases == 0)
        rig.speak(2, voiceID: kokoro)
        rig.hybrid.stop()
        #expect(rig.releases == 0)
        rig.speak(3, voiceID: apple)

        #expect(rig.releases == 1)
    }
}

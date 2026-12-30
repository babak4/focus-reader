import Foundation
import Testing

@testable import ReaderCore

/// An engine that says nothing; a test reports what a real one would.
@MainActor final class FakeEngine: SpeechEngine {
    struct Request {
        let text: String
        let id: Int
        let voiceID: String
        let speed: Double
    }

    var onStart: ((Int) -> Void)?
    var onRange: ((Int, NSRange) -> Void)?
    var onDone: ((Int) -> Void)?
    var onError: ((Int, String) -> Void)?

    private(set) var spoken: [Request] = []
    private(set) var speaking = false
    private(set) var stops = 0
    /// Called as `speak` begins, for a test to look around.
    var onSpeak: (() -> Void)?
    /// What was asked to be made early, and how many utterances had been asked for by then.
    private(set) var prefetched: [(text: String, voiceID: String, speed: Double, after: Int)] = []
    /// A voice it cannot find, reported from inside `speak` as the real engine does.
    var missingVoice: String?

    var id: Int { spoken.last!.id }

    func speak(_ text: String, id: Int, voiceID: String, speed: Double) {
        onSpeak?()
        spoken.append(Request(text: text, id: id, voiceID: voiceID, speed: speed))
        speaking = voiceID != missingVoice
        if !speaking { onError?(id, noVoiceMessage) }
    }

    func prefetch(_ text: String, voiceID: String, speed: Double) {
        prefetched.append((text, voiceID, speed, spoken.count))
    }

    func stop() {
        stops += 1
        speaking = false
    }

    func start() {
        onStart?(id)
    }

    /// Reports the first `part` of the current text.
    func range(of part: String) {
        onRange?(id, (spoken.last!.text as NSString).range(of: part))
    }

    func finish() {
        onDone?(id)
    }
}

private let first = "The Mole had been working."
private let second = "“He was very dusty,” said Rat."
private let paragraph = Paragraph(text: "\(first) \(second)")

@MainActor private final class Rig {
    let engine = FakeEngine()
    let pacer: SpeechPacer
    var words: [Int] = []
    var finishes = 0
    var failures: [String] = []

    init(voiceID: String = "voice") {
        pacer = SpeechPacer(engine: engine, voiceID: voiceID, speed: 1.5)
        pacer.onWord = { [unowned self] in words.append($0) }
        pacer.onFinish = { [unowned self] in finishes += 1 }
        pacer.onFailure = { [unowned self] in failures.append($0) }
    }
}

@MainActor struct SpeechPacerTests {
    @Test func eachSentenceIsItsOwnUtterance() {
        let rig = Rig()

        rig.pacer.start(paragraph, fromWord: 0)
        #expect(rig.engine.spoken.map(\.text) == [first])
        rig.engine.finish()

        #expect(rig.engine.spoken.map(\.text) == [first, second])
        #expect(Set(rig.engine.spoken.map(\.id)).count == 2)
        #expect(rig.engine.spoken.map(\.voiceID) == ["voice", "voice"])
        #expect(rig.engine.spoken.map(\.speed) == [1.5, 1.5])
    }

    @Test func aNewVoiceOrSpeedIsUsedFromTheNextUtterance() {
        let rig = Rig()
        rig.pacer.start(paragraph, fromWord: 0)

        rig.pacer.voiceID = "other"
        rig.pacer.speed = 2
        rig.engine.finish()

        #expect(rig.engine.spoken.last?.voiceID == "other")
        #expect(rig.engine.spoken.last?.speed == 2)
    }

    @Test func onlyADifferentVoiceOrSpeedCountsAsAChange() {
        let pacer = Rig().pacer

        #expect(!pacer.use(voiceID: "voice", speed: 1.5))
        #expect(pacer.use(voiceID: "other", speed: 1.5))
        #expect(pacer.use(voiceID: "other", speed: 2))
        #expect(!pacer.use(voiceID: "other", speed: 2))
        #expect(pacer.voiceID == "other")
        #expect(pacer.speed == 2)
    }

    @Test func aSpeedStillBeingChosenIsNotTakenUp() {
        let pacer = Rig().pacer

        #expect(!pacer.use(voiceID: "voice", speed: nil))
        #expect(pacer.use(voiceID: "other", speed: nil))

        #expect(pacer.speed == 1.5)
    }

    @Test func startingInsideASentenceSpeaksTheRestOfIt() {
        let rig = Rig()

        rig.pacer.start(paragraph, fromWord: 2)
        rig.engine.start()
        rig.engine.range(of: "been")

        #expect(rig.engine.spoken.map(\.text) == ["had been working."])
        #expect(rig.words == [2, 3])
    }

    @Test func theFirstWordIsHighlightedWhenSpeechStartsAndOnlyOnce() {
        let rig = Rig()

        rig.pacer.start(paragraph, fromWord: 0)
        #expect(rig.words.isEmpty)
        rig.engine.start()
        #expect(rig.words == [0])
        rig.engine.range(of: "The")

        #expect(rig.words == [0])
    }

    @Test func aRangeMapsToTheWordContainingIt() {
        let rig = Rig()
        rig.pacer.start(paragraph, fromWord: 0)
        rig.engine.finish()
        rig.engine.start()

        // Without the opening quote, and part way into a word.
        rig.engine.range(of: "was")
        rig.engine.range(of: "usty")
        rig.engine.range(of: "Rat")

        #expect(rig.words == [5, 6, 8, 10])
    }

    @Test func aRangeOverTwoWordsHighlightsTheFirst() {
        let rig = Rig()
        rig.pacer.start(paragraph, fromWord: 0)
        rig.engine.start()

        rig.engine.range(of: "had been")

        #expect(rig.words == [0, 2])
    }

    @Test func aRangeThatWouldGoBackIsIgnored() {
        let rig = Rig()
        rig.pacer.start(paragraph, fromWord: 0)
        rig.engine.start()
        rig.engine.range(of: "been")

        rig.engine.range(of: "Mole")
        rig.engine.range(of: "working")

        #expect(rig.words == [0, 3, 4])
    }

    @Test func aRangeFarLongerThanAWordIsIgnored() {
        let long = Paragraph(text: "One two " + String(repeating: "and on ", count: 12) + "end.")
        let rig = Rig()
        rig.pacer.start(long, fromWord: 0)
        rig.engine.start()

        rig.engine.onRange?(rig.engine.id, NSRange(location: 4, length: 61))
        #expect(rig.words == [0])
        rig.engine.onRange?(rig.engine.id, NSRange(location: 4, length: 60))

        #expect(rig.words == [0, 1])
    }

    @Test func aRangeWithNoLocationIsIgnored() {
        let rig = Rig()
        // From a word inside the paragraph, so that the location has something to be added to.
        rig.pacer.start(paragraph, fromWord: 2)
        rig.engine.start()

        rig.engine.onRange?(rig.engine.id, NSRange(location: NSNotFound, length: 0))
        rig.engine.range(of: "been")

        #expect(rig.words == [2, 3])
    }

    @Test func aRangeOfNoRealLengthIsIgnored() {
        let rig = Rig()
        rig.pacer.start(paragraph, fromWord: 0)
        rig.engine.start()

        rig.engine.onRange?(rig.engine.id, NSRange(location: 4, length: NSNotFound))
        rig.engine.range(of: "been")

        #expect(rig.words == [0, 3])
    }

    @Test func aWordTooLongToBeAFaultIsStillHighlighted() {
        // Books join words with hyphens, or run them together, into one of any length.
        let word = String(repeating: "and-so-on-", count: 8)
        let rig = Rig()
        rig.pacer.start(Paragraph(text: "See \(word) now."), fromWord: 0)
        rig.engine.start()

        rig.engine.range(of: word)

        #expect(rig.words == [0, 1])
    }

    @Test func aRangeBeyondTheSentenceIsIgnored() {
        let rig = Rig()
        rig.pacer.start(paragraph, fromWord: 0)
        rig.engine.start()

        rig.engine.onRange?(rig.engine.id, NSRange(location: first.utf16.count + 1, length: 3))

        #expect(rig.words == [0])
    }

    @Test func theNextSentenceIsPrefetchedOnceTheCurrentOneStarts() {
        let rig = Rig()
        rig.pacer.start(paragraph, fromWord: 0)
        #expect(rig.engine.prefetched.isEmpty)

        rig.engine.start()

        #expect(rig.engine.prefetched.map(\.text) == [second])
        #expect(rig.engine.prefetched.map(\.after) == [1])
    }

    @Test func whatIsPrefetchedIsExactlyWhatIsSpokenNext() {
        let third = "“So he was.”"
        let rig = Rig()
        rig.pacer.start(Paragraph(text: "\(first) \(second) \(third)"), fromWord: 2)

        rig.engine.start()
        rig.engine.finish()
        rig.engine.start()
        rig.engine.finish()
        rig.engine.start()

        #expect(rig.engine.prefetched.map(\.text) == [second, third])
        #expect(rig.engine.spoken.dropFirst().map(\.text) == [second, third])
        #expect(rig.engine.prefetched.map(\.voiceID) == ["voice", "voice"])
        #expect(rig.engine.prefetched.map(\.speed) == [1.5, 1.5])
    }

    @Test func aNewVoiceOrSpeedIsPrefetchedAsItWillBeSpoken() {
        let rig = Rig()
        rig.pacer.start(paragraph, fromWord: 0)

        rig.pacer.voiceID = "other"
        rig.pacer.speed = 2
        rig.engine.start()

        #expect(rig.engine.prefetched.map(\.voiceID) == ["other"])
        #expect(rig.engine.prefetched.map(\.speed) == [2])
    }

    @Test func aStartThatNoLongerCountsPrefetchesNothing() {
        let rig = Rig()
        rig.pacer.start(paragraph, fromWord: 0)
        let old = rig.engine.id
        rig.pacer.start(paragraph, fromWord: 0)

        rig.engine.onStart?(old)
        #expect(rig.engine.prefetched.isEmpty)

        rig.pacer.stop()
        rig.engine.start()
        #expect(rig.engine.prefetched.isEmpty)
    }

    @Test func nothingIsPrefetchedWhenTheFirstWordsReportStopsTheVoice() {
        let rig = Rig()
        rig.pacer.onWord = { [unowned rig] _ in rig.pacer.stop() }
        rig.pacer.start(paragraph, fromWord: 0)

        rig.engine.start()

        #expect(rig.engine.prefetched.isEmpty)
    }

    @Test func theLastSentenceEndsWithTheParagraph() {
        let rig = Rig()
        rig.pacer.start(paragraph, fromWord: 0)

        rig.engine.finish()
        #expect(rig.finishes == 0)
        rig.engine.finish()

        #expect(rig.finishes == 1)
        #expect(rig.engine.spoken.count == 2)
    }

    @Test func stoppingSilencesTheEngineAndIgnoresWhatFollows() {
        let rig = Rig()
        rig.pacer.start(paragraph, fromWord: 0)

        rig.pacer.stop()

        #expect(!rig.engine.speaking)
        rig.engine.start()
        rig.engine.range(of: "Mole")
        rig.engine.finish()
        rig.engine.onError?(rig.engine.id, "late")
        #expect(rig.words.isEmpty)
        #expect(rig.finishes == 0)
        #expect(rig.failures.isEmpty)
        #expect(rig.engine.spoken.count == 1)
    }

    @Test func oldUtterancesAreIgnoredAfterTenRapidJumps() {
        let rig = Rig()
        for jump in 0..<10 {
            rig.pacer.start(paragraph, fromWord: jump.isMultiple(of: 2) ? 0 : 5)
        }
        let old = rig.engine.spoken.dropLast().map(\.id)

        for id in old {
            rig.engine.onStart?(id)
            rig.engine.onRange?(id, NSRange(location: 4, length: 4))
            rig.engine.onDone?(id)
            rig.engine.onError?(id, "old")
        }

        #expect(rig.words.isEmpty)
        #expect(rig.finishes == 0)
        #expect(rig.failures.isEmpty)
        #expect(rig.engine.spoken.count == 10)
        #expect(rig.engine.speaking)
        rig.engine.start()
        #expect(rig.words == [5])
    }

    @Test func anErrorFromTheEngineIsAFailure() {
        let rig = Rig()
        rig.pacer.start(paragraph, fromWord: 0)

        rig.engine.onError?(rig.engine.id, "Speech did not start.")
        rig.engine.finish()

        #expect(rig.failures == ["Speech did not start."])
        #expect(!rig.engine.speaking)
        #expect(rig.engine.spoken.count == 1)
    }

    @Test func noVoiceFailsFromStart() {
        let rig = Rig(voiceID: "")

        rig.pacer.start(paragraph, fromWord: 0)

        #expect(rig.failures == ["No voice is available. You can download one in System Settings."])
        #expect(rig.engine.spoken.isEmpty)
    }

    @Test func aVoiceTheEngineCannotFindFailsFromStart() {
        let rig = Rig(voiceID: "gone")
        rig.engine.missingVoice = "gone"

        rig.pacer.start(paragraph, fromWord: 0)

        #expect(rig.failures == [noVoiceMessage])
    }

    @Test func theSessionsErrorStaysUntilSpeechReallyStarts() {
        let engine = FakeEngine()
        let speech = SpeechPacer(engine: engine, voiceID: "voice", speed: 1)
        let clock = ManualScheduler()
        let book = Book(
            id: "book", title: "Book",
            chapters: [Chapter(title: "One", paragraphs: [paragraph])], toc: [])
        let session = ReaderSession(
            book: book, start: Position(chapter: 0, paragraph: 0, word: 0),
            silent: TimerPacer(wpm: 200, scheduler: clock), speech: speech, scheduler: clock)
        session.voiceOn = true
        session.togglePlay()
        engine.onError?(engine.id, "Speech did not start.")
        #expect(session.state == .paused)

        session.togglePlay()
        #expect(session.errorMessage == "Speech did not start.")
        engine.start()

        #expect(session.errorMessage == nil)
    }
}

struct SpeechRateTests {
    @Test(arguments: [
        (0.5, 0.0), (0.59, 0.1), (0.77, 0.25), (0.91, 0.4), (1.0, 0.5), (1.23, 0.54),
        (1.36, 0.56), (1.5, 0.59), (1.59, 0.6), (1.71, 0.63), (1.96, 0.66),
    ])
    func theMeasuredSpeedsGiveTheirRates(speed: Double, rate: Double) {
        #expect(abs(speechRate(forSpeed: speed) - Float(rate)) < 1e-6)
    }

    @Test func speedsBetweenAreInterpolated() {
        #expect(abs(speechRate(forSpeed: 0.68) - 0.175) < 1e-6)
        #expect(abs(speechRate(forSpeed: 1.115) - 0.52) < 1e-6)
    }

    @Test func speedsOutsideTheTableAreClamped() {
        #expect(speechRate(forSpeed: 0.1) == 0)
        #expect(speechRate(forSpeed: 2) == 0.66)
        #expect(speechRate(forSpeed: 9) == 0.66)
    }
}

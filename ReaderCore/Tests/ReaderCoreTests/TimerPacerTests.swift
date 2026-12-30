import Foundation
import Testing

@testable import ReaderCore

/// A silent pacer on a hand-cranked clock, noting what it reports.
@MainActor private final class Rig {
    let clock = ManualScheduler()
    let pacer: TimerPacer
    var words: [Int] = []
    var finishes = 0

    init(wpm: Int = 200) {
        pacer = TimerPacer(wpm: wpm, scheduler: clock)
        pacer.onWord = { [unowned self] in words.append($0) }
        pacer.onFinish = { [unowned self] in finishes += 1 }
    }

    /// How long each word of `text` stays highlighted.
    func durations(_ text: String) -> [TimeInterval] {
        let paragraph = Paragraph(text: text)
        pacer.start(paragraph, fromWord: 0)
        return paragraph.words.indices.map { _ in
            let duration = clock.pending[0]
            clock.advance(by: duration)
            return duration
        }
    }
}

private func close(_ times: [TimeInterval], to expected: [TimeInterval]) -> Bool {
    times.count == expected.count && zip(times, expected).allSatisfy { abs($0 - $1) < 1e-9 }
}

@MainActor struct TimerPacerTests {
    @Test func aPlainWordACommaWordAndASentenceEndLastDifferentTimes() {
        #expect(close(Rig().durations("Plain comma, end."), to: [0.3, 0.42, 0.6]))
    }

    @Test func semicolonsLingerAndClosingMarksAreLookedPast() {
        let times = Rig().durations("a; b,\" c,” d,’ e,) f;] g h \"i\" j.")

        #expect(close(times, to: [0.42, 0.42, 0.42, 0.42, 0.42, 0.42, 0.3, 0.3, 0.3, 0.6]))
    }

    @Test func aColonGetsANormalBeat() {
        #expect(close(Rig().durations("Note: this: \"that:\" end."), to: [0.3, 0.3, 0.3, 0.6]))
    }

    @Test func anAbbreviationGetsANormalBeat() {
        #expect(close(Rig().durations("Mr. Smith left."), to: [0.3, 0.3, 0.6]))
    }

    @Test func aSentenceEndNeedsNoPunctuation() {
        #expect(close(Rig().durations("Chapter One"), to: [0.3, 0.6]))
    }

    @Test func wordsAreReportedInOrderAndThenTheEnd() {
        let rig = Rig()

        rig.pacer.start(Paragraph(text: "One two three."), fromWord: 1)
        #expect(rig.words == [1])
        rig.clock.advance(by: 0.3)
        #expect(rig.words == [1, 2])
        #expect(rig.finishes == 0)
        rig.clock.advance(by: 10)

        #expect(rig.words == [1, 2])
        #expect(rig.finishes == 1)
    }

    @Test func aChangedSpeedTakesEffectFromTheNextWord() {
        let rig = Rig()
        rig.pacer.start(Paragraph(text: "One two three."), fromWord: 0)

        rig.pacer.wpm = 100

        #expect(close(rig.clock.pending, to: [0.3]))
        rig.clock.advance(by: 0.3)
        #expect(close(rig.clock.pending, to: [0.6]))
    }

    @Test func nothingArrivesAfterStop() {
        let rig = Rig()
        rig.pacer.start(Paragraph(text: "One two three."), fromWord: 0)

        rig.pacer.stop()
        rig.clock.advance(by: 10)

        #expect(rig.words == [0])
        #expect(rig.finishes == 0)
    }

    @Test func aFreshStartReplacesThePreviousRun() {
        let rig = Rig()
        rig.pacer.start(Paragraph(text: "One two three."), fromWord: 0)

        rig.pacer.start(Paragraph(text: "Four five."), fromWord: 0)

        #expect(rig.clock.pending.count == 1)
        rig.clock.advance(by: 10)
        #expect(rig.words == [0, 0, 1])
        #expect(rig.finishes == 1)
    }

    @Test func stoppingFromInsideAWordLeavesNothingScheduled() {
        let rig = Rig()
        rig.pacer.onWord = { [unowned rig] _ in rig.pacer.stop() }

        rig.pacer.start(Paragraph(text: "One two three."), fromWord: 0)

        #expect(rig.clock.pending.isEmpty)
    }

    @Test func theRealSchedulerRunsWhatIsNotCancelled() async throws {
        let scheduler = MainScheduler()
        var ran: [String] = []

        let cancel = scheduler.after(0.01) { ran.append("cancelled") }
        cancel()
        await withCheckedContinuation { done in
            _ = scheduler.after(0.05) {
                ran.append("kept")
                done.resume()
            }
        }

        #expect(ran == ["kept"])
    }
}

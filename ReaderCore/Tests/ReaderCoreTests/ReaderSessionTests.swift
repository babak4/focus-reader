import Foundation
import Testing

@testable import ReaderCore

/// Stands in for the voice: it reports only what a test tells it to.
@MainActor private final class FakePacer: Pacer {
    var onWord: ((Int) -> Void)?
    var onFinish: (() -> Void)?
    var onFailure: ((String) -> Void)?
    private(set) var starts: [(text: String, word: Int)] = []
    private(set) var running = false
    /// When set, `start` fails with this message before it returns.
    var failure: String?

    func start(_ paragraph: Paragraph, fromWord: Int) {
        starts.append((paragraph.text, fromWord))
        running = true
        if let failure { onFailure?(failure) }
    }

    func stop() {
        running = false
    }
}

private let first = "One two, three. Four five."
private let second = "Six seven."
private let noteText = "image skipped"
private let last = "Eight nine."

/// At 200 words a minute the first paragraph takes 2.22 s and the other two 0.9 s each.
private let book = Book(
    id: "id", title: "Title",
    chapters: [
        Chapter(
            title: "A",
            paragraphs: [
                Paragraph(text: first), Paragraph(text: second),
                Paragraph(kind: .imageNote, text: noteText),
            ]),
        Chapter(title: "B", paragraphs: [Paragraph(text: last)]),
    ],
    toc: [])

private func at(_ chapter: Int, _ paragraph: Int, _ word: Int) -> Position {
    Position(chapter: chapter, paragraph: paragraph, word: word)
}

/// Sentences and paragraphs long enough to be more than three words into.
private let longBook = Book(
    id: "long", title: "Long",
    chapters: [
        Chapter(
            title: "A",
            paragraphs: [
                Paragraph(text: "One two three four five six. Seven eight nine ten eleven twelve."),
                Paragraph(text: "Red fox ran far off today. Then it slept all day long."),
                Paragraph(text: "Go now."),
            ])
    ],
    toc: [])

/// A session over a book, reading silently on a hand-cranked clock.
@MainActor private final class Rig {
    let clock = ManualScheduler()
    let voice = FakePacer()
    let session: ReaderSession
    var saved: [Position] = []

    init(at start: Position = at(0, 0, 0), in book: Book = book) {
        session = ReaderSession(
            book: book, start: start, silent: TimerPacer(wpm: 200, scheduler: clock),
            speech: voice, scheduler: clock)
        session.onPlaceShouldSave = { [unowned self] in saved.append($0) }
    }

    func play(for seconds: TimeInterval) {
        session.togglePlay()
        clock.advance(by: seconds)
    }
}

@MainActor struct ReaderSessionTests {
    @Test func itSaysWhenThePlaceMoves() {
        let rig = Rig()
        var places: [Position] = []
        rig.session.onMove = { places.append($0) }

        rig.session.sentenceForward()
        rig.session.pause()

        #expect(places == [at(0, 0, 3)])
    }

    @Test func itSaysEachStepOfPlayback() {
        let rig = Rig()
        var places: [Position] = []
        rig.session.onMove = { places.append($0) }

        rig.play(for: 3.5)

        #expect(places == [at(0, 0, 1), at(0, 0, 2), at(0, 0, 3), at(0, 0, 4), at(0, 1, 0), at(0, 1, 1)])
    }

    @Test func itOpensPausedAtTheStartOfTheSavedSentence() {
        let rig = Rig(at: at(0, 0, 4))

        #expect(rig.session.state == .paused)
        #expect(rig.session.position == at(0, 0, 3))
        #expect(rig.clock.pending.isEmpty)
    }

    @Test func aSavedPlaceOutsideTheBookIsBroughtInside() {
        #expect(Rig(at: at(9, 9, 9)).session.position == at(1, 0, 0))
        #expect(Rig(at: at(0, 0, 99)).session.position == at(0, 0, 3))
    }

    @Test func theCurrentChapterParagraphAndProgressFollowThePosition() {
        let rig = Rig(at: at(0, 1, 0))

        #expect(rig.session.chapter.title == "A")
        #expect(rig.session.paragraph.text == second)
        #expect(rig.session.progress == (chapter: 5.0 / 7, book: 5.0 / 9))
    }

    @Test func playingMovesTheHighlightWordByWord() {
        let rig = Rig()

        rig.play(for: 0.3)

        #expect(rig.session.state == .playing)
        #expect(rig.session.position == at(0, 0, 1))
    }

    @Test func aParagraphEndsHalfASecondBeforeTheNextBegins() {
        let rig = Rig()

        rig.play(for: 2.71)
        #expect(rig.session.position == at(0, 0, 4))
        rig.clock.advance(by: 0.01)

        #expect(rig.session.position == at(0, 1, 0))
        #expect(rig.session.state == .playing)
    }

    @Test func anImageNoteIsShownForOneSecond() {
        let rig = Rig(at: at(0, 1, 0))

        rig.play(for: 1.4)
        #expect(rig.session.position == at(0, 2, 0))
        rig.clock.advance(by: 0.99)
        #expect(rig.session.position == at(0, 2, 0))
        rig.clock.advance(by: 0.01)

        #expect(rig.session.position == at(1, 0, 0))
        #expect(rig.voice.starts.isEmpty)
    }

    @Test func pausingCancelsEveryTimer() {
        // In a word, in the gap between paragraphs and on a note.
        for seconds in [0.1, 2.5, 4.5] {
            let rig = Rig()
            rig.play(for: seconds)
            let place = rig.session.position

            rig.session.pause()

            #expect(rig.session.state == .paused)
            #expect(rig.clock.pending.isEmpty)
            rig.clock.advance(by: 60)
            #expect(rig.session.position == place)
        }
    }

    @Test func resumingRestartsTheCurrentSentence() {
        let rig = Rig()
        rig.play(for: 1.7)
        #expect(rig.session.position == at(0, 0, 4))
        rig.session.togglePlay()
        #expect(rig.session.state == .paused)
        #expect(rig.session.position == at(0, 0, 4))

        rig.session.togglePlay()

        #expect(rig.session.position == at(0, 0, 3))
        #expect(rig.session.state == .playing)
    }

    @Test func withWaitingOnItStopsAndPlayMovesToTheNextParagraph() {
        let rig = Rig()
        rig.session.waitAfterParagraph = true

        rig.play(for: 60)
        #expect(rig.session.state == .waiting)
        #expect(rig.session.position == at(0, 0, 4))
        #expect(rig.clock.pending.isEmpty)
        #expect(rig.saved.last == at(0, 0, 4))

        rig.session.togglePlay()

        #expect(rig.session.state == .playing)
        #expect(rig.session.position == at(0, 1, 0))
    }

    @Test func anImageNoteIsNotWaitedAfter() {
        let rig = Rig(at: at(0, 1, 0))
        rig.session.waitAfterParagraph = true
        rig.play(for: 60)

        rig.play(for: 1)

        #expect(rig.session.position == at(1, 0, 0))
        #expect(rig.session.state == .playing)
    }

    @Test func aJumpWhileWaitingCarriesOnPlaying() {
        let rig = Rig()
        rig.session.waitAfterParagraph = true
        rig.play(for: 60)

        rig.session.sentenceBack()

        #expect(rig.session.state == .playing)
        #expect(rig.session.position == at(0, 0, 3))
        rig.clock.advance(by: 0.3)
        #expect(rig.session.position == at(0, 0, 4))
    }

    @Test func theEndOfTheBookIsFinishedEvenWithWaitingOn() {
        for waiting in [false, true] {
            let rig = Rig(at: at(1, 0, 0))
            rig.session.waitAfterParagraph = waiting

            rig.play(for: 60)

            #expect(rig.session.state == .finished)
            #expect(rig.session.position == at(1, 0, 1))
            #expect(rig.clock.pending.isEmpty)
            #expect(rig.saved.last == at(1, 0, 1))
        }
    }

    @Test func playAfterTheEndRestartsTheLastSentence() {
        let rig = Rig(at: at(1, 0, 0))
        rig.play(for: 60)

        rig.session.togglePlay()

        #expect(rig.session.state == .playing)
        #expect(rig.session.position == at(1, 0, 0))
    }

    @Test func jumpingBackFromTheEndPauses() {
        let rig = Rig(at: at(1, 0, 0))
        rig.play(for: 60)

        rig.session.paragraphBack()

        #expect(rig.session.state == .paused)
        #expect(rig.session.position == at(1, 0, 0))
    }

    @Test func jumpingWhilePausedStaysPaused() {
        let rig = Rig()

        rig.session.sentenceForward()
        #expect(rig.session.position == at(0, 0, 3))
        rig.session.paragraphForward()
        #expect(rig.session.position == at(0, 1, 0))
        rig.session.sentenceBack()
        #expect(rig.session.position == at(0, 0, 3))
        rig.session.paragraphBack()
        #expect(rig.session.position == at(0, 0, 0))
        rig.session.jump(to: at(1, 0, 1))
        #expect(rig.session.position == at(1, 0, 0))

        #expect(rig.session.state == .paused)
        #expect(rig.clock.pending.isEmpty)
    }

    @Test func jumpingWhilePlayingCarriesOnFromTheNewPlace() {
        // From inside a word, from the gap between paragraphs and from a note.
        for seconds in [0.1, 2.5, 4.5] {
            let rig = Rig()
            rig.play(for: seconds)

            rig.session.jump(to: at(1, 0, 0))
            rig.clock.advance(by: 0.3)

            #expect(rig.session.state == .playing)
            #expect(rig.session.position == at(1, 0, 1))
        }
    }

    @Test func jumpingForwardAtTheEndChangesNothing() {
        let rig = Rig(at: at(1, 0, 0))
        rig.play(for: 0.3)

        rig.session.sentenceForward()
        rig.session.paragraphForward()

        #expect(rig.session.position == at(1, 0, 1))
        #expect(rig.session.state == .playing)
        #expect(rig.saved.isEmpty)
    }

    @Test(arguments: [1, 2])
    func backAgainSoonAfterRestartingASentenceReachesTheOneBefore(words: Int) {
        let rig = Rig(at: at(0, 0, 6), in: longBook)
        rig.play(for: 1)
        #expect(rig.session.position == at(0, 0, 9))

        rig.session.sentenceBack()
        #expect(rig.session.position == at(0, 0, 6))
        rig.clock.advance(by: 0.3 * Double(words))
        #expect(rig.session.position == at(0, 0, 6 + words))
        rig.session.sentenceBack()

        #expect(rig.session.position == at(0, 0, 0))
        #expect(rig.session.state == .playing)
    }

    @Test(arguments: [1, 2])
    func backAgainSoonAfterRestartingAParagraphReachesTheOneBefore(words: Int) {
        let rig = Rig(at: at(0, 1, 0), in: longBook)
        rig.play(for: 1)
        #expect(rig.session.position == at(0, 1, 3))

        rig.session.paragraphBack()
        #expect(rig.session.position == at(0, 1, 0))
        rig.clock.advance(by: 0.3 * Double(words))
        #expect(rig.session.position == at(0, 1, words))
        rig.session.paragraphBack()

        #expect(rig.session.position == at(0, 0, 0))
        #expect(rig.session.state == .playing)
    }

    @Test func anyWordOfAShortSentenceOrParagraphCountsAsItsStartWhilePlaying() {
        for (back, landing) in [
            (ReaderSession.sentenceBack, at(0, 1, 6)), (ReaderSession.paragraphBack, at(0, 1, 0)),
        ] {
            let rig = Rig(at: at(0, 2, 0), in: longBook)
            rig.play(for: 0.3)
            #expect(rig.session.position == at(0, 2, 1))

            back(rig.session)()

            #expect(rig.session.position == landing)
        }
    }

    @Test func whilePausedOnlyTheFirstWordIsTheStart() {
        let sentence = Rig(at: at(0, 0, 6), in: longBook)
        sentence.play(for: 0.3)
        sentence.session.pause()
        sentence.session.sentenceBack()
        #expect(sentence.session.position == at(0, 0, 6))

        let paragraph = Rig(at: at(0, 1, 0), in: longBook)
        paragraph.play(for: 0.3)
        paragraph.session.pause()
        paragraph.session.paragraphBack()
        #expect(paragraph.session.position == at(0, 1, 0))
    }

    @Test func losingSightPausesSilentReadingAndSavesThePlace() {
        let rig = Rig()
        rig.play(for: 0.8)

        rig.session.pauseSilentReading()

        #expect(rig.session.state == .paused)
        #expect(rig.saved == [at(0, 0, 2)])
        rig.clock.advance(by: 60)
        #expect(rig.session.position == at(0, 0, 2))
        #expect(rig.saved.count == 1)
    }

    @Test func losingSightLeavesListeningRunning() {
        let rig = Rig()
        rig.session.voiceOn = true
        rig.session.togglePlay()

        rig.session.pauseSilentReading()

        #expect(rig.session.state == .playing)
        #expect(rig.voice.running)
    }

    @Test func anInterruptionPausesAndThenCarriesOn() {
        let rig = Rig()
        rig.play(for: 0.8)

        rig.session.interrupt(.contents)
        #expect(rig.session.state == .paused)
        #expect(rig.clock.pending.isEmpty)
        rig.session.endInterruption(.contents)

        #expect(rig.session.state == .playing)
        #expect(rig.session.position == at(0, 0, 0))
    }

    @Test func aJumpDuringAnInterruptionCarriesOnFromThere() {
        let rig = Rig()
        rig.play(for: 0.8)

        rig.session.interrupt(.contents)
        rig.session.jump(to: at(1, 0, 0))
        #expect(rig.session.state == .paused)
        rig.session.endInterruption(.contents)
        rig.clock.advance(by: 0.3)

        #expect(rig.session.state == .playing)
        #expect(rig.session.position == at(1, 0, 1))
    }

    @Test func anInterruptionStartsNothingThatWasNotPlaying() {
        let rig = Rig()
        rig.session.interrupt(.contents)
        rig.session.endInterruption(.contents)
        #expect(rig.session.state == .paused)

        rig.session.waitAfterParagraph = true
        rig.play(for: 60)
        rig.session.interrupt(.contents)
        rig.session.endInterruption(.contents)

        #expect(rig.session.state == .waiting)
        #expect(rig.session.position == at(0, 0, 4))
    }

    @Test func aJumpWhileWaitingAndInterruptedCarriesOnOnlyAfterwards() {
        // Back to a sentence of this paragraph, and on to the next paragraph.
        let jumps = [
            (ReaderSession.sentenceBack, at(0, 0, 3)), (ReaderSession.paragraphForward, at(0, 1, 0)),
        ]
        let causes: [ReaderSession.Interruption] = [.asking, .contents]
        for (cause, (jump, place)) in causes.flatMap({ cause in jumps.map { (cause, $0) } }) {
            let rig = Rig()
            rig.session.waitAfterParagraph = true
            rig.play(for: 60)
            rig.session.interrupt(cause)

            jump(rig.session)()

            #expect(rig.session.state == .paused)
            #expect(rig.session.position == place)
            #expect(rig.clock.pending.isEmpty)
            #expect(rig.saved.last == place)
            rig.session.endInterruption(cause)
            #expect(rig.session.state == .playing)
            #expect(rig.session.position == place)
        }
    }

    @Test func aPauseAfterAJumpWhileWaitingAndInterruptedIsNotUndone() {
        let rig = Rig()
        rig.session.waitAfterParagraph = true
        rig.play(for: 60)
        rig.session.interrupt(.asking)
        rig.session.sentenceBack()

        rig.session.pause()
        rig.session.endInterruption(.asking)

        #expect(rig.session.state == .paused)
        #expect(rig.clock.pending.isEmpty)
    }

    @Test func aPauseDuringAnInterruptionIsNotUndone() {
        // Asked for outright, as before sleep, and for going out of sight.
        for pause in [ReaderSession.pause, ReaderSession.pauseSilentReading] {
            let rig = Rig()
            rig.play(for: 0.8)
            rig.session.interrupt(.contents)

            pause(rig.session)()
            rig.session.endInterruption(.contents)

            #expect(rig.session.state == .paused)
            #expect(rig.clock.pending.isEmpty)
        }
    }

    @Test func listeningInterruptedOutOfSightStillCarriesOn() {
        let rig = Rig()
        rig.session.voiceOn = true
        rig.session.togglePlay()
        rig.session.interrupt(.contents)

        rig.session.pauseSilentReading()
        rig.session.endInterruption(.contents)

        #expect(rig.session.state == .playing)
        #expect(rig.voice.running)
    }

    @Test func endingAnInterruptionLeavesPlaybackStartedMeanwhileAlone() {
        let rig = Rig()
        rig.play(for: 0.8)
        rig.session.interrupt(.contents)
        rig.session.togglePlay()

        rig.session.endInterruption(.contents)

        #expect(rig.session.state == .playing)
    }

    @Test func playingCarriesOnOnlyWhenTheLastInterruptionEnds() {
        // Whichever of the two is closed last.
        let causes: [ReaderSession.Interruption] = [.contents, .asking]
        for order in [causes, causes.reversed()] {
            let rig = Rig()
            rig.play(for: 0.8)
            rig.session.interrupt(.asking)
            rig.session.interrupt(.contents)

            rig.session.endInterruption(order[0])
            #expect(rig.session.state == .paused)
            #expect(rig.clock.pending.isEmpty)
            rig.session.endInterruption(order[1])

            #expect(rig.session.state == .playing)
        }
    }

    @Test func endingAnInterruptionThatNeverBeganCarriesNothingOn() {
        let rig = Rig()
        rig.play(for: 0.8)
        rig.session.interrupt(.asking)

        rig.session.endInterruption(.contents)

        #expect(rig.session.state == .paused)
    }

    @Test func theScreenIsKeptOnForSilentReadingAndTheMacAwakeForListening() {
        let rig = Rig()
        var needs: [ReaderSession.Awake?] = []
        rig.session.onAwakeChange = { needs.append($0) }

        rig.session.togglePlay()
        #expect(needs == [.screen])
        rig.session.voiceOn = true
        #expect(needs == [.screen, .system])
        rig.session.voiceOn = false
        #expect(needs == [.screen, .system, .screen])
        rig.session.pause()

        #expect(needs == [.screen, .system, .screen, nil])
    }

    @Test func nothingIsKeptAwakeOnceWaitingFinishedOrFailed() {
        for (start, waiting) in [(at(0, 0, 0), true), (at(1, 0, 0), false)] {
            let rig = Rig(at: start)
            rig.session.waitAfterParagraph = waiting
            var needs: [ReaderSession.Awake?] = []
            rig.session.onAwakeChange = { needs.append($0) }

            rig.play(for: 60)

            #expect(needs == [.screen, nil])
        }

        let rig = Rig()
        rig.session.voiceOn = true
        var needs: [ReaderSession.Awake?] = []
        rig.session.onAwakeChange = { needs.append($0) }
        rig.session.togglePlay()
        rig.voice.onFailure?("No voice.")
        #expect(needs == [.system, nil])
    }

    @Test func restartingTheSentenceOnlyWorksWhilePlaying() {
        let rig = Rig()
        rig.play(for: 0.8)
        rig.session.pause()

        rig.session.restartSentence()
        #expect(rig.session.position == at(0, 0, 2))
        #expect(rig.clock.pending.isEmpty)

        rig.play(for: 0.8)
        rig.session.restartSentence()

        #expect(rig.session.position == at(0, 0, 0))
        #expect(rig.session.state == .playing)
    }

    @Test func turningTheVoiceOnRestartsTheSentenceAloud() {
        let rig = Rig()
        rig.play(for: 1.5)

        rig.session.voiceOn = true

        #expect(rig.voice.starts.map(\.word) == [3])
        #expect(rig.voice.starts.map(\.text) == [first])
        #expect(rig.session.position == at(0, 0, 3))
        rig.clock.advance(by: 3)
        #expect(rig.session.position == at(0, 0, 3))
    }

    @Test func turningTheVoiceOffContinuesFromTheSameWord() {
        let rig = Rig()
        rig.session.voiceOn = true
        rig.session.togglePlay()
        rig.voice.onWord?(1)

        rig.session.voiceOn = false

        #expect(!rig.voice.running)
        #expect(rig.session.position == at(0, 0, 1))
        rig.clock.advance(by: 0.42)
        #expect(rig.session.position == at(0, 0, 2))
    }

    @Test func theVoiceSetsThePaceAndItsEndStartsTheGap() {
        let rig = Rig()
        rig.session.voiceOn = true
        rig.session.togglePlay()

        rig.voice.onWord?(4)
        rig.voice.onFinish?()
        rig.clock.advance(by: 0.5)

        #expect(rig.session.position == at(0, 1, 0))
        #expect(rig.voice.starts.map(\.text) == [first, second])
    }

    @Test func switchingTheVoiceWhilePausedOnlyAffectsTheNextPlay() {
        let rig = Rig()

        rig.session.voiceOn = true
        #expect(rig.voice.starts.isEmpty)
        #expect(rig.session.state == .paused)
        rig.session.togglePlay()

        #expect(rig.voice.starts.map(\.word) == [0])
    }

    @Test func switchingTheVoiceInTheGapNeitherSkipsNorRepeats() {
        let rig = Rig()
        rig.play(for: 2.4)

        rig.session.voiceOn = true
        #expect(rig.voice.starts.isEmpty)
        rig.clock.advance(by: 0.4)

        #expect(rig.session.position == at(0, 1, 0))
        #expect(rig.voice.starts.map(\.text) == [second])
    }

    @Test func switchingTheVoiceOnANoteNeitherSkipsNorRepeats() {
        let rig = Rig(at: at(0, 1, 0))
        rig.play(for: 1.5)

        rig.session.voiceOn = true
        rig.session.restartSentence()
        #expect(rig.voice.starts.isEmpty)
        rig.clock.advance(by: 0.9)

        #expect(rig.session.position == at(1, 0, 0))
        #expect(rig.voice.starts.map(\.text) == [last])
    }

    @Test func lateCallbacksFromAnUnusedVoiceAreIgnored() {
        let rig = Rig()
        rig.session.voiceOn = true
        rig.session.togglePlay()
        rig.session.voiceOn = false

        rig.voice.onWord?(4)
        rig.voice.onFinish?()
        rig.voice.onFailure?("late")

        #expect(rig.session.position == at(0, 0, 0))
        #expect(rig.session.state == .playing)
        #expect(rig.session.errorMessage == nil)
        rig.clock.advance(by: 0.3)
        #expect(rig.session.position == at(0, 0, 1))
    }

    @Test func aFailingVoicePausesAndSaysWhy() {
        let rig = Rig()
        rig.session.voiceOn = true
        rig.session.togglePlay()

        rig.voice.onFailure?("No voice.")

        #expect(rig.session.state == .paused)
        #expect(rig.session.errorMessage == "No voice.")
        #expect(!rig.voice.running)
        #expect(rig.clock.pending.isEmpty)
    }

    @Test func aVoiceFailingAsItStartsLeavesNothingRunning() {
        let rig = Rig()
        rig.voice.failure = "No voice."
        rig.session.voiceOn = true

        rig.session.togglePlay()

        #expect(rig.session.state == .paused)
        #expect(rig.session.errorMessage == "No voice.")
        #expect(!rig.voice.running)
        #expect(rig.clock.pending.isEmpty)
    }

    @Test func theErrorClearsOnceSomethingPlays() {
        let rig = Rig()
        rig.session.voiceOn = true
        rig.session.togglePlay()
        rig.voice.onFailure?("No voice.")

        rig.session.togglePlay()
        #expect(rig.session.errorMessage == "No voice.")
        rig.voice.onWord?(0)

        #expect(rig.session.errorMessage == nil)
    }

    @Test func thePlaceIsSavedOnPause() {
        let rig = Rig()
        rig.play(for: 0.8)

        rig.session.pause()

        #expect(rig.saved == [at(0, 0, 2)])
    }

    @Test func thePlaceIsSavedOnAJump() {
        let rig = Rig()

        rig.session.paragraphForward()

        #expect(rig.saved == [at(0, 1, 0)])
    }

    @Test func thePlaceIsSavedEveryFiveSecondsOfPlayback() {
        let rig = Rig()
        rig.session.voiceOn = true
        rig.session.togglePlay()

        rig.clock.advance(by: 4.9)
        #expect(rig.saved.isEmpty)
        rig.voice.onWord?(1)
        rig.clock.advance(by: 0.1)
        #expect(rig.saved == [at(0, 0, 1)])
        rig.voice.onWord?(2)
        rig.clock.advance(by: 5)
        #expect(rig.saved == [at(0, 0, 1), at(0, 0, 2)])

        rig.session.pause()
        rig.clock.advance(by: 60)
        #expect(rig.saved.count == 3)
    }
}

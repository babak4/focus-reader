import Foundation
import Testing

@testable import ReaderCore

/// Stands in for Claude: it answers only what a test tells it to.
@MainActor private final class FakeAskEngine: AskEngine {
    let isAvailable = true
    var onEvent: ((Int, AskEvent) -> Void)?
    private(set) var asked: [(message: String, id: Int)] = []
    private(set) var ends = 0
    private(set) var hasConversation = false

    func ask(_ message: String, id: Int) {
        hasConversation = true
        asked.append((message, id))
    }

    func end() {
        hasConversation = false
        ends += 1
    }

    /// As when the process dies between two questions.
    func loseConversation() {
        hasConversation = false
    }

    func send(_ event: AskEvent, id: Int? = nil) {
        guard let id = id ?? asked.last?.id else { return }
        onEvent?(id, event)
    }
}

private let first = "One two, three. Four five."
private let second = "Six seven."

private let book = Book(
    id: "id", title: "Title",
    chapters: [
        Chapter(
            title: "A",
            paragraphs: [
                Paragraph(text: first), Paragraph(text: second),
                Paragraph(kind: .imageNote, text: "image skipped"),
            ])
    ],
    toc: [])

private func at(_ paragraph: Int, _ word: Int) -> Position {
    Position(chapter: 0, paragraph: paragraph, word: word)
}

@MainActor struct DiscussionTests {
    private let clock = ManualScheduler()
    private let engine: FakeAskEngine
    private let discussion: Discussion

    init() {
        let engine = FakeAskEngine()
        self.engine = engine
        discussion = Discussion(
            book: book, start: at(0, 0), engine: engine, scheduler: clock,
            defaultScope: .paragraph, agreed: true)
    }

    private func make(start: Position = at(0, 0), agreed: Bool = true) -> Discussion {
        Discussion(
            book: book, start: start, engine: engine, scheduler: clock,
            defaultScope: .paragraph, agreed: agreed)
    }

    private func ask(_ question: String) {
        discussion.draft = question
        discussion.ask()
    }

    @Test func anAnswerArrivesInPieces() {
        discussion.draft = "  Why?  "
        discussion.ask()
        #expect(engine.asked.map(\.message) == [askMessage("Why?", passage: first, after: nil, earlier: [])])
        #expect(discussion.draft == "" && discussion.isAnswering)
        engine.send(.text("Be"))
        engine.send(.text("cause."))
        engine.send(.finished)
        #expect(discussion.exchanges.map(\.answer) == ["Because."])
        #expect(discussion.exchanges.map(\.state) == [.answered])
        #expect(!discussion.isAnswering)
    }

    @Test func nothingIsSentBeforeTheReaderAgrees() {
        let discussion = make(agreed: false)
        var agreements = 0
        discussion.onAgree = { agreements += 1 }
        discussion.draft = "Why?"
        discussion.ask()
        #expect(discussion.needsAgreement && engine.asked.isEmpty && discussion.draft == "Why?")
        discussion.decline()
        #expect(!discussion.needsAgreement && engine.asked.isEmpty && discussion.draft == "Why?")
        discussion.ask()
        discussion.agree()
        #expect(agreements == 1 && engine.asked.count == 1 && !discussion.needsAgreement)
    }

    @Test func agreeingWhenNotAskedToDoesNothing() {
        let discussion = make(agreed: false)
        var agreements = 0
        discussion.onAgree = { agreements += 1 }
        discussion.draft = "Why?"
        discussion.agree()
        #expect(agreements == 0 && engine.asked.isEmpty)
        discussion.ask()
        #expect(discussion.needsAgreement && engine.asked.isEmpty)
    }

    @Test func theReaderAgreesOnlyOnce() {
        let discussion = make(agreed: false)
        discussion.draft = "Why?"
        discussion.ask()
        discussion.agree()
        engine.send(.finished)
        discussion.draft = "And?"
        discussion.ask()
        #expect(engine.asked.count == 2 && !discussion.needsAgreement)
    }

    @Test func aConversationLostAfterAnAnswerIsRetold() {
        ask("Why?")
        engine.send(.text("So."))
        engine.send(.finished)
        engine.loseConversation()
        ask("And?")
        let turn = AskTurn(passage: first, question: "Why?", answer: "So.")
        #expect(engine.asked[1].message == askMessage("And?", passage: first, after: nil, earlier: [turn]))
    }

    @Test func aSecondQuestionWaitsForTheAnswer() {
        ask("Why?")
        discussion.draft = "And?"
        discussion.ask()
        #expect(engine.asked.count == 1 && discussion.draft == "And?")
        #expect(!discussion.canAsk)
    }

    @Test func stoppingKeepsWhatArrivedAndTheNextQuestionRetellsIt() {
        ask("Why?")
        engine.send(.text("Bec"))
        discussion.stop()
        engine.send(.text("ause"))
        #expect(engine.ends == 1 && discussion.exchanges[0].answer == "Bec")
        #expect(discussion.exchanges[0].state == .stopped)
        ask("And?")
        let turn = AskTurn(passage: first, question: "Why?", answer: "Bec")
        #expect(engine.asked[1].message == askMessage("And?", passage: first, after: nil, earlier: [turn]))
    }

    @Test func aFailureGivesTheQuestionBack() {
        ask("Why?")
        engine.send(.failed(.signedOut))
        #expect(discussion.failure == .signedOut && discussion.draft == "Why?")
        #expect(discussion.exchanges.isEmpty && engine.ends == 1)
        discussion.ask()
        #expect(discussion.failure == nil && engine.asked.count == 2)
    }

    @Test func onlyTheFirstFailureOfAnAnswerCounts() {
        ask("Why?")
        engine.send(.failed(.noConnection))
        discussion.draft = ""
        engine.send(.failed(.noConnection))
        engine.send(.text("late"))
        engine.send(.failed(.other))
        engine.send(.finished)
        #expect(discussion.failure == .noConnection && discussion.draft == "")
        #expect(discussion.exchanges.isEmpty && engine.ends == 1)
    }

    @Test func aFailedFollowUpKeepsWhatWasAnswered() {
        ask("Why?")
        engine.send(.text("So."))
        engine.send(.finished)
        ask("And?")
        engine.send(.failed(.other))
        #expect(discussion.exchanges.map(\.question) == ["Why?"])
        discussion.ask()
        let turn = AskTurn(passage: first, question: "Why?", answer: "So.")
        #expect(engine.asked[2].message == askMessage("And?", passage: first, after: nil, earlier: [turn]))
    }

    @Test func aMinuteOfSilenceIsAFailure() {
        ask("Why?")
        clock.advance(by: 59)
        engine.send(.text("B"))
        clock.advance(by: 59)
        #expect(discussion.isAnswering)
        clock.advance(by: 1)
        #expect(discussion.failure == .noAnswer && engine.ends == 1)
    }

    @Test func anAnswerThatHasEndedIsNotTimedOut() {
        ask("Why?")
        engine.send(.finished)
        ask("And?")
        discussion.stop()
        clock.advance(by: 120)
        #expect(discussion.failure == nil && clock.pending.isEmpty)
    }

    @Test func anEmptyQuestionIsNotAsked() {
        discussion.draft = " \n"
        #expect(!discussion.canAsk)
        discussion.ask()
        #expect(engine.asked.isEmpty && discussion.exchanges.isEmpty)
    }

    @Test func aFailureDoesNotReplaceWhatIsBeingTyped() {
        ask("Why?")
        discussion.draft = "And?"
        engine.send(.failed(.other))
        #expect(discussion.draft == "And?")
        #expect(discussion.exchanges.map(\.question) == ["Why?"])
        #expect(discussion.exchanges.map(\.state) == [.failed])
        #expect(discussion.failure == .other && !discussion.isAnswering && engine.ends == 1)
    }

    @Test(arguments: ["", "And?"]) func aPartialAnswerSurvivesAFailure(draft: String) {
        ask("Why?")
        engine.send(.text("Bec"))
        discussion.draft = draft
        engine.send(.failed(.noConnection))
        engine.send(.text("ause"))
        #expect(discussion.exchanges.map(\.answer) == ["Bec"])
        #expect(discussion.exchanges.map(\.state) == [.failed])
        #expect(discussion.draft == draft && discussion.failure == .noConnection)
    }

    @Test func aFailedExchangeCanBeAskedAgain() {
        ask("Why?")
        engine.send(.text("Bec"))
        engine.send(.failed(.other))
        discussion.draft = "And?"
        discussion.scope = .sentence
        let failed = discussion.exchanges[0].id

        discussion.askAgain(failed)

        #expect(discussion.exchanges.map(\.question) == ["Why?"])
        #expect(discussion.exchanges.map(\.answer) == [""])
        #expect(discussion.isAnswering && discussion.exchanges[0].id != failed)
        #expect(discussion.draft == "And?" && discussion.failure == nil)
        #expect(
            engine.asked.last?.message
                == askMessage("Why?", passage: "One two, three.", after: nil, earlier: []))
    }

    @Test func nothingIsAskedAgainWhileAnswering() {
        ask("Why?")
        engine.send(.text("Bec"))
        engine.send(.failed(.other))
        let failed = discussion.exchanges[0].id
        ask("And?")

        discussion.askAgain(failed)

        #expect(engine.asked.count == 2)
        #expect(discussion.exchanges.map(\.question) == ["Why?", "And?"])
    }

    @Test func onlyAFailedExchangeIsAskedAgain() {
        ask("Why?")
        engine.send(.finished)
        discussion.askAgain(discussion.exchanges[0].id)
        discussion.askAgain(99)
        #expect(engine.asked.count == 1 && discussion.exchanges.count == 1)
    }

    @Test func failedTurnsAreNotRetold() {
        ask("Why?")
        engine.send(.text("Bec"))
        engine.send(.failed(.other))
        // Nothing else was said, so the passage goes again.
        ask("And?")
        #expect(engine.asked[1].message == askMessage("And?", passage: first, after: nil, earlier: []))
        engine.send(.text("So."))
        engine.send(.finished)
        engine.loseConversation()
        ask("So?")
        let turn = AskTurn(passage: first, question: "And?", answer: "So.")
        #expect(engine.asked[2].message == askMessage("So?", passage: first, after: nil, earlier: [turn]))
    }

    @Test func changingToTheSentenceSendsItWithTheNextQuestion() {
        ask("Why?")
        engine.send(.finished)
        discussion.scope = .sentence
        discussion.moved(to: at(0, 3))
        ask("And?")
        #expect(
            engine.asked[1].message
                == askMessage("And?", passage: "Four five.", after: first, earlier: []))
        engine.send(.finished)
        ask("So?")
        #expect(!engine.asked[2].message.contains("<passage>"))
    }

    @Test func movingWithinTheParagraphKeepsTheDiscussion() {
        ask("Why?")
        discussion.moved(to: at(0, 3))
        #expect(discussion.exchanges.count == 1 && discussion.isAnswering && engine.ends == 0)
    }

    @Test(arguments: [false, true]) func movingToAnotherParagraphStartsAfresh(failed: Bool) {
        ask("Who?")
        engine.send(.finished)
        ask("Why?")
        if failed { engine.send(.failed(.other)) }
        discussion.scope = .sentence
        discussion.draft = "And?"
        let ends = engine.ends
        discussion.moved(to: at(1, 0))
        #expect(discussion.exchanges.isEmpty && discussion.failure == nil && discussion.draft == "")
        #expect(discussion.scope == discussion.defaultScope && engine.ends == ends + 1)
        engine.send(.text("late"))
        clock.advance(by: 60)
        #expect(discussion.exchanges.isEmpty && discussion.failure == nil)
        ask("What?")
        #expect(
            engine.asked.last?.message == askMessage("What?", passage: second, after: nil, earlier: []))
    }

    @Test func anImageNoteCannotBeAskedAbout() {
        #expect(discussion.hasText)
        discussion.moved(to: at(2, 0))
        discussion.draft = "Why?"
        #expect(!discussion.hasText && !discussion.canAsk)
        discussion.ask()
        #expect(engine.asked.isEmpty)
        #expect(!make(start: at(2, 0)).hasText)
    }

    @Test func aNewDefaultAppliesUntilSomethingIsAsked() {
        discussion.defaultScope = .sentence
        #expect(discussion.scope == .sentence)
        ask("Why?")
        discussion.defaultScope = .paragraph
        #expect(discussion.scope == .sentence)
        discussion.end()
        #expect(discussion.scope == .paragraph)
    }
}

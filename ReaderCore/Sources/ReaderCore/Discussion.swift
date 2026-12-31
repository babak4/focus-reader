// The questions asked about the paragraph being read, and the answers as they arrive.
import Foundation
import Observation

private let answerTime: TimeInterval = 60

/// Answers questions, in one conversation until it is ended. Reports nothing from before the latest
/// `end`.
@MainActor public protocol AskEngine: AnyObject {
    var isAvailable: Bool { get }
    /// Whether what was asked before is still known: from `ask` until `end`, or until it is lost.
    var hasConversation: Bool { get }
    /// What happens to the answer to the question asked with this id.
    var onEvent: ((Int, AskEvent) -> Void)? { get set }
    /// Starts a conversation if none is under way.
    func ask(_ message: String, id: Int)
    func end()
}

@MainActor @Observable public final class Discussion {
    public struct Exchange: Identifiable, Equatable {
        public enum State {
            /// Failed: it did not finish, and can be asked again.
            case answering, answered, stopped, failed
        }

        public let id: Int
        public let question, passage: String
        public internal(set) var answer: String
        public internal(set) var state: State
    }

    public private(set) var exchanges: [Exchange] = []
    public private(set) var failure: AskFailure?
    /// The reader has asked, and must first agree to what is sent.
    public private(set) var needsAgreement = false
    /// False on an image note.
    public private(set) var hasText: Bool
    public var draft = ""
    public var scope: AskScope
    /// Followed by the next discussion, and by this one until something is asked.
    public var defaultScope: AskScope {
        didSet { if exchanges.isEmpty { scope = defaultScope } }
    }
    public var isAnswering: Bool { exchanges.last?.state == .answering }
    public var canAsk: Bool { hasText && !isAnswering && !question.isEmpty }
    public var onAgree: (() -> Void)?

    private let book: Book
    private let engine: any AskEngine
    private let scheduler: any Scheduler
    private var place: Position
    private var agreed: Bool
    private var lastID = 0
    /// Cancels giving up on the answer.
    private var cancelTimeout: (() -> Void)?

    public init(
        book: Book, start: Position, engine: any AskEngine, scheduler: any Scheduler,
        defaultScope: AskScope, agreed: Bool
    ) {
        self.book = book
        self.place = start
        self.engine = engine
        self.scheduler = scheduler
        self.scope = defaultScope
        self.defaultScope = defaultScope
        self.agreed = agreed
        self.hasText = !book.chapters[start.chapter].paragraphs[start.paragraph].words.isEmpty
        engine.onEvent = { [weak self] id, event in self?.receive(event, for: id) }
    }

    private var paragraph: Paragraph { book.chapters[place.chapter].paragraphs[place.paragraph] }

    /// The draft as it would be asked.
    private var question: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    public func ask() {
        guard canAsk else { return }
        send(question)
    }

    /// Asks a failed exchange's question again, about the current passage and in its place at the
    /// end. The draft stays. Does nothing while a question is being answered.
    public func askAgain(_ id: Int) {
        guard !isAnswering, let failed = exchanges.first(where: { $0.id == id && $0.state == .failed })
        else { return }
        send(failed.question, replacing: id)
    }

    /// Asks `question`: the draft, or else that of the exchange it replaces.
    private func send(_ question: String, replacing replaced: Int? = nil) {
        guard let passage = paragraph.passage(scope, at: place.word) else { return }
        guard agreed else {
            needsAgreement = true
            return
        }
        if let replaced {
            exchanges.removeAll { $0.id == replaced }
        } else {
            draft = ""
        }
        // A conversation under way knows the last passage. A new one is told only what did not fail.
        let known = engine.hasConversation
        let earlier =
            known
            ? []
            : exchanges.filter { $0.state != .failed }
                .map { AskTurn(passage: $0.passage, question: $0.question, answer: $0.answer) }
        let message = askMessage(
            question, passage: passage, after: known ? exchanges.last?.passage : nil, earlier: earlier)
        lastID += 1
        exchanges.append(
            Exchange(id: lastID, question: question, passage: passage, answer: "", state: .answering))
        failure = nil
        // All is set before asking, as the engine may report a failure at once.
        awaitAnswer()
        engine.ask(message, id: lastID)
    }

    public func agree() {
        guard needsAgreement else { return }
        agreed = true
        needsAgreement = false
        onAgree?()
        ask()
    }

    public func decline() {
        needsAgreement = false
    }

    /// Keeps what has arrived of the answer.
    public func stop() {
        guard isAnswering else { return }
        exchanges[exchanges.count - 1].state = .stopped
        endConversation()
    }

    public func moved(to position: Position) {
        let left = (position.chapter, position.paragraph) != (place.chapter, place.paragraph)
        place = position
        guard left else { return }
        hasText = !paragraph.words.isEmpty
        end()
    }

    /// Ends the discussion and forgets it.
    public func end() {
        endConversation()
        exchanges = []
        failure = nil
        needsAgreement = false
        draft = ""
        scope = defaultScope
    }

    private func receive(_ event: AskEvent, for id: Int) {
        // An answer that was stopped or has failed may still be reported on.
        guard isAnswering, exchanges.last?.id == id else { return }
        switch event {
        case .text(let text):
            exchanges[exchanges.count - 1].answer += text
            awaitAnswer()
        case .finished:
            exchanges[exchanges.count - 1].state = .answered
            cancelTimeout?()
        case .failed(let failure):
            fail(failure)
        }
    }

    /// Gives up if nothing more of the answer arrives in time.
    private func awaitAnswer() {
        cancelTimeout?()
        cancelTimeout = scheduler.after(answerTime) { [weak self] in self?.fail(.noAnswer) }
    }

    /// Gives the question back to the box if that is empty and nothing of the answer came.
    /// Otherwise the exchange stays, marked as failed.
    private func fail(_ failure: AskFailure) {
        let last = exchanges.count - 1
        if question.isEmpty, exchanges[last].answer.isEmpty {
            draft = exchanges.removeLast().question
        } else {
            exchanges[last].state = .failed
        }
        self.failure = failure
        endConversation()
    }

    private func endConversation() {
        cancelTimeout?()
        engine.end()
    }
}

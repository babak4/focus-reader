// One open book being read: where the reader is, and what moves them on.
import Foundation
import Observation

private let paragraphGap: TimeInterval = 0.5
private let noteTime: TimeInterval = 1
private let saveInterval: TimeInterval = 5
/// While playing, this many words from the front of a sentence or paragraph count as its start.
private let startingWords = 3

@MainActor @Observable public final class ReaderSession {
    public enum State {
        case paused, playing, waiting, finished
    }

    /// What playback needs kept from sleeping: the screen to read by, or the Mac to be heard.
    public enum Awake {
        case screen, system
    }

    public private(set) var position: Position {
        didSet { if position != oldValue { onMove?(position) } }
    }
    public private(set) var state = State.paused {
        didSet { if state != oldValue { onAwakeChange?(awake) } }
    }
    public private(set) var errorMessage: String?

    public var waitAfterParagraph = false
    /// While playing, turning this on restarts the sentence aloud and turning it off carries on
    /// silently from the same word.
    public var voiceOn = false {
        didSet {
            guard voiceOn != oldValue else { return }
            onAwakeChange?(awake)
            // In a pause between paragraphs or on a note, the next paragraph picks this up.
            guard active != nil else { return }
            if voiceOn { position = navigator.sentenceStart(of: position) }
            run()
        }
    }

    /// What can be looked at while playback waits: the contents list, and the panel for asking.
    public enum Interruption {
        case contents, asking
    }

    /// Called with the place to reopen the book at.
    public var onPlaceShouldSave: ((Position) -> Void)?
    /// Called when what is to be kept awake may have changed; nil is nothing.
    public var onAwakeChange: ((Awake?) -> Void)?
    /// Called with each new place.
    public var onMove: ((Position) -> Void)?

    private let book: Book
    private let navigator: Navigator
    private let silent: Pacer
    private let speech: Pacer
    private let scheduler: Scheduler
    /// The pacer going through the current paragraph, if one is.
    private var active: Pacer?
    /// Cancels the pause between paragraphs or the time on a note.
    private var cancelDelay: (() -> Void)?
    private var cancelSave: (() -> Void)?
    /// The interruptions that have not ended.
    private var interruptions: Set<Interruption> = []
    /// Whether ending the last of them is to carry on playing.
    private var carriesOn = false

    public init(book: Book, start: Position, silent: Pacer, speech: Pacer, scheduler: Scheduler) {
        let navigator = Navigator(book: book)
        self.book = book
        self.navigator = navigator
        self.position = navigator.sentenceStart(of: navigator.clamp(start))
        self.silent = silent
        self.speech = speech
        self.scheduler = scheduler
        listen(to: silent)
        listen(to: speech)
    }

    public var chapter: Chapter { book.chapters[position.chapter] }

    public var paragraph: Paragraph { chapter.paragraphs[position.paragraph] }

    /// The shares of the chapter and of the book that are behind the reader.
    public var progress: (chapter: Double, book: Double) { navigator.progress(at: position) }

    private var awake: Awake? {
        guard state == .playing else { return nil }
        return voiceOn ? .system : .screen
    }

    public func togglePlay() {
        switch state {
        case .playing:
            pause()
            return
        case .waiting:
            position = navigator.paragraphForward(from: position, includingNotes: true) ?? position
        case .paused, .finished:
            position = navigator.sentenceStart(of: position)
        }
        play()
    }

    /// Also calls off carrying on after an interruption.
    public func pause() {
        carriesOn = false
        guard state == .playing else { return }
        rest(.paused)
    }

    /// For when the text goes out of sight: silent reading stops, and a voice carries on.
    public func pauseSilentReading() {
        if !voiceOn { pause() }
    }

    /// Pauses while something else is looked at, until `endInterruption`.
    public func interrupt(_ interruption: Interruption) {
        interruptions.insert(interruption)
        guard state == .playing else { return }
        rest(.paused)
        carriesOn = true
    }

    /// Carries on once nothing interrupts, if an interruption stopped playback and nothing has
    /// paused it since.
    public func endInterruption(_ interruption: Interruption) {
        guard interruptions.remove(interruption) != nil, interruptions.isEmpty, carriesOn else {
            return
        }
        carriesOn = false
        if state == .paused { togglePlay() }
    }

    public func restartSentence() {
        // With no pacer running there is no sentence under way to restart.
        guard active != nil else { return }
        position = navigator.sentenceStart(of: position)
        run()
    }

    public func sentenceBack() {
        let start = navigator.sentenceStart(of: position)
        move(to: navigator.sentenceBack(from: placeForBack(from: start)))
    }

    public func sentenceForward() {
        guard let next = navigator.sentenceForward(from: position) else { return }
        move(to: next)
    }

    public func paragraphBack() {
        var start = position
        start.word = 0
        move(to: navigator.paragraphBack(from: placeForBack(from: start)))
    }

    public func paragraphForward() {
        guard let next = navigator.paragraphForward(from: position, includingNotes: false)
        else { return }
        move(to: next)
    }

    public func jump(to place: Position) {
        move(to: navigator.clamp(place))
    }

    /// Where Back counts from. A playing highlight leaves a first word too soon to press Back on
    /// it, so just past `start` is still there.
    private func placeForBack(from start: Position) -> Position {
        state == .playing && position.word - start.word < startingWords ? start : position
    }

    private func move(to place: Position) {
        position = navigator.sentenceStart(of: place)
        switch state {
        case .playing: run()
        // Waiting is a stop made by playing, so a jump carries on, but not under an interruption.
        case .waiting:
            if interruptions.isEmpty {
                play()
            } else {
                state = .paused
                carriesOn = true
            }
        case .finished: state = .paused
        case .paused: break
        }
        save()
    }

    private func play() {
        state = .playing
        saveLater()
        run()
    }

    /// Goes through the paragraph from the current word.
    private func run() {
        halt()
        if paragraph.words.isEmpty {
            cancelDelay = scheduler.after(noteTime) { [weak self] in self?.paragraphEnded() }
        } else {
            let pacer = voiceOn ? speech : silent
            active = pacer
            pacer.start(paragraph, fromWord: position.word)
        }
    }

    private func halt() {
        cancelDelay?()
        cancelDelay = nil
        active?.stop()
        active = nil
    }

    /// Ends playback in `newState`, leaving nothing running.
    private func rest(_ newState: State) {
        halt()
        cancelSave?()
        cancelSave = nil
        state = newState
        save()
    }

    private func paragraphEnded() {
        halt()
        guard let next = navigator.paragraphForward(from: position, includingNotes: true) else {
            rest(.finished)
            return
        }
        // A note's own time is all the pause it gets.
        if paragraph.words.isEmpty {
            advance(to: next)
        } else if waitAfterParagraph {
            rest(.waiting)
        } else {
            cancelDelay = scheduler.after(paragraphGap) { [weak self] in self?.advance(to: next) }
        }
    }

    private func advance(to next: Position) {
        position = next
        run()
    }

    private func save() {
        onPlaceShouldSave?(position)
    }

    private func saveLater() {
        cancelSave = scheduler.after(saveInterval) { [weak self] in
            self?.save()
            self?.saveLater()
        }
    }

    /// Takes a pacer's reports only while it is the one running.
    private func listen(to pacer: Pacer) {
        pacer.onWord = { [weak self, weak pacer] word in
            guard let self, active === pacer else { return }
            position.word = word
            errorMessage = nil
        }
        pacer.onFinish = { [weak self, weak pacer] in
            guard let self, active === pacer else { return }
            paragraphEnded()
        }
        pacer.onFailure = { [weak self, weak pacer] message in
            guard let self, active === pacer else { return }
            errorMessage = message
            rest(.paused)
        }
    }
}

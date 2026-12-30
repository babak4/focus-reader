// The app's state: which screen is showing, the book on it, and how books come and go.
import AppKit
import ReaderCore
import UniformTypeIdentifiers

struct OpenBook: Identifiable {
    /// Differs each time a book is opened, so that the reading window starts afresh.
    let id: Int
    let book: Book
    let session: ReaderSession
    let silent: TimerPacer
}

/// Something to tell the reader, over whichever screen is showing.
struct Notice {
    let message: String
    /// A book found where another was expected, which can be opened as a new one.
    var other: (book: Book, url: URL)?
}

/// Which screen is showing, the book on it, and how books come and go.
@MainActor @Observable final class AppModel {
    let storage: Storage
    private(set) var current: OpenBook?
    private(set) var isOpening = false
    var notice: Notice?
    private(set) var settingsOpen = false
    /// The recent books whose files cannot be found.
    private(set) var missing: Set<String> = []
    private(set) var voices: [VoiceInfo] = []
    /// The listening speed is being dragged, and the voice waits to hear where it ends.
    var speedHeld = false {
        didSet { if !speedHeld { applySettings() } }
    }
    /// The window that shows the books.
    @ObservationIgnored weak var readerWindow: NSWindow?
    /// Whether a window cannot be seen at all: minimised, hidden, covered or behind a lock screen.
    /// Automated debug runs, whose window may well be covered, answer for themselves.
    @ObservationIgnored var isOutOfSight: (NSWindow) -> Bool = {
        !$0.occlusionState.contains(.visible)
    }
    /// Keeps the screen or the Mac from sleeping during playback.
    @ObservationIgnored private var activity: (any NSObjectProtocol)?

    let speech: SpeechPacer
    /// Counts requests to open, so that only the latest is carried out.
    private var request = 0
    private var shown = 0

    init(directory: URL, engine: SpeechEngine) {
        storage = Storage(directory: directory)
        speech = SpeechPacer(engine: engine, voiceID: "", speed: 1)
        readVoices()
    }

    /// The saved voice, or the one standing in for it.
    var voiceID: String {
        let region = Locale.current.region?.identifier ?? ""
        return resolveVoice(saved: storage.settings.voiceID, usable: voices, region: region)?.id
            ?? ""
    }

    func open(_ url: URL, expecting id: String? = nil) {
        request += 1
        let mine = request
        isOpening = true
        notice = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try importEPUB(at: url) }
            }.value
            guard mine == request else { return }
            isOpening = false
            switch result {
            case .success(let book):
                if let id, book.id != id {
                    notice = Notice(message: "That file is a different book.", other: (book, url))
                } else {
                    show(book, from: url)
                }
            case .failure(let error):
                notice = Notice(message: message(for: error))
            }
        }
    }

    func show(_ book: Book, from url: URL) {
        // Saves the old place first, which matters when it is the same book again.
        leaveBook()
        do {
            present(book, at: try storage.opened(book, at: url))
            missing.remove(book.id)
            notice = nil
        } catch {
            notice = Notice(message: message(for: error))
        }
    }

    /// Puts a book on screen, paused.
    func present(_ book: Book, at start: Position) {
        leaveBook()
        let settings = storage.settings
        let scheduler = MainScheduler()
        let silent = TimerPacer(wpm: settings.wpm, scheduler: scheduler)
        speech.voiceID = voiceID
        speech.speed = settings.listenSpeed
        let session = ReaderSession(
            book: book, start: start, silent: silent, speech: speech, scheduler: scheduler)
        session.waitAfterParagraph = settings.waitAfterParagraph
        session.voiceOn = settings.voiceOn
        session.onPlaceShouldSave = { [storage] in storage.savePlace($0, bookID: book.id) }
        session.onAwakeChange = { [weak self] in self?.keepAwake($0) }
        shown += 1
        current = OpenBook(id: shown, book: book, session: session, silent: silent)
    }

    /// Pauses the book on screen, if any, and saves its place.
    func leaveBook() {
        guard let current else { return }
        current.session.pause()
        storage.savePlace(current.session.position, bookID: current.book.id)
    }

    func closeBook() {
        leaveBook()
        current = nil
        settingsOpen = false
        notice = nil
        findMissing()
    }

    /// Closes the window in front, or if that is the reading window with a book on it, the book.
    func closeBookOrWindow() {
        // No window is the key one while another app is in front. (orderedWindows leaves out
        // panels, such as About.)
        let front =
            NSApp.keyWindow
            ?? (NSWindow.windowNumbers() ?? []).lazy
            .compactMap { NSApp.window(withWindowNumber: $0.intValue) }
            .first(where: \.isVisible)
        // One that cannot close, such as the contents list, is part of the reading window.
        let isAnother = front !== readerWindow && front?.styleMask.contains(.closable) == true
        if current == nil || isAnother {
            front?.performClose(nil)
        } else {
            closeBook()
        }
    }

    func chooseFile(for recent: RecentBook? = nil) {
        // The text must not run on behind the panel.
        current?.session.pause()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.epub]
        if let recent { panel.message = "Find “\(recent.title)”" }
        if panel.runModal() == .OK, let url = panel.url {
            open(url, expecting: recent?.id)
        }
    }

    func open(_ recent: RecentBook) {
        if let url = recent.fileURL {
            open(url, expecting: recent.id)
        } else {
            missing.insert(recent.id)
        }
    }

    func remove(_ recent: RecentBook) {
        storage.remove(bookID: recent.id)
        missing.remove(recent.id)
    }

    func findMissing() {
        missing = Set(storage.recents.filter { $0.fileURL == nil }.map(\.id))
    }

    func toggleSettings() {
        // A voice may have been downloaded since the last look.
        if !settingsOpen { readVoices() }
        settingsOpen.toggle()
        applySettings()
    }

    func closeSettings() {
        settingsOpen = false
    }

    /// Brings the book on screen up to date with the settings.
    func applySettings() {
        guard let current else { return }
        let settings = storage.settings
        current.silent.wpm = settings.wpm
        current.session.waitAfterParagraph = settings.waitAfterParagraph
        let speed = speedHeld ? nil : settings.listenSpeed
        guard speech.use(voiceID: voiceID, speed: speed) else { return }
        // A silent reader hears no difference, and should not be sent back.
        if current.session.voiceOn { current.session.restartSentence() }
    }

    private func keepAwake(_ need: ReaderSession.Awake?) {
        let process = ProcessInfo.processInfo
        if let activity { process.endActivity(activity) }
        activity = need.map {
            switch $0 {
            case .screen:
                process.beginActivity(
                    options: .idleDisplaySleepDisabled, reason: "Reading silently")
            case .system:
                process.beginActivity(options: .idleSystemSleepDisabled, reason: "Reading aloud")
            }
        }
    }

    private func readVoices() {
        let installed =
            SystemSpeechEngine.installedVoices() + KokoroVoiceStore.installedVoices()
        voices = usableVoices(installed, excluded: failedVoiceSuffixes)
    }

    private func message(for error: Error) -> String {
        switch error as? ImportError {
        case .notAnEPUB: "This file isn't an EPUB book."
        case .damaged: "This book is damaged and can't be opened."
        case .copyProtected: "This book is copy-protected, so it can't be opened here."
        case .noReadableText: "This book has no text to read. It may contain only pictures."
        case nil: "This file couldn't be read."
        }
    }
}

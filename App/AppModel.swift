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
    let discussion: Discussion
}

/// Reads a book off the main actor. Cancelling the caller's task stops a download.
/// `downloaded` is what a web page gave, to be kept.
@concurrent private func load(
    _ url: URL, useKept: Bool, storage: Storage
) async throws -> (book: Book, downloaded: FetchedResource?) {
    if url.isFileURL { return (try importDocument(at: url), nil) }
    let kept = useKept ? storage.cachedResource(for: webBookID(for: url)) : nil
    return try await importPage(url, kept: kept)
}

/// Writes the copy of a web page off the main actor.
@concurrent private func keep(_ resource: FetchedResource, for bookID: String, in storage: Storage) async {
    storage.cacheResource(resource, for: bookID)
}

/// Something to tell the reader, over whichever screen is showing.
struct Notice {
    let message: String
    /// A book found where another was expected, which can be opened as a new one.
    var other: (book: Book, url: URL)?
}

/// A panel that can lie over the reading window: of settings, or for asking about the text.
enum Panel {
    case type, reading, ask
}

/// Which screen is showing, the book on it, and how books come and go.
@MainActor @Observable final class AppModel {
    let storage: Storage
    private(set) var current: OpenBook?
    private(set) var isOpening = false
    var notice: Notice?
    /// The sheet that asks for a web address is up.
    var showOpenURL = false
    /// The panel that is open; never more than one.
    private(set) var panel: Panel? {
        didSet {
            guard (panel == .ask) != (oldValue == .ask) else { return }
            // The text must not run on while it is being asked about.
            if panel == .ask {
                current?.session.interrupt(.asking)
            } else {
                current?.session.endInterruption(.asking)
            }
        }
    }
    /// Whether there is anything to answer questions, as last looked.
    private(set) var canAsk = false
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
    /// Answers the questions about every book, one discussion at a time.
    let asker: any AskEngine
    /// Counts requests to open, so that only the latest is carried out.
    private var request = 0
    /// The latest of those, cancelled when another comes so that its download stops.
    @ObservationIgnored private var opening: Task<Void, Never>?
    /// The book that one is after, as far as is known before it is read, and where it is.
    @ObservationIgnored private var wanted: (id: String?, url: URL)?
    private var shown = 0

    init(directory: URL, engine: SpeechEngine, asker: any AskEngine) {
        storage = Storage(directory: directory)
        speech = SpeechPacer(engine: engine, voiceID: "", speed: 1)
        self.asker = asker
        canAsk = asker.isAvailable
        readVoices()
    }

    /// The saved voice, or the one standing in for it.
    var voiceID: String {
        let region = Locale.current.region?.identifier ?? ""
        return resolveVoice(saved: storage.settings.voiceID, usable: voices, region: region)?.id
            ?? ""
    }

    /// Whether the text is to be read aloud: audio is on, and there is a voice to do it.
    var isAloud: Bool { storage.settings.voiceOn && !voiceID.isEmpty }

    /// Opens a file or a web page. `id` is that of the book expected there, from the recent ones,
    /// whose copy of a web page will do unless `forceReload` is set.
    func open(_ url: URL, expecting id: String? = nil, forceReload: Bool = false) {
        var address = url
        if !url.isFileURL {
            // Dropped and passed-in addresses are as written, and the book's id, its entry and
            // its copy must agree.
            guard let web = normalizeWebURL(url.absoluteString) else {
                notice = Notice(message: message(for: ImportError.invalidURL))
                return
            }
            address = web
        }
        opening?.cancel()
        request += 1
        let mine = request
        isOpening = true
        notice = nil
        showOpenURL = false
        wanted = (id ?? (address.isFileURL ? nil : webBookID(for: address)), address)
        let useKept = id != nil && !forceReload
        opening = Task {
            do {
                let (book, downloaded) = try await load(address, useKept: useKept, storage: storage)
                // Only a page that reads, and is still wanted, takes the place of the copy.
                guard mine == request else { return }
                if let downloaded {
                    // Done before the book is listed, so that removing it cannot cross the write.
                    await keep(downloaded, for: book.id, in: storage)
                    guard mine == request else {
                        // Removing a book that is not listed deletes only what was just written.
                        if !storage.recents.contains(where: { $0.id == book.id }) {
                            storage.remove(bookID: book.id)
                        }
                        return
                    }
                }
                isOpening = false
                // A web page's id comes from its address, so only a file can hold another book.
                if let id, book.id != id, address.isFileURL {
                    notice = Notice(message: "That file is a different book.", other: (book, address))
                } else {
                    show(book, from: address)
                }
            } catch {
                guard mine == request else { return }
                isOpening = false
                if !(error is CancellationError) {
                    notice = Notice(message: message(for: error))
                }
            }
        }
    }

    /// Asks for a web address to open.
    func presentOpenURL() {
        guard !showOpenURL else { return }
        // The text must not run on behind the sheet.
        current?.session.pause()
        showOpenURL = true
    }

    /// Opens what the reader typed, afresh.
    func openURLString(_ raw: String) {
        guard let url = normalizeWebURL(raw) else {
            notice = Notice(message: invalidAddressMessage)
            return
        }
        open(url, forceReload: true)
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
        // Ends the old discussion, which must be done before another takes over the asker.
        leaveBook()
        // Leaving has paused the old book, so this does not set it playing.
        if panel == .ask { panel = nil }
        // A voice may have been installed or removed since the last look.
        refreshVoices()
        let settings = storage.settings
        let scheduler = MainScheduler()
        let silent = TimerPacer(wpm: settings.wpm, scheduler: scheduler)
        speech.voiceID = voiceID
        speech.speed = settings.listenSpeed
        let session = ReaderSession(
            book: book, start: start, silent: silent, speech: speech, scheduler: scheduler)
        session.waitAfterParagraph = settings.waitAfterParagraph
        session.voiceOn = isAloud
        session.onPlaceShouldSave = { [storage] in storage.savePlace($0, bookID: book.id) }
        session.onAwakeChange = { [weak self] in self?.keepAwake($0) }
        let discussion = Discussion(
            book: book, start: session.position, engine: asker, scheduler: scheduler,
            defaultScope: settings.askScope, agreed: settings.askAgreed)
        session.onMove = { [discussion] in discussion.moved(to: $0) }
        discussion.onAgree = { [storage] in storage.settings.askAgreed = true }
        shown += 1
        current = OpenBook(
            id: shown, book: book, session: session, silent: silent, discussion: discussion)
    }

    /// Pauses the book on screen, if any, saves its place and ends what was asked about it.
    func leaveBook() {
        guard let current else { return }
        current.session.pause()
        storage.savePlace(current.session.position, bookID: current.book.id)
        current.discussion.end()
    }

    func closeBook() {
        leaveBook()
        current = nil
        panel = nil
        notice = nil
        findMissing()
    }

    /// Closes the window in front, or if that is the reading window with a book on it, the book.
    func closeBookOrWindow() {
        // The sheet goes first, not the book under it.
        if showOpenURL {
            showOpenURL = false
            return
        }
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
        panel.allowedContentTypes = [.epub, .pdf]
        if let recent { panel.message = "Find “\(recent.title)”" }
        if panel.runModal() == .OK, let url = panel.url {
            open(url, expecting: recent?.id)
        }
    }

    func open(_ recent: RecentBook) {
        if let url = recent.webURL ?? recent.fileURL {
            open(url, expecting: recent.id)
        } else {
            missing.insert(recent.id)
        }
    }

    /// Downloads a web page again.
    func reload(_ recent: RecentBook) {
        if let url = recent.webURL {
            open(url, expecting: recent.id, forceReload: true)
        }
    }

    func remove(_ recent: RecentBook) {
        // One on its way would be listed again when it arrived.
        if isOpening, let wanted,
            wanted.id == recent.id
                || wanted.url.isFileURL
                    && recent.fileURL?.standardizedFileURL == wanted.url.standardizedFileURL
        {
            opening?.cancel()
            request += 1
            isOpening = false
        }
        storage.remove(bookID: recent.id)
        missing.remove(recent.id)
    }

    func findMissing() {
        missing = Set(storage.recents.filter { !$0.isWeb && $0.fileURL == nil }.map(\.id))
    }

    /// Opens a panel in place of any other, or closes it if it is the one open.
    func toggle(_ panel: Panel) {
        self.panel = self.panel == panel ? nil : panel
    }

    func closePanel() {
        panel = nil
    }

    /// Whether `toggleAsk` would do anything.
    var canToggleAsk: Bool {
        // Nor behind the sheet that asks for an address.
        guard let current, canAsk, !showOpenURL else { return false }
        // Nothing to open it for on an image note.
        return panel == .ask || current.discussion.hasText
    }

    /// Opens the panel for asking about the text, or closes it.
    func toggleAsk() {
        if canToggleAsk { toggle(.ask) }
    }

    /// Looks again at what may have been installed or removed: the voices, and the asker.
    func refreshVoices() {
        canAsk = asker.isAvailable
        readVoices()
        applySettings()
    }

    /// Brings the book on screen up to date with the settings.
    func applySettings() {
        guard let current else { return }
        let settings = storage.settings
        current.silent.wpm = settings.wpm
        current.session.waitAfterParagraph = settings.waitAfterParagraph
        // Only a change, or a passage picked for the next question would be put back.
        if current.discussion.defaultScope != settings.askScope {
            current.discussion.defaultScope = settings.askScope
        }
        let speed = speedHeld ? nil : settings.listenSpeed
        let changed = speech.use(voiceID: voiceID, speed: speed)
        if current.session.voiceOn != isAloud {
            // Starts the sentence again by itself, in the new voice if that changed too.
            current.session.voiceOn = isAloud
        } else if changed && isAloud {
            // A silent reader hears no difference, and should not be sent back.
            current.session.restartSentence()
        }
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
        case .notAPDF: "This file isn't a PDF document."
        case .unsupportedFormat: "This file type isn't supported. Open an EPUB, PDF, or web page."
        case .damaged: "This document is damaged and can't be opened."
        case .copyProtected: "This document is password-protected or DRM-locked, so it can't be opened here."
        case .noReadableText:
            "This document has no text to read. It may contain only images or require JavaScript."
        case .invalidURL: "That doesn't look like a valid web address."
        case .fetchFailed: "Couldn't load that web page. Check your connection and try again."
        case .httpError(let code): "The web page couldn't be loaded (HTTP \(code))."
        case .tooLarge: "This document is too large to open."
        case nil: "This file couldn't be read."
        }
    }
}

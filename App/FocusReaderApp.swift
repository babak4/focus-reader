import AppKit
import ReaderCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct FocusReaderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    #if DEBUG
    init() {
        // Or a launch argument's value is taken for a file to open, and no window appears.
        UserDefaults.standard.register(defaults: ["NSTreatUnknownArgumentsAsOpen": "NO"])
    }
    #endif

    var body: some Scene {
        Window("Focus Reader", id: "main") {
            // Narrower or shorter than this and the controls would be cut off.
            RootView(model: model)
                .frame(minWidth: 620, minHeight: 360)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 900, height: 560)
        .commands { FileCommands(model: model) }
    }
}

/// The File menu: Open, and a Close that puts the book away before it closes the window.
private struct FileCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open…") { model.chooseFile() }
                .keyboardShortcut("o")
        }
        CommandGroup(replacing: .saveItem) {
            Button(model.current == nil ? "Close" : "Close Book") { model.closeBookOrWindow() }
                .keyboardShortcut("w")
        }
    }
}

/// One model, engine and pacer for the life of the app, so that no synthesizer is ever let go.
@MainActor private let model: AppModel = {
    #if DEBUG
    // Debug runs never touch the reader's own settings, and automated ones make no sound.
    let options = DebugOptions(ProcessInfo.processInfo.arguments)
    if options.isDebugRun {
        return AppModel(
            directory: options.storage,
            engine: options.isAutomated ? SilentEngine() : SystemSpeechEngine())
    }
    #endif
    return AppModel(
        directory: .applicationSupportDirectory.appending(path: "FocusReader"),
        engine: SystemSpeechEngine())
}()

private final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Files opened from Finder or dropped on the Dock icon.
    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first(where: \.isFileURL) { model.open(url) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// Reached by quitting and by closing the window.
    func applicationWillTerminate(_ notification: Notification) {
        model.leaveBook()
    }
}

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

    func closeBookOrWindow() {
        if current == nil {
            // No window is the key one while another app is in front.
            (NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible))?.performClose(nil)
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
        let voice = voiceID
        guard speech.voiceID != voice || speech.speed != settings.listenSpeed else { return }
        speech.voiceID = voice
        speech.speed = settings.listenSpeed
        // A silent reader hears no difference, and should not be sent back.
        if current.session.voiceOn { current.session.restartSentence() }
    }

    private func readVoices() {
        voices = usableVoices(SystemSpeechEngine.installedVoices(), excluded: failedVoiceSuffixes)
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

private struct RootView: View {
    let model: AppModel

    @Environment(\.colorScheme) private var systemScheme
    @State private var started = false

    var body: some View {
        let settings = model.storage.settings
        let style = ReadingStyle(settings, systemDark: systemScheme == .dark)
        screen(style)
            // Clear of the Open button on one screen and of the line being read on the other.
            .overlay(alignment: model.current == nil ? .bottom : .top) {
                NoticeBanner(model: model, palette: style.palette)
                    .padding(.vertical, 44)
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first(where: \.isFileURL) else { return false }
                model.open(url)
                return true
            }
            // Nil, until a theme is chosen, leaves it to the system.
            .preferredColorScheme(settings.dark.map { $0 ? .dark : .light })
            .onChange(of: settings) { model.applySettings() }
            .onChange(of: model.current?.session.voiceOn) { _, voiceOn in
                if let voiceOn { model.storage.settings.voiceOn = voiceOn }
            }
            .onReceive(NotificationCenter.default.publisher(
                for: NSApplication.didBecomeActiveNotification)
            ) { _ in model.findMissing() }
            .onAppear(perform: start)
    }

    @ViewBuilder private func screen(_ style: ReadingStyle) -> some View {
        if let current = model.current {
            ReaderView(
                book: current.book, session: current.session, style: style,
                settingsOpen: model.settingsOpen, onSettings: model.toggleSettings,
                onEscape: model.closeSettings, onClose: model.closeBook
            )
            .overlay(alignment: .topTrailing) {
                if model.settingsOpen {
                    SettingsPanel(model: model, aloud: current.session.voiceOn, style: style)
                        .padding(EdgeInsets(top: 40, leading: 0, bottom: 8, trailing: 20))
                }
            }
            .id(current.id)
        } else {
            LibraryView(model: model, palette: style.palette)
        }
    }

    private func start() {
        guard !started else { return }
        started = true
        model.findMissing()
        #if DEBUG
        DebugOptions(ProcessInfo.processInfo.arguments).run(model)
        #endif
    }
}

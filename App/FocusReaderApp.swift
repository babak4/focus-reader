import AppKit
import ReaderCore
import SwiftUI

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

/// The File menu: Open, and a Close that puts the book away before it closes the window. And in
/// the Edit menu, asking about the text.
private struct FileCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open…") { model.chooseFile() }
                .keyboardShortcut("o")
            Button("Open URL…") { model.presentOpenURL() }
                .keyboardShortcut("l")
        }
        CommandGroup(after: .pasteboard) {
            Button("Ask a Question…") { model.toggleAsk() }
                .keyboardShortcut("k")
                .disabled(!model.canToggleAsk)
        }
        CommandGroup(replacing: .saveItem) {
            Button(model.current == nil ? "Close" : "Close Book") { model.closeBookOrWindow() }
                .keyboardShortcut("w")
        }
    }
}

/// One model, engine, pacer and asker for the life of the app, so that no synthesizer is ever let go.
@MainActor private let model: AppModel = {
    #if DEBUG
        // Debug runs never touch the reader's own settings, and automated ones make no sound.
        let options = DebugOptions(ProcessInfo.processInfo.arguments)
        if options.isDebugRun {
            return AppModel(
                directory: options.storage,
                engine: options.isAutomated ? SilentEngine() : voices(),
                // Automated runs never start the real `claude`.
                asker: options.isAutomated ? CannedAskEngine() : ClaudeEngine())
        }
    #endif
    return AppModel(
        directory: .applicationSupportDirectory.appending(path: "FocusReader"),
        engine: voices(), asker: ClaudeEngine())
}()

/// The engine that makes real sound.
@MainActor private func voices() -> any SpeechEngine {
    HybridSpeechEngine(
        system: { SystemSpeechEngine() }, kokoro: { KokoroSpeechEngine() },
        release: { $0.dropPrefetched() })
}

/// Not redundant: this has SwiftUI's own menu delegate bring the items up to date now, which it
/// otherwise does only as a menu is opened.
@MainActor private func updateMenus() {
    for menu in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
        menu.delegate?.menuNeedsUpdate?(menu)
    }
}

/// A file, or a web page.
private func canOpen(_ url: URL) -> Bool {
    url.isFileURL || isWebAddress(url)
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Files opened from Finder or dropped on the Dock icon, and links other apps hand over.
    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first(where: canOpen) { model.open(url) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// Comes before anything is told that the app is quitting, so the place is saved before
    /// Kokoro's wait for the sentence being made can hold the app up.
    func applicationShouldTerminate(
        _ sender: NSApplication
    ) -> NSApplication.TerminateReply {
        model.leaveBook()
        return .terminateNow
    }

    /// Reached by quitting and by closing the window.
    func applicationWillTerminate(_ notification: Notification) {
        model.leaveBook()
    }
}

private struct RootView: View {
    @Bindable var model: AppModel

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
                guard let url = urls.first(where: canOpen) else { return false }
                model.open(url)
                return true
            }
            .sheet(isPresented: $model.showOpenURL) {
                OpenURLSheet(model: model, palette: style.palette)
            }
            // Nil, until a theme is chosen, leaves it to the system.
            .preferredColorScheme(settings.dark.map { $0 ? .dark : .light })
            .onChange(of: settings) { model.applySettings() }
            // SwiftUI brings a menu up to date only as it is opened, and until then ⌘K would
            // find its item as it was.
            .onChange(of: model.canToggleAsk, initial: true) {
                DispatchQueue.main.async { updateMenus() }
            }
            .onReceive(
                NotificationCenter.default.publisher(
                    for: NSApplication.didBecomeActiveNotification)
            ) { _ in
                model.findMissing()
                model.refreshVoices()
            }
            .background(ReadingWindow(model: model))
            .onAppear(perform: start)
    }

    @ViewBuilder private func screen(_ style: ReadingStyle) -> some View {
        if let current = model.current {
            ReaderView(model: model, book: current.book, session: current.session, style: style)
                .overlay(alignment: .topTrailing) {
                    if let panel = model.panel, panel != .ask {
                        SettingsPanel(model: model, panel: panel, style: style)
                            // Just under the buttons, which are shorter than the bar.
                            .padding(
                                EdgeInsets(
                                    top: topBarHeight - 4, leading: 0, bottom: 8, trailing: 20))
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

/// Tells the model which window the books are in, pauses what can no longer be followed when that
/// window goes out of sight or the Mac goes to sleep, and puts the book away when the window
/// closes, which ends the app only if no other window is open. Nothing resumes by itself.
private struct ReadingWindow: NSViewRepresentable {
    let model: AppModel

    func makeNSView(context: Context) -> ReadingWindowView {
        ReadingWindowView(model: model)
    }

    func updateNSView(_ view: ReadingWindowView, context: Context) {}
}

private final class ReadingWindowView: NSView {
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(
            self, selector: #selector(sleeping), name: NSWorkspace.willSleepNotification,
            object: nil)
        workspace.addObserver(
            self, selector: #selector(screensSleeping),
            name: NSWorkspace.screensDidSleepNotification, object: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("Never decoded")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.willCloseNotification, object: nil)
        center.removeObserver(
            self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        // Kept when the view leaves, so that Cmd-W still knows the window.
        guard let window else { return }
        model.readerWindow = window
        center.addObserver(
            self, selector: #selector(closing), name: NSWindow.willCloseNotification,
            object: window)
        center.addObserver(
            self, selector: #selector(occlusionChanged),
            name: NSWindow.didChangeOcclusionStateNotification, object: window)
    }

    @objc private func occlusionChanged(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, model.isOutOfSight(window)
        else { return }
        model.current?.session.pauseSilentReading()
    }

    /// The display can sleep with the Mac awake, and a voice is still heard then.
    @objc private func screensSleeping() {
        model.current?.session.pauseSilentReading()
    }

    /// Sleep stops listening too, which would otherwise pick up again on waking.
    @objc private func sleeping() {
        model.current?.session.pause()
    }

    @objc private func closing() {
        model.leaveBook()
    }
}

import AppKit
import ReaderCore
import SwiftUI

@main
struct FocusReaderApp: App {
    #if DEBUG
    init() {
        // Or a launch argument's value is taken for a file to open, and no window appears.
        UserDefaults.standard.register(defaults: ["NSTreatUnknownArgumentsAsOpen": "NO"])
    }
    #endif

    var body: some Scene {
        Window("Focus Reader", id: "main") {
            // Narrower or shorter than this and the controls would be cut off.
            RootView()
                .frame(minWidth: 620, minHeight: 360)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 900, height: 560)
    }
}

/// One engine and pacer for the life of the app, so that no synthesizer is ever let go.
@MainActor private let speechPacer: SpeechPacer = {
    let voices = usableVoices(SystemSpeechEngine.installedVoices(), excluded: failedVoiceSuffixes)
    let voice = resolveVoice(
        saved: nil, usable: voices, region: Locale.current.region?.identifier ?? "")
    return SpeechPacer(engine: SystemSpeechEngine(), voiceID: voice?.id ?? "", speed: 1)
}()

private struct OpenBook {
    let book: Book
    let session: ReaderSession

    @MainActor init(_ book: Book, at start: Position) {
        let scheduler = MainScheduler()
        self.book = book
        session = ReaderSession(
            book: book, start: start, silent: TimerPacer(wpm: 200, scheduler: scheduler),
            speech: speechPacer, scheduler: scheduler)
    }
}

private struct RootView: View {
    @State private var open: OpenBook?
    @State private var style = ReadingStyle()

    var body: some View {
        Group {
            if let open {
                ReaderView(book: open.book, session: open.session, style: style, onSettings: {})
            } else {
                Text("No book is open.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear(perform: start)
    }

    private func start() {
        style.dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        #if DEBUG
        let options = DebugOptions(ProcessInfo.processInfo.arguments)
        if options.sample, open == nil {
            options.apply(to: &style)
            let opened = OpenBook(sampleBook(), at: options.position)
            open = opened
            options.run(opened.session, speech: speechPacer)
        }
        #endif
    }
}

// Launch arguments for checking the app by eye without recording the screen.
#if DEBUG
import AppKit
import ReaderCore

/// Any of these makes a debug run, which keeps its settings and places in a temporary folder:
/// - `-sample`: open the sample book, at `-position 0,2,0` (chapter, paragraph, word)
/// - `-recents`: list some books on the opening screen, the last of them with its file gone
/// - `-open /path/book.epub`: open a file as if asked to
/// - `-locate /path/book.epub`: offer this file for the first book whose own is gone
/// - `-settings`: open the settings panel
/// - `-storage /path/folder`: keep settings and places there, to carry them between runs
///
/// And with them:
/// - `-dark` or `-light`, `-size 30`, `-font Verdana`
/// - `-window 900x560`
/// - `-do key:space,click:450x500,wait:2`: act in turn; keys are space, left, right, up, down,
///   esc, cmd-w, cmd-q, and aloud, which turns on reading aloud; clicks are from the top left;
///   `close` presses the window's close button
/// - `-snapshot /path/out.png`: draw the window into this file and quit
///
/// A run that acts or takes a snapshot has a voice that says nothing.
struct DebugOptions {
    private let arguments: [String]

    init(_ arguments: [String]) {
        self.arguments = arguments
    }

    var isAutomated: Bool { arguments.contains("-snapshot") || arguments.contains("-do") }

    var isDebugRun: Bool {
        isAutomated || ["-sample", "-recents", "-open", "-locate", "-settings", "-storage"]
            .contains(where: arguments.contains)
    }

    var storage: URL {
        if let path = value("-storage") { return URL(filePath: path) }
        return FileManager.default.temporaryDirectory
            .appending(path: "FocusReader-debug-\(UUID().uuidString)")
    }

    var position: Position {
        let parts = numbers("-position", separator: ",")
        guard parts.count == 3 else { return Position(chapter: 0, paragraph: 0, word: 0) }
        return Position(chapter: parts[0], paragraph: parts[1], word: parts[2])
    }

    /// Sets the scene, then carries out the actions and the snapshot once the window is up.
    @MainActor func run(_ model: AppModel) {
        guard isDebugRun else { return }
        if arguments.contains("-dark") { model.storage.settings.dark = true }
        if arguments.contains("-light") { model.storage.settings.dark = false }
        if let size = value("-size").flatMap(Double.init) { model.storage.settings.size = size }
        if let font = value("-font") { model.storage.settings.font = font }
        if arguments.contains("-recents") { addRecents(to: model) }
        if arguments.contains("-sample") { model.present(sampleBook(), at: position) }
        if let path = value("-open") { model.open(URL(filePath: path)) }
        if let path = value("-locate"),
            let gone = model.storage.recents.first(where: { $0.fileURL == nil })
        {
            model.open(URL(filePath: path), expecting: gone.id)
        }
        if arguments.contains("-settings") { model.toggleSettings() }

        let snapshot = value("-snapshot")
        // Stays out of the Dock and leaves the keyboard with whoever has it.
        if snapshot != nil { NSApp.setActivationPolicy(.accessory) }
        Task {
            try? await Task.sleep(for: .seconds(0.5))
            while model.isOpening {
                try? await Task.sleep(for: .seconds(0.1))
            }
            guard let window = NSApp.windows.first(where: \.isVisible) else {
                fatalError("No window to act on")
            }
            let size = numbers("-window", separator: "x")
            if size.count == 2 {
                window.setContentSize(NSSize(width: size[0], height: size[1]))
                try? await Task.sleep(for: .seconds(0.3))
            }
            report("start", model)
            for action in value("-do")?.split(separator: ",") ?? [] {
                await perform(String(action), in: window, model: model)
            }
            guard let snapshot else { return }
            try? await Task.sleep(for: .seconds(0.6))
            write(window, to: snapshot)
            for (index, other) in NSApp.windows.filter({ $0 !== window && $0.isVisible })
                .enumerated()
            {
                write(other, to: snapshot.replacingOccurrences(of: ".png", with: "-\(index).png"))
            }
            NSApp.terminate(nil)
        }
    }

    /// Lists made-up books, deleting the file behind the last one listed.
    @MainActor private func addRecents(to model: AppModel) {
        let sample = sampleBook()
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "FocusReader-books-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let books = [
            ("A Book That Has Moved Away", 1),
            ("The Adventures of Sherlock Holmes, with a title long enough to be cut short", 0),
            ("The Wind in the Willows", 2),
        ]
        for (index, (title, chapter)) in books.enumerated() {
            let file = folder.appending(path: "\(index).epub")
            try! Data("\(index)".utf8).write(to: file)
            let book = Book(id: title, title: title, chapters: sample.chapters, toc: sample.toc)
            _ = try! model.storage.opened(book, at: file)
            model.storage.savePlace(
                Position(chapter: chapter, paragraph: 1, word: 0), bookID: book.id)
        }
        try! FileManager.default.removeItem(at: folder.appending(path: "0.epub"))
        model.findMissing()
    }

    /// Says what the app is doing, without any of a book's text.
    @MainActor private func report(_ action: String, _ model: AppModel) {
        var line = "\(action): "
        if let session = model.current?.session {
            let at = session.position
            line += "\(session.state) at \(at.chapter),\(at.paragraph),\(at.word)"
        } else {
            line += "opening screen, \(model.storage.recents.count) recent"
        }
        let s = model.storage.settings
        line += " | size \(s.size) wpm \(s.wpm) speed \(s.listenSpeed) lines \(s.linesAbove)/"
            + "\(s.linesBelow) wait \(s.waitAfterParagraph) aloud \(s.voiceOn) "
            + "panel \(model.settingsOpen)"
        if let notice = model.notice { line += " | \(notice.message)" }
        print(line)
        fflush(stdout)
    }

    @MainActor private func perform(
        _ action: String, in window: NSWindow, model: AppModel
    ) async {
        let parts = action.split(separator: ":").map(String.init)
        switch (parts[0], parts.last ?? "") {
        case ("key", "aloud"):
            model.current?.session.voiceOn = true
        case ("key", let name):
            let codes: [String: UInt16] = [
                "space": 49, "left": 123, "right": 124, "down": 125, "up": 126, "esc": 53,
                "cmd-w": 13, "cmd-q": 12,
            ]
            let isCommand = name.hasPrefix("cmd-")
            let characters = isCommand ? String(name.suffix(1)) : " "
            post(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: isCommand ? .command : [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: codes[name]!))
        case ("click", let place):
            let point = place.split(separator: "x").compactMap { Double($0) }
            let location = NSPoint(x: point[0], y: window.frame.height - point[1])
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                post(NSEvent.mouseEvent(
                    with: type, location: location, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: 1))
            }
        case ("close", _):
            window.performClose(nil)
        case ("wait", let seconds):
            try? await Task.sleep(for: .seconds(Double(seconds) ?? 0))
            return
        default:
            fatalError("Unknown action \(action)")
        }
        try? await Task.sleep(for: .seconds(0.25))
        while model.isOpening {
            try? await Task.sleep(for: .seconds(0.1))
        }
        report(action, model)
    }

    @MainActor private func post(_ event: NSEvent?) {
        NSApp.postEvent(event!, atStart: false)
    }

    @MainActor private func write(_ window: NSWindow, to path: String) {
        let view = window.contentView!
        let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: image)
        try! image.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: path))
        print("wrote \(path) at \(view.bounds.size), smallest \(window.contentMinSize)")
        fflush(stdout)
    }

    private func value(_ name: String) -> String? {
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count
        else { return nil }
        return arguments[index + 1]
    }

    private func numbers(_ name: String, separator: Character) -> [Int] {
        value(name)?.split(separator: separator).compactMap { Int($0) } ?? []
    }
}

/// Stands in for the voice in automated runs: it says nothing and reports nothing back.
final class SilentEngine: SpeechEngine {
    var onStart: ((Int) -> Void)?
    var onRange: ((Int, NSRange) -> Void)?
    var onDone: ((Int) -> Void)?
    var onError: ((Int, String) -> Void)?

    func speak(_ text: String, id: Int, voiceID: String, speed: Double) {
        print("speak \(id) at \(speed) with \(voiceID)")
        fflush(stdout)
    }

    func stop() {}
}
#endif

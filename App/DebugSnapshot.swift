// Launch arguments for checking the app by eye without recording the screen.
#if DEBUG
    import AppKit
    import ReaderCore

    /// Any of these makes a debug run, which keeps its settings and places in a temporary folder:
    /// - `-sample`: open the sample book, at `-position 0,2,0` (chapter, paragraph, word)
    /// - `-recents`: list some books and a web page on the opening screen, the last of them a book
    ///   with its file gone
    /// - `-open /path/book.epub`: open a file as if asked to; an address beginning `http://` or
    ///   `https://` downloads that page
    /// - `-locate /path/book.epub`: offer this file for the first book whose own is gone (web pages
    ///   have none, and are passed over)
    /// - `-settings`: open the type panel
    /// - `-storage /path/folder`: keep settings and places there, to carry them between runs
    ///
    /// And with them:
    /// - `-dark` or `-light`, `-size 30`, `-font Verdana`
    /// - `-window 900x560`
    /// - `-do key:space,click:450x500,wait:2`: act in turn; keys are space, left, right, up, down,
    ///   esc, return, shift-return, cmd-w, cmd-q, cmd-k, and aloud and quiet, which turn reading
    ///   aloud on and off (runs start aloud, so silent playback needs `key:quiet` first);
    ///   `type:some words` presses a key for each character; clicks are from
    ///   the top left, and `popclick` is one in the other window, such as the contents list;
    ///   `drag:700x190x760x190` presses at the first point and lets go at the second;
    ///   `voice:next` picks the next voice and `voice:none` picks None; `panel:type` and
    ///   `panel:reading` press that panel's button; `about:show` opens the About panel, and `other:show` a
    ///   plain second window, which unlike a panel keeps the app running once the reader's is closed;
    ///   `front:x` keeps the window above other apps' windows, so that it is drawn while being
    ///   measured; `close` presses the window's close button; `cover:x` and `uncover:x` say the window
    ///   has gone out of sight or come back, and `sleep:system` and `sleep:screens` that the Mac or
    ///   its displays are going to sleep, all without anything of the sort happening;
    ///   `url:open` presents the Open URL sheet, and `reload:first` downloads the first web page
    ///   among the recents again, over the network. Actions are split at `,` and `:`, so none can hold
    ///   an address. `ask:open` asks for the panel for asking, as ⌘K (`key:cmd-k`) does;
    ///   `ask:agree` agrees to what is sent, `ask:stop` stops the answer, `ask:sentence` and
    ///   `ask:paragraph` choose the passage, `ask:fail` has the next question fail as signed out,
    ///   `ask:break` has it fail that way after part of the answer, `ask:again` asks the last failed
    ///   question again, and any other `ask:Why?` asks that
    /// - `-snapshot /path/out.png`: draw the window into this file and quit
    ///
    /// A run that acts or takes a snapshot has a voice that says nothing, a stand-in for Claude
    /// that prints what it is asked and answers with the same words, and its Open URL sheet does
    /// not look at the clipboard. A sheet is drawn into a file of its own, `out-0.png`.
    struct DebugOptions {
        private let arguments: [String]

        init(_ arguments: [String]) {
            self.arguments = arguments
        }

        var isAutomated: Bool { arguments.contains("-snapshot") || arguments.contains("-do") }

        var isDebugRun: Bool {
            isAutomated
                || ["-sample", "-recents", "-open", "-locate", "-settings", "-storage"]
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
            // Or whatever covers the window on the desktop would pause the run.
            if isAutomated { model.isOutOfSight = { _ in false } }
            if arguments.contains("-dark") { model.storage.settings.dark = true }
            if arguments.contains("-light") { model.storage.settings.dark = false }
            if let size = value("-size").flatMap(Double.init) { model.storage.settings.size = size }
            if let font = value("-font") { model.storage.settings.font = font }
            if arguments.contains("-recents") { addRecents(to: model) }
            if arguments.contains("-sample") { model.present(sampleBook(), at: position) }
            if let target = value("-open") {
                if target.prefixMatch(of: /(?i)https?:\/\//) != nil {
                    model.openURLString(target)
                } else {
                    model.open(URL(filePath: target))
                }
            }
            if let path = value("-locate"),
                let gone = model.storage.recents.first(where: { !$0.isWeb && $0.fileURL == nil })
            {
                model.open(URL(filePath: path), expecting: gone.id)
            }
            if arguments.contains("-settings") { model.toggle(.type) }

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

        /// Lists made-up books and a web page, deleting the file behind the last book listed.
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
            let address = URL(string: "https://example.com/notes/lighthouse")!
            let page = Book(
                id: webBookID(for: address), title: "Notes from a Lighthouse Keeper",
                chapters: sample.chapters, toc: sample.toc)
            _ = try! model.storage.opened(page, at: address)
            model.storage.savePlace(Position(chapter: 1, paragraph: 1, word: 0), bookID: page.id)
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
            if let id = model.current?.book.id,
                let saved = model.storage.recents.first(where: { $0.id == id })?.place
            {
                line += " saved \(saved.chapter),\(saved.paragraph),\(saved.word)"
            }
            let up = NSApp.windows.filter(\.isVisible).map { $0.title.isEmpty ? "untitled" : $0.title }
            line += " | windows \(up)"
            let s = model.storage.settings
            line +=
                " | size \(s.size) wpm \(s.wpm) speed \(s.listenSpeed) lines \(s.linesAbove)/"
                + "\(s.linesBelow) wait \(s.waitAfterParagraph) aloud \(model.isAloud) "
                + "panel \(model.panel.map { "\($0)" } ?? "none")"
            if let field = model.readerWindow?.firstResponder as? NSTextView, field.isEditable {
                let typed = field.string.replacingOccurrences(of: "\n", with: "⏎")
                line += " | typing \"\(typed)\" caret \(field.selectedRange().location)"
            }
            if let discussion = model.current?.discussion {
                line += " | asked \(discussion.exchanges.count) answering \(discussion.isAnswering)"
                if discussion.needsAgreement { line += " agree?" }
                if let failure = discussion.failure { line += " \(failure)" }
            }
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
                model.storage.settings.voiceOn = true
            case ("key", "quiet"):
                model.storage.settings.voiceOn = false
            case ("voice", "none"):
                model.storage.settings.chooseVoice(nil)
            case ("voice", _):
                let ids = model.voices.map(\.id)
                if let index = ids.firstIndex(of: model.voiceID) {
                    model.storage.settings.chooseVoice(ids[(index + 1) % ids.count])
                }
            case ("panel", "type"):
                model.toggle(.type)
            case ("panel", "reading"):
                model.toggle(.reading)
            case ("ask", let what):
                let discussion = model.current?.discussion
                switch what {
                case "open": model.toggleAsk()
                case "agree": discussion?.agree()
                case "stop": discussion?.stop()
                case "sentence": discussion?.scope = .sentence
                case "paragraph": discussion?.scope = .paragraph
                case "fail": (model.asker as? CannedAskEngine)?.failsAfter = 0
                case "break": (model.asker as? CannedAskEngine)?.failsAfter = 1
                case "again":
                    if let failed = discussion?.exchanges.last(where: { $0.state == .failed }) {
                        discussion?.askAgain(failed.id)
                    }
                default:
                    discussion?.draft = what
                    discussion?.ask()
                }
            case ("url", "open"):
                model.presentOpenURL()
            case ("reload", "first"):
                guard let page = model.storage.recents.first(where: \.isWeb)
                else { fatalError("No web page to reload") }
                model.reload(page)
            case ("front", _):
                window.level = .floating
                window.orderFrontRegardless()
                try? await Task.sleep(for: .seconds(0.3))
                print("on screen: \(window.occlusionState.contains(.visible))")
            case ("cover", _), ("uncover", _):
                let covered = parts[0] == "cover"
                model.isOutOfSight = { _ in covered }
                NotificationCenter.default.post(
                    name: NSWindow.didChangeOcclusionStateNotification, object: window)
            case ("sleep", let what):
                // The workspace's centre is this process's own, so only this app hears.
                NSWorkspace.shared.notificationCenter.post(
                    name: what == "screens"
                        ? NSWorkspace.screensDidSleepNotification : NSWorkspace.willSleepNotification,
                    object: NSWorkspace.shared)
            case ("about", _):
                NSApp.orderFrontStandardAboutPanel(nil)
            case ("other", _):
                let other = NSWindow(
                    contentRect: NSRect(x: 100, y: 100, width: 240, height: 120),
                    styleMask: [.titled, .closable], backing: .buffered, defer: false)
                other.title = "Other"
                other.isReleasedWhenClosed = false
                other.makeKeyAndOrderFront(nil)
            case ("key", let name):
                // What a text view goes by is the characters, and the reading keys the code.
                let keys: [String: (code: UInt16, characters: String)] = [
                    "space": (49, " "), "left": (123, "\u{F702}"), "right": (124, "\u{F703}"),
                    "down": (125, "\u{F701}"), "up": (126, "\u{F700}"), "esc": (53, "\u{1B}"),
                    "return": (36, "\r"), "shift-return": (36, "\r"), "cmd-w": (13, "w"),
                    "cmd-q": (12, "q"), "cmd-k": (40, "k"),
                ]
                let flags: NSEvent.ModifierFlags =
                    name.hasPrefix("cmd-") ? .command : name.hasPrefix("shift-") ? .shift : []
                press(keys[name]!.code, keys[name]!.characters, flags, in: window)
            case ("type", let words):
                for character in words {
                    // Only Space is told from other letters by its code.
                    press(character == " " ? 49 : 0, String(character), [], in: window)
                }
            case ("click", let place):
                click(place, in: window)
            case ("popclick", let place):
                guard let other = NSApp.windows.first(where: { $0 !== window && $0.isVisible })
                else { fatalError("No other window to click in") }
                click(place, in: other)
            case ("drag", let places):
                let n = places.split(separator: "x").compactMap { Double($0) }
                // A slider tracks only while the system says a button is down, which posted events
                // do not change.
                let real = class_getClassMethod(NSEvent.self, #selector(getter: NSEvent.pressedMouseButtons))!
                let held = class_getClassMethod(NSEvent.self, #selector(NSEvent.debugHeldButtons))!
                method_exchangeImplementations(real, held)
                defer { method_exchangeImplementations(real, held) }
                mouse(.leftMouseDown, at: (n[0], n[1]), in: window)
                // Slowly, so that the app can act on each step as it would under a hand.
                for step in 1...8 {
                    try? await Task.sleep(for: .seconds(0.15))
                    let share = Double(step) / 8
                    mouse(
                        .leftMouseDragged,
                        at: (n[0] + (n[2] - n[0]) * share, n[1] + (n[3] - n[1]) * share), in: window)
                }
                try? await Task.sleep(for: .seconds(0.15))
                print("letting go")
                mouse(.leftMouseUp, at: (n[2], n[3]), in: window)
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

        @MainActor private func press(
            _ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags, in window: NSWindow
        ) {
            post(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        }

        @MainActor private func click(_ place: String, in window: NSWindow) {
            let point = place.split(separator: "x").compactMap { Double($0) }
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                mouse(type, at: (point[0], point[1]), in: window)
            }
        }

        /// A point is measured from the window's top left.
        @MainActor private func mouse(
            _ type: NSEvent.EventType, at point: (Double, Double), in window: NSWindow
        ) {
            post(
                NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: point.0, y: window.frame.height - point.1),
                    modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1))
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

    extension NSEvent {
        @objc fileprivate class func debugHeldButtons() -> Int { 1 }
    }

    /// Stands in for Claude in automated runs: it prints what it is asked, and answers with the
    /// same words, piece by piece.
    final class CannedAskEngine: AskEngine {
        var onEvent: ((Int, AskEvent) -> Void)?
        let isAvailable = true
        private(set) var hasConversation = false
        /// The next question is to fail, as when signed out, after this many pieces.
        var failsAfter: Int?
        private var answering: Task<Void, Never>?

        func ask(_ message: String, id: Int) {
            print("ask \(id): \(message.replacingOccurrences(of: "\n", with: "⏎"))")
            fflush(stdout)
            hasConversation = true
            let failsAt = failsAfter
            failsAfter = nil
            let pieces = [
                "It means **he had little patience** ", "with people he thought *foolish*. ",
                "The writer half admires it.",
            ]
            answering = Task {
                // A pause before each piece, so that there is time to stop part way.
                for (index, piece) in pieces.enumerated() {
                    try? await Task.sleep(for: .seconds(0.2))
                    guard !Task.isCancelled else { return }
                    if index == failsAt {
                        onEvent?(id, .failed(.signedOut))
                        return
                    }
                    onEvent?(id, .text(piece))
                }
                onEvent?(id, .finished)
            }
        }

        func end() {
            answering?.cancel()
            hasConversation = false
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

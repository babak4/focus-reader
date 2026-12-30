// Launch arguments for checking the reading window by eye without recording the screen.
#if DEBUG
import AppKit
import ReaderCore

/// `-sample` opens the sample book. With it:
/// - `-position 0,2,0`: start at this chapter, paragraph and word
/// - `-dark` or `-light`, `-size 30`, `-font Verdana`
/// - `-window 900x560`
/// - `-do key:space,click:450x500,wait:2`: act in turn; keys are space, left, right, up, down,
///   and aloud, which turns on reading aloud; clicks are from the top left
/// - `-snapshot /path/out.png`: draw the window into this file and quit
///
/// A run that acts or takes a snapshot has no voice, so that it never makes a sound.
struct DebugOptions {
    private let arguments: [String]

    init(_ arguments: [String]) {
        self.arguments = arguments
    }

    var sample: Bool { arguments.contains("-sample") }

    var position: Position {
        let parts = numbers("-position", separator: ",")
        guard parts.count == 3 else { return Position(chapter: 0, paragraph: 0, word: 0) }
        return Position(chapter: parts[0], paragraph: parts[1], word: parts[2])
    }

    func apply(to style: inout ReadingStyle) {
        if arguments.contains("-dark") { style.dark = true }
        if arguments.contains("-light") { style.dark = false }
        if let size = value("-size").flatMap(Double.init) { style.size = size }
        if let font = value("-font").flatMap(ReadingFont.init) { style.font = font }
    }

    /// Carries out the actions and the snapshot, once the window is up.
    @MainActor func run(_ session: ReaderSession, speech: SpeechPacer) {
        let snapshot = value("-snapshot")
        if snapshot != nil || value("-do") != nil { speech.voiceID = "" }
        // Stays out of the Dock and leaves the keyboard with whoever has it.
        if snapshot != nil { NSApp.setActivationPolicy(.accessory) }
        Task {
            try? await Task.sleep(for: .seconds(0.5))
            guard let window = NSApp.windows.first(where: \.isVisible) else {
                fatalError("No window to act on")
            }
            let size = numbers("-window", separator: "x")
            if size.count == 2 {
                window.setContentSize(NSSize(width: size[0], height: size[1]))
                try? await Task.sleep(for: .seconds(0.3))
            }
            for action in value("-do")?.split(separator: ",") ?? [] {
                await perform(String(action), in: window, session: session)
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

    @MainActor private func perform(
        _ action: String, in window: NSWindow, session: ReaderSession
    ) async {
        let parts = action.split(separator: ":").map(String.init)
        switch (parts[0], parts.last ?? "") {
        case ("key", "aloud"):
            session.voiceOn = true
        case ("key", let name):
            let codes: [String: UInt16] = [
                "space": 49, "left": 123, "right": 124, "down": 125, "up": 126,
            ]
            post(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: " ",
                charactersIgnoringModifiers: " ", isARepeat: false, keyCode: codes[name]!))
        case ("click", let place):
            let point = place.split(separator: "x").compactMap { Double($0) }
            let location = NSPoint(x: point[0], y: window.frame.height - point[1])
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                post(NSEvent.mouseEvent(
                    with: type, location: location, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: 1))
            }
        case ("wait", let seconds):
            try? await Task.sleep(for: .seconds(Double(seconds) ?? 0))
            return
        default:
            fatalError("Unknown action \(action)")
        }
        try? await Task.sleep(for: .seconds(0.25))
        let at = session.position
        print("\(action): \(session.state) at \(at.chapter),\(at.paragraph),\(at.word)")
        fflush(stdout)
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
#endif

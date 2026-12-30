// The reading window: the title and chapter, the paragraph, the controls and progress.
import AppKit
import ReaderCore
import SwiftUI

/// The fonts on offer, which all come with macOS.
enum ReadingFont: String, CaseIterable {
    case georgia = "Georgia"
    case newYork = "New York"
    case sanFrancisco = "San Francisco"
    case verdana = "Verdana"

    func font(size: CGFloat, traits: NSFontDescriptor.SymbolicTraits) -> NSFont {
        let system = NSFont.systemFont(ofSize: size)
        let plain: NSFont = switch self {
        case .georgia, .verdana: NSFont(name: rawValue, size: size) ?? system
        case .newYork:
            system.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) }
                ?? system
        case .sanFrancisco: system
        }
        guard !traits.isEmpty else { return plain }
        let descriptor = plain.fontDescriptor.withSymbolicTraits(
            plain.fontDescriptor.symbolicTraits.union(traits))
        return NSFont(descriptor: descriptor, size: size) ?? plain
    }
}

/// How the text looks. The defaults are those of a first launch.
struct ReadingStyle: Equatable {
    var font = ReadingFont.georgia
    var size = 23.0
    var dark = false
    var linesAbove = 1
    var linesBelow = 2

    var palette: Palette { dark ? .dark : .light }
}

struct Palette {
    let background, text, dim, soft, mark, line, panel: NSColor

    static var light: Palette {
        Palette(
            background: color(0xfaf8f3), text: color(0x24221e), dim: color(0xa39e93),
            soft: color(0x77726a), mark: color(0xffe08a), line: color(0xe2ddd2),
            panel: color(0xfffdf8))
    }

    static var dark: Palette {
        Palette(
            background: color(0x191a1c), text: color(0xe8e4db), dim: color(0x5e5d5a),
            soft: color(0x96938c), mark: color(0x6a4f14), line: color(0x303134),
            panel: color(0x232427))
    }

    private static func color(_ hex: Int) -> NSColor {
        NSColor(
            srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }
}

/// How long the mouse rests during playback before the controls go.
private let restTime: Duration = .seconds(1.5)

struct ReaderView: View {
    let book: Book
    let session: ReaderSession
    let style: ReadingStyle
    /// The controls stay while this is true.
    var settingsOpen = false
    /// The Aa button was pressed.
    let onSettings: () -> Void

    @State private var controlsHidden = false
    @State private var contentsOpen = false
    /// Where the mouse last was, and whether that is over this view.
    @State private var pointer = CGPoint.zero
    @State private var pointerInside = false
    @State private var fading: Task<Void, Never>?

    var body: some View {
        let palette = style.palette
        ZStack {
            Color(nsColor: palette.background).ignoresSafeArea()
            VStack(spacing: 0) {
                header
                CurrentParagraph(session: session, style: style)
                footer
            }
        }
        .foregroundStyle(Color(nsColor: palette.text))
        .preferredColorScheme(style.dark ? .dark : .light)
        .background(KeyCatcher(onKey: press))
        .onContinuousHover(coordinateSpace: .global) { phase in
            switch phase {
            case .active(let place):
                // Only movement counts, not the view changing under a resting mouse.
                guard place != pointer else { return }
                pointer = place
                pointerInside = true
                wake()
            case .ended:
                pointerInside = false
            }
        }
        .onChange(of: session.state, initial: true) { wake() }
        .onChange(of: settingsOpen) { wake() }
        .onChange(of: contentsOpen) { wake() }
        .onDisappear { fading?.cancel() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(book.title).lineLimit(1)
            Text("·").accessibilityHidden(true)
            ChapterButton(book: book, session: session, isOpen: $contentsOpen)
                .layoutPriority(1)
            Spacer(minLength: 12)
            Button("Aa", action: onSettings)
                .buttonStyle(ReaderButtonStyle(palette: style.palette))
                .accessibilityLabel("Reading settings")
                .fading(controlsHidden)
        }
        .font(.system(size: 13))
        .foregroundStyle(Color(nsColor: style.palette.soft))
        .padding(.horizontal, 20)
        .frame(height: 40)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            // Always there, so that a message moves nothing.
            Text(session.errorMessage ?? " ")
                .font(.system(size: 12))
                .foregroundStyle(Color(nsColor: style.palette.soft))
                .lineLimit(1)
                .frame(height: 22)
                .accessibilityHidden(session.errorMessage == nil)
            ControlsView(session: session, palette: style.palette)
                .fading(controlsHidden)
            ProgressBars(session: session, palette: style.palette)
                .padding(.top, 8)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private func press(_ key: ReaderKey) {
        switch key {
        case .playPause: session.togglePlay()
        case .sentenceBack: session.sentenceBack()
        case .sentenceForward: session.sentenceForward()
        case .paragraphBack: session.paragraphBack()
        case .paragraphForward: session.paragraphForward()
        }
    }

    /// Shows the controls and, during playback, starts the wait to hide them and the mouse.
    private func wake() {
        controlsHidden = false
        fading?.cancel()
        guard session.state == .playing, !settingsOpen, !contentsOpen else { return }
        fading = Task {
            try? await Task.sleep(for: restTime)
            guard !Task.isCancelled else { return }
            controlsHidden = true
            if pointerInside, NSApp.isActive {
                NSCursor.setHiddenUntilMouseMoves(true)
            }
        }
    }
}

private extension View {
    func fading(_ hidden: Bool) -> some View {
        opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
            .animation(.easeInOut(duration: 0.4), value: hidden)
    }
}

/// Apart from the rest so that a new word redraws only what shows it.
private struct CurrentParagraph: View {
    let session: ReaderSession
    let style: ReadingStyle

    var body: some View {
        ParagraphView(paragraph: session.paragraph, position: session.position, style: style)
    }
}

/// The chapter's name, which opens the contents list.
private struct ChapterButton: View {
    let book: Book
    let session: ReaderSession
    @Binding var isOpen: Bool

    var body: some View {
        let title = session.chapter.title
        Button {
            isOpen = true
        } label: {
            Text(title).lineLimit(1).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Contents")
        .accessibilityValue(title)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            ContentsList(
                entries: book.toc,
                current: book.toc.lastIndex { $0.position <= session.position }
            ) { entry in
                session.jump(to: entry.position)
                isOpen = false
            }
        }
    }
}

private struct ContentsList: View {
    let entries: [TOCEntry]
    /// The entry being read.
    let current: Int?
    let pick: (TOCEntry) -> Void

    private let rowHeight: CGFloat = 26

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(entries.indices, id: \.self) { index in
                        row(index)
                    }
                }
                .padding(8)
            }
            .onAppear { scroller.scrollTo(current, anchor: .center) }
        }
        .frame(width: 300, height: min(360, CGFloat(entries.count) * rowHeight + 16))
        // Or the list takes the muted colour of the header it hangs from.
        .foregroundStyle(Color(nsColor: .labelColor))
    }

    private func row(_ index: Int) -> some View {
        let entry = entries[index]
        return Button {
            pick(entry)
        } label: {
            Text(entry.title)
                .lineLimit(1)
                .fontWeight(index == current ? .semibold : .regular)
                .padding(.leading, CGFloat(entry.depth) * 14 + 6)
                .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(index == current ? .isSelected : [])
        .id(Optional(index))
    }
}

private enum ReaderKey {
    case playPause, sentenceBack, sentenceForward, paragraphBack, paragraphForward

    init?(_ event: NSEvent) {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift])
        else { return nil }
        switch event.keyCode {
        case 49: self = .playPause
        case 123: self = .sentenceBack
        case 124: self = .sentenceForward
        case 126: self = .paragraphBack
        case 125: self = .paragraphForward
        default: return nil
        }
    }
}

/// Takes the reading keys ahead of whatever has focus, so that no button swallows Space.
private struct KeyCatcher: NSViewRepresentable {
    let onKey: (ReaderKey) -> Void

    func makeNSView(context: Context) -> KeyCatcherView {
        KeyCatcherView()
    }

    func updateNSView(_ view: KeyCatcherView, context: Context) {
        view.onKey = onKey
    }
}

private final class KeyCatcherView: NSView {
    var onKey: ((ReaderKey) -> Void)?
    private var monitor: Any?

    /// Listens for as long as the view is in a window, and only to that window's keys.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === window, let key = ReaderKey(event) else {
                return event
            }
            // Held arrows repeat; a held Space must not flicker between play and pause.
            if !(event.isARepeat && key == .playPause) { onKey?(key) }
            return nil
        }
    }
}

// The reading window: the title and chapter, the paragraph, the controls and progress.
import AppKit
import ReaderCore
import SwiftUI

/// How long the mouse rests during playback before the controls go.
private let restTime: Duration = .seconds(1.5)
/// A window narrower than this has a shorter speed slider.
private let narrowWidth: CGFloat = 760

struct ReaderView: View {
    let model: AppModel
    let book: Book
    let session: ReaderSession
    let style: ReadingStyle

    @State private var controlsHidden = false
    @State private var contentsOpen = false
    /// Where the mouse last was, and whether that is over this view.
    @State private var pointer = CGPoint.zero
    @State private var pointerInside = false
    @State private var fading: Task<Void, Never>?
    @State private var narrow = false
    @State private var holdingSpeed = false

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
        .background(KeyCatcher(settingsOpen: model.panel != nil, onKey: press))
        .onGeometryChange(for: Bool.self) {
            $0.size.width < narrowWidth
        } action: {
            narrow = $0
        }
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
        .onChange(of: model.panel) { wake() }
        .onChange(of: holdingSpeed) { wake() }
        .onChange(of: contentsOpen) {
            // The text must not run on behind the list.
            if contentsOpen { session.interrupt() } else { session.endInterruption() }
            wake()
        }
        .onDisappear { fading?.cancel() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(book.title).lineLimit(1)
            Text("·").accessibilityHidden(true)
            ChapterButton(book: book, session: session, isOpen: $contentsOpen)
                .layoutPriority(1)
            Spacer(minLength: 12)
            Button("Books", action: model.closeBook)
                .buttonStyle(.plain)
                .padding(.trailing, 6)
                .accessibilityLabel("Back to the books")
                .fading(controlsHidden)
            Button("Aa") { model.toggle(.type) }
                .buttonStyle(ReaderButtonStyle(palette: style.palette))
                .accessibilityLabel("Font settings")
                .fading(controlsHidden)
            Button("Reading") { model.toggle(.reading) }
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
            ControlsView(
                model: model, session: session, palette: style.palette, narrow: narrow,
                onHoldSpeed: { holdingSpeed = $0 }
            )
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
        case .escape: model.closePanel()
        }
    }

    /// Shows the controls and, during playback, starts the wait to hide them and the mouse.
    private func wake() {
        controlsHidden = false
        fading?.cancel()
        guard session.state == .playing, model.panel == nil, !holdingSpeed, !contentsOpen
        else { return }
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

extension View {
    fileprivate func fading(_ hidden: Bool) -> some View {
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
                current: book.tocIndex(at: session.position)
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
    case playPause, sentenceBack, sentenceForward, paragraphBack, paragraphForward, escape

    init?(_ event: NSEvent) {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift])
        else { return nil }
        switch event.keyCode {
        case 49: self = .playPause
        case 123: self = .sentenceBack
        case 124: self = .sentenceForward
        case 126: self = .paragraphBack
        case 125: self = .paragraphForward
        case 53: self = .escape
        default: return nil
        }
    }
}

/// Takes the reading keys ahead of whatever has focus, so that no button swallows Space.
private struct KeyCatcher: NSViewRepresentable {
    let settingsOpen: Bool
    let onKey: (ReaderKey) -> Void

    func makeNSView(context: Context) -> KeyCatcherView {
        KeyCatcherView()
    }

    func updateNSView(_ view: KeyCatcherView, context: Context) {
        view.settingsOpen = settingsOpen
        view.onKey = onKey
    }
}

private final class KeyCatcherView: NSView {
    var settingsOpen = false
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
            // While the settings are open, a control there that has the keyboard keeps its
            // keys, though a slider has no use for Space.
            if settingsOpen, key != .escape, let control = window?.firstResponder as? NSControl,
                !(control is KeyedSlider && key == .playPause)
            {
                return event
            }
            // Held arrows repeat; a held Space must not flicker between play and pause.
            if !(event.isARepeat && key == .playPause) { onKey?(key) }
            return nil
        }
    }
}

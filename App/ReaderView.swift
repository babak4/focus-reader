// The reading window: the title and chapter, the paragraph, the controls and progress.
import AppKit
import ReaderCore
import SwiftUI

/// How long the mouse rests during playback before the controls go.
private let restTime: Duration = .seconds(1.5)
/// A window narrower than this has a shorter speed slider and no word beside the books icon.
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
    @State private var height: CGFloat = 0
    @State private var menuOpen = false
    @State private var holdingSpeed = false

    var body: some View {
        let palette = style.palette
        ZStack {
            Color(nsColor: palette.background).ignoresSafeArea()
            VStack(spacing: 0) {
                TopBar(
                    model: model, book: book, session: session, style: style,
                    hidden: controlsHidden, narrow: narrow,
                    contentsOpen: $contentsOpen)
                CurrentParagraph(session: session, style: style)
                askPanel
                footer
            }
        }
        .foregroundStyle(Color(nsColor: palette.text))
        .background(
            KeyCatcher(panelOpen: model.panel != nil, agreeing: isAgreeing, onKey: press)
        )
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            height = $0
        }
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
        .onChange(of: session.state, initial: true) {
            // Pressing Play is going back to reading.
            if session.state == .playing, model.panel == .ask { model.closePanel() }
            wake()
        }
        .onChange(of: model.panel) { wake() }
        .onChange(of: holdingSpeed) { wake() }
        // The bar stays while one of its menus is open.
        .onReceive(
            NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)
        ) { _ in
            menuOpen = true
            wake()
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)
        ) { _ in
            menuOpen = false
            wake()
        }
        .onChange(of: contentsOpen) {
            // The text must not run on behind the list.
            if contentsOpen {
                session.interrupt(.contents)
            } else {
                session.endInterruption(.contents)
            }
            wake()
        }
        .onDisappear { fading?.cancel() }
    }

    /// The panel for asking is waiting for the reader to agree to what is sent.
    private var isAgreeing: Bool {
        model.panel == .ask && model.current?.discussion.needsAgreement == true
    }

    @ViewBuilder private var askPanel: some View {
        if model.panel == .ask, let discussion = model.current?.discussion {
            AskPanel(
                model: model, discussion: discussion, style: style,
                maxHeight: askPanelMaxHeight(
                    window: height, lineHeight: (style.size * 1.7).rounded()))
        }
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
        guard session.state == .playing, model.panel == nil, !holdingSpeed, !contentsOpen, !menuOpen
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
    let panelOpen: Bool
    let agreeing: Bool
    let onKey: (ReaderKey) -> Void

    func makeNSView(context: Context) -> KeyCatcherView {
        KeyCatcherView()
    }

    func updateNSView(_ view: KeyCatcherView, context: Context) {
        view.panelOpen = panelOpen
        view.agreeing = agreeing
        view.onKey = onKey
    }
}

private final class KeyCatcherView: NSView {
    var panelOpen = false
    var agreeing = false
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
            // While a box is being typed in, every key is its own. Esc closes the panel, but
            // first is for an input method to drop what it is composing.
            if panelOpen, let text = window?.firstResponder as? NSTextView, text.isEditable,
                key != .escape || text.hasMarkedText()
            {
                return event
            }
            // Space is for pressing Continue or Cancel, not for starting to read past them.
            if agreeing, key == .playPause { return event }
            // While a panel is open, a control there that has the keyboard keeps its
            // keys, though a slider has no use for Space.
            if panelOpen, key != .escape, let control = window?.firstResponder as? NSControl,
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

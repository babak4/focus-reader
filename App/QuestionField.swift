// The box a question is typed in: a text view that asks on Return and grows with what is typed.
import AppKit
import SwiftUI

@MainActor private let questionFont = NSFont.systemFont(ofSize: 14)

struct QuestionField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    let palette: Palette
    /// How many lines it grows to before it scrolls.
    var maxLines = 4
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let view = QuestionTextView(frame: .zero)
        view.delegate = context.coordinator
        view.font = questionFont
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        // What is typed is what is sent.
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.inlinePredictionType = .no
        view.drawsBackground = false
        // Room above and below is left to whoever draws the box, or a scrolled line shows in part.
        view.textContainerInset = NSSize(width: 4, height: 0)
        view.isVerticallyResizable = true
        view.autoresizingMask = .width
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView = true

        let scroller = NSScrollView()
        scroller.drawsBackground = false
        scroller.hasVerticalScroller = true
        scroller.autohidesScrollers = true
        scroller.documentView = view
        return scroller
    }

    func updateNSView(_ scroller: NSScrollView, context: Context) {
        guard let view = scroller.documentView as? QuestionTextView else { return }
        context.coordinator.field = self
        let text = text
        // Only a change from outside, or what an input method is composing would be lost.
        if text != context.coordinator.known {
            context.coordinator.known = text
            // What an input method is composing would otherwise come back over the new text.
            if view.hasMarkedText() {
                // Not heard, or ending the composition would hand the old text back.
                view.delegate = nil
                view.inputContext?.discardMarkedText()
                view.unmarkText()
                view.delegate = context.coordinator
            }
            view.string = text
            view.undoManager?.removeAllActions()
        }
        view.textColor = palette.text
        view.insertionPointColor = palette.text
        view.prompt = prompt
        view.promptColor = palette.soft
        view.setAccessibilityLabel(prompt)
        view.needsDisplay = true
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, nsView scroller: NSScrollView, context: Context
    ) -> CGSize? {
        guard let width = proposal.width, width.isFinite,
            let view = scroller.documentView as? QuestionTextView
        else { return nil }
        // Measured apart from the box, which a width that is only being tried must not resize.
        let storage = NSTextStorage(string: view.string, attributes: [.font: questionFont])
        let manager = NSLayoutManager()
        let room = width - 2 * view.textContainerInset.width
        let container = NSTextContainer(size: NSSize(width: max(0, room), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = view.textContainer?.lineFragmentPadding ?? 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        let line = manager.defaultLineHeight(for: questionFont)
        let used = min(max(manager.usedRect(for: container).height, line), line * CGFloat(maxLines))
        // The storage owns the layout, and must outlive the measuring.
        return withExtendedLifetime(storage) { CGSize(width: width, height: ceil(used)) }
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var field: QuestionField
        /// What the box and the binding last agreed on.
        var known = ""

        init(_ field: QuestionField) {
            self.field = field
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            known = view.string
            field.text = view.string
            // The box grows only after this, so where to scroll to is looked at again then.
            DispatchQueue.main.async { view.scrollRangeToVisible(view.selectedRange()) }
        }

        /// An input method's own Return, which takes what it offers, never comes here.
        func textView(_ view: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline(_:)):
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                    view.insertNewlineIgnoringFieldEditor(nil)
                } else {
                    field.onSubmit()
                }
            // Tab leaves the box, as it would any other.
            case #selector(NSResponder.insertTab(_:)):
                view.window?.selectNextKeyView(nil)
            case #selector(NSResponder.insertBacktab(_:)):
                view.window?.selectPreviousKeyView(nil)
            default:
                return false
            }
            return true
        }
    }
}

/// Takes the keyboard when it appears, and shows what to type while it is empty.
private final class QuestionTextView: NSTextView {
    var prompt = ""
    var promptColor = NSColor.secondaryLabelColor

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        // Not until SwiftUI has finished putting it there.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            window?.makeFirstResponder(self)
            setSelectedRange(NSRange(location: (string as NSString).length, length: 0))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        let padding = textContainer?.lineFragmentPadding ?? 0
        (prompt as NSString).draw(
            at: NSPoint(x: textContainerOrigin.x + padding, y: textContainerOrigin.y),
            withAttributes: [.font: questionFont, .foregroundColor: promptColor])
    }
}

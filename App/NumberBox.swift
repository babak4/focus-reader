// A whole number in a box to type in, with an arrow above it and one below to step it.
import AppKit
import SwiftUI

private let boxWidth: CGFloat = 44

struct NumberBox: View {
    /// Says what the number is, as "Lines above": the box's label, and part of the arrows'.
    let name: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let style: ReadingStyle

    @State private var editing = false

    var body: some View {
        let palette = style.palette
        let shape = RoundedRectangle(cornerRadius: 6)
        VStack(spacing: 1) {
            arrow("chevron.up", "More", by: 1)
            NumberField(name: name, value: $value, range: range, style: style, editing: $editing)
                .frame(width: boxWidth - 8)
                .frame(width: boxWidth, height: 24)
                .background(Color(nsColor: palette.background), in: shape)
                .overlay(shape.strokeBorder(Color(nsColor: editing ? palette.soft : palette.line)))
            arrow("chevron.down", "Fewer", by: -1)
        }
    }

    private func arrow(_ symbol: String, _ word: String, by step: Int) -> some View {
        let allowed = range.contains(value + step)
        return Button {
            if allowed { value += step }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .frame(width: boxWidth, height: 15)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color(nsColor: allowed ? style.palette.soft : style.palette.dim))
        .disabled(!allowed)
        .accessibilityLabel("\(word) \(name.lowercased())")
    }
}

/// The box itself. What is typed applies at once, kept within the range; when typing ends the box
/// shows the value in force.
private struct NumberField: NSViewRepresentable {
    let name: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let style: ReadingStyle
    @Binding var editing: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NumberTextField {
        let field = NumberTextField()
        field.delegate = context.coordinator
        field.formatter = DigitsFormatter()
        field.isBordered = false
        field.drawsBackground = false
        // The box around it shows that it has the keyboard.
        field.focusRingType = .none
        field.alignment = .center
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        return field
    }

    func updateNSView(_ field: NumberTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.box = self
        field.textColor = style.palette.text
        // For the colour of the selection.
        field.appearance = NSAppearance(named: style.dark ? .darkAqua : .aqua)
        field.setAccessibilityLabel(name)
        field.onFocus = { editing = true }
        // While it is typed in, only a change from elsewhere replaces what is there.
        if field.currentEditor() == nil || value != coordinator.known {
            field.show(value)
        }
        coordinator.known = value
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, nsView field: NumberTextField, context: Context
    ) -> CGSize? {
        CGSize(width: proposal.width ?? boxWidth, height: field.intrinsicContentSize.height)
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var box: NumberField
        /// The value the box was last given, or itself set.
        var known: Int

        init(_ box: NumberField) {
            self.box = box
            known = box.value
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NumberTextField,
                let text = field.currentEditor()?.string, !text.isEmpty
            else { return }
            // Only too many digits to hold fail to be a number.
            set(Int(text) ?? box.range.upperBound)
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NumberTextField else { return }
            field.stopWatchingClicks()
            field.stringValue = String(known)
            box.editing = false
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard let field = control as? NumberTextField else { return false }
            switch command {
            // Gives up the keyboard, so that Space and the arrows are reading keys again.
            case #selector(NSResponder.insertNewline(_:)):
                field.window?.makeFirstResponder(nil)
            case #selector(NSResponder.moveUp(_:)):
                set(known + 1)
                field.show(known)
            case #selector(NSResponder.moveDown(_:)):
                set(known - 1)
                field.show(known)
            default:
                return false
            }
            return true
        }

        private func set(_ number: Int) {
            known = min(max(number, box.range.lowerBound), box.range.upperBound)
            box.value = known
        }
    }
}

/// Selects all of itself when clicked, and gives up the keyboard at a click anywhere else.
private final class NumberTextField: NSTextField {
    var onFocus: (() -> Void)?
    private var monitor: Any?

    func show(_ number: Int) {
        let text = String(number)
        // Setting the field's own value would end the typing.
        if let editor = currentEditor() {
            editor.string = text
            editor.selectAll(nil)
        } else {
            stringValue = text
        }
    }

    /// The window gives the field the keyboard, which selects its contents, before calling this. The
    /// standard one would then put a caret where the click was.
    override func mouseDown(with event: NSEvent) {
        if currentEditor() == nil { window?.makeFirstResponder(self) }
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        (currentEditor() as? NSTextView)?.insertionPointColor = textColor ?? .labelColor
        watchClicks()
        onFocus?()
        return true
    }

    override func viewWillMove(toWindow window: NSWindow?) {
        super.viewWillMove(toWindow: window)
        if window == nil { stopWatchingClicks() }
    }

    private func watchClicks() {
        stopWatchingClicks()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            if let self, event.window === window, currentEditor() != nil,
                !bounds.contains(convert(event.locationInWindow, from: nil))
            {
                window?.makeFirstResponder(nil)
            }
            return event
        }
    }

    func stopWatchingClicks() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// Lets nothing but digits into the box.
private final class DigitsFormatter: Formatter {
    override func string(for object: Any?) -> String? {
        object as? String
    }

    override func getObjectValue(
        _ object: AutoreleasingUnsafeMutablePointer<AnyObject?>?, for string: String,
        errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?
    ) -> Bool {
        object?.pointee = string as NSString
        return true
    }

    override func isPartialStringValid(
        _ partialString: String, newEditingString: AutoreleasingUnsafeMutablePointer<NSString?>?,
        errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?
    ) -> Bool {
        partialString.allSatisfy { ("0"..."9").contains($0) }
    }
}

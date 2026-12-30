// The slider behind the settings and the speed.
import AppKit
import SwiftUI

/// A slider that takes the keyboard when clicked, so that the arrow keys then move it by steps.
/// (A SwiftUI one does so only with keyboard navigation switched on, and draws tick marks.)
struct StepSlider: NSViewRepresentable {
    let name: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    /// The mouse has taken hold of the slider, or let go.
    var onHold: ((Bool) -> Void)?
    /// False leaves the keyboard where it is, so that the reading keys go on working.
    var takesKeyboard = true

    func makeNSView(context: Context) -> KeyedSlider {
        let slider = KeyedSlider()
        slider.target = slider
        slider.action = #selector(KeyedSlider.moved)
        slider.controlSize = .small
        return slider
    }

    func updateNSView(_ slider: KeyedSlider, context: Context) {
        slider.minValue = range.lowerBound
        slider.maxValue = range.upperBound
        slider.step = step
        slider.doubleValue = value
        slider.onMove = { value = $0 }
        slider.onHold = onHold
        slider.takesKeyboard = takesKeyboard
        slider.setAccessibilityLabel(name)
    }
}

final class KeyedSlider: NSSlider {
    var step = 1.0
    var onMove: ((Double) -> Void)?
    var onHold: ((Bool) -> Void)?

    var takesKeyboard = true

    override var acceptsFirstResponder: Bool { takesKeyboard }

    override func mouseDown(with event: NSEvent) {
        if takesKeyboard { window?.makeFirstResponder(self) }
        onHold?(true)
        // Returns once the mouse is let go.
        super.mouseDown(with: event)
        onHold?(false)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123, 125: nudge(by: -step)
        case 124, 126: nudge(by: step)
        default: super.keyDown(with: event)
        }
    }

    private func nudge(by change: Double) {
        doubleValue += change
        moved()
    }

    /// Settles on a whole step and reports it.
    @objc func moved() {
        // Rounded again to two places, or 13 steps of 0.1 would be 1.3000000000000003.
        let stepped = ((doubleValue / step).rounded() * step * 100).rounded() / 100
        doubleValue = stepped
        onMove?(doubleValue)
    }
}

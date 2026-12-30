// The panel behind the Aa button. Every change applies at once.
import AppKit
import ReaderCore
import SwiftUI

private let controlWidth: CGFloat = 150

struct SettingsPanel: View {
    let model: AppModel
    /// Reading aloud, so that the speed shown is the voice's.
    let aloud: Bool
    let style: ReadingStyle

    var body: some View {
        let palette = style.palette
        let shape = RoundedRectangle(cornerRadius: 10)
        // Scrolls only in a window too short for it.
        ViewThatFits(in: .vertical) {
            rows
            ScrollView { rows }
        }
        .frame(width: 286)
        .font(.system(size: 13))
        .foregroundStyle(Color(nsColor: palette.text))
        // The shadow is the box's alone, or the words would cast their own.
        .background(
            shape.fill(Color(nsColor: palette.panel))
                .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
        )
        .overlay(shape.strokeBorder(Color(nsColor: palette.line)))
    }

    private var rows: some View {
        @Bindable var storage = model.storage
        return VStack(spacing: 3) {
            row("Font") {
                Picker("Font", selection: $storage.settings.font) {
                    ForEach(ReadingFont.allCases, id: \.rawValue) { Text($0.rawValue) }
                }
                .labelsHidden()
            }
            row("Size") {
                StepSlider(
                    name: "Size", value: $storage.settings.size,
                    range: ReaderCore.Settings.sizes, step: 1)
            }
            row("Speed") { speed }
            row("Lines above") { lines("Lines above", $storage.settings.linesAbove) }
            row("Lines below") { lines("Lines below", $storage.settings.linesBelow) }
            row("Dark theme") {
                checkbox(
                    "Dark theme",
                    Binding(
                        get: { style.dark }, set: { storage.settings.dark = $0 }))
            }
            row("Wait after each paragraph") {
                checkbox("Wait after each paragraph", $storage.settings.waitAfterParagraph)
            }
            row("Voice") {
                Picker(
                    "Voice",
                    selection: Binding(
                        get: { model.voiceID }, set: { storage.settings.voiceID = $0 })
                ) {
                    if model.voices.isEmpty { Text("None").tag("") }
                    ForEach(model.voices) { Text($0.name).tag($0.id) }
                }
                .labelsHidden()
            }
            Text(voiceHint)
                .font(.system(size: 11))
                .foregroundStyle(Color(nsColor: style.palette.soft))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    /// Where to get more voices than those listed.
    private var voiceHint: String {
        model.voices.contains { $0.id.hasPrefix(kokoroVoicePrefix) }
            ? "More voices can be downloaded in System Settings or added via Kokoro."
            : "Better voices can be downloaded in System Settings."
    }

    /// The speed of whichever way of reading is on.
    private var speed: some View {
        let storage = model.storage
        let settings = storage.settings
        let multiple = settings.listenSpeed.formatted(.number.precision(.fractionLength(0...2)))
        return HStack(spacing: 6) {
            if aloud {
                StepSlider(
                    name: "Listening speed",
                    value: Binding(
                        get: { storage.settings.listenSpeed },
                        set: { storage.settings.listenSpeed = $0 }),
                    range: ReaderCore.Settings.listenSpeeds, step: 0.1,
                    // Or the sentence would start again at every step the drag crosses.
                    onHold: { model.speedHeld = $0 })
            } else {
                let speeds = ReaderCore.Settings.speeds
                StepSlider(
                    name: "Words per minute",
                    value: Binding(
                        get: { Double(storage.settings.wpm) },
                        set: { storage.settings.wpm = Int($0) }),
                    range: Double(speeds.lowerBound)...Double(speeds.upperBound), step: 10)
            }
            Text(aloud ? "\(multiple)×" : "\(settings.wpm) wpm")
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(Color(nsColor: style.palette.soft))
                .frame(width: 54, alignment: .trailing)
        }
    }

    private func lines(_ name: String, _ count: Binding<Int>) -> some View {
        let counts = ReaderCore.Settings.lineCounts
        return StepSlider(
            name: name,
            value: Binding(
                get: { Double(count.wrappedValue) }, set: { count.wrappedValue = Int($0) }),
            range: Double(counts.lowerBound)...Double(counts.upperBound), step: 1)
    }

    private func checkbox(_ name: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(name, isOn: isOn)
            .toggleStyle(.checkbox)
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func row(_ name: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(name).fixedSize().accessibilityHidden(true)
            Spacer(minLength: 0)
            control().frame(maxWidth: controlWidth, alignment: .trailing)
        }
        .frame(minHeight: 26)
    }
}

/// A slider that takes the keyboard when clicked, so that the arrow keys then move it by steps.
/// (A SwiftUI one does so only with keyboard navigation switched on, and draws tick marks.)
private struct StepSlider: NSViewRepresentable {
    let name: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    /// The mouse has taken hold of the slider, or let go.
    var onHold: ((Bool) -> Void)?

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
        slider.setAccessibilityLabel(name)
    }
}

final class KeyedSlider: NSSlider {
    var step = 1.0
    var onMove: ((Double) -> Void)?
    var onHold: ((Bool) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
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

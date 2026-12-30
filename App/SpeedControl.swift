// How fast the text is read: words per minute in silence, a multiple of the voice's pace aloud.
import ReaderCore
import SwiftUI

struct SpeedControl: View {
    let model: AppModel
    let palette: Palette
    /// The slider's own width.
    let width: CGFloat
    /// The mouse has taken hold of the slider, or let go.
    let onHold: (Bool) -> Void

    var body: some View {
        let storage = model.storage
        let settings = storage.settings
        let aloud = model.isAloud
        let multiple = settings.listenSpeed.formatted(.number.precision(.fractionLength(0...2)))
        HStack(spacing: 6) {
            Group {
                if aloud {
                    StepSlider(
                        name: "Listening speed",
                        value: Binding(
                            get: { storage.settings.listenSpeed },
                            set: { storage.settings.listenSpeed = $0 }),
                        range: ReaderCore.Settings.listenSpeeds, step: 0.1,
                        onHold: hold, takesKeyboard: false)
                } else {
                    let speeds = ReaderCore.Settings.speeds
                    StepSlider(
                        name: "Words per minute",
                        value: Binding(
                            get: { Double(storage.settings.wpm) },
                            set: { storage.settings.wpm = Int($0) }),
                        range: Double(speeds.lowerBound)...Double(speeds.upperBound), step: 10,
                        onHold: hold, takesKeyboard: false)
                }
            }
            .frame(width: width)
            Text(aloud ? "\(multiple)×" : "\(settings.wpm) wpm")
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(Color(nsColor: palette.soft))
                .frame(width: 54, alignment: .trailing)
        }
        .help("Reading speed")
    }

    private func hold(_ held: Bool) {
        // Or the sentence would start again at every step the drag crosses.
        model.speedHeld = held && model.isAloud
        onHold(held)
    }
}

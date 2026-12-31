// The playback controls and the two progress bars under the text.
import ReaderCore
import SwiftUI

struct ReaderButtonStyle: ButtonStyle {
    let palette: Palette
    var isMain = false
    /// What the button opens is open, and it looks held down.
    var isOn = false
    /// With less room at the sides, for a row in a narrow window.
    var isTight = false

    func makeBody(configuration: Configuration) -> some View {
        Face(style: self, configuration: configuration)
    }

    /// Its own view, as only a view can tell whether the button is disabled.
    private struct Face: View {
        let style: ReaderButtonStyle
        let configuration: Configuration

        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let palette = style.palette
            let isMain = style.isMain
            let shape = RoundedRectangle(cornerRadius: 8)
            configuration.label
                .font(.system(size: 13, weight: isMain ? .semibold : .regular))
                .foregroundStyle(Color(nsColor: palette.text))
                .frame(minWidth: isMain ? 40 : nil, minHeight: 16)
                .padding(.vertical, 7)
                .padding(.horizontal, isMain ? (style.isTight ? 14 : 20) : (style.isTight ? 8 : 11))
                .background(Color(nsColor: style.isOn ? palette.line : palette.panel), in: shape)
                .overlay(shape.strokeBorder(Color(nsColor: style.isOn ? palette.soft : palette.line)))
                .contentShape(shape)
                .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.6 : 1)
        }
    }
}

struct ControlsView: View {
    let model: AppModel
    let session: ReaderSession
    let palette: Palette
    /// The window is narrow: the speed slider gives up some of its length, the buttons some of
    /// their room, and Ask is only its icon.
    let narrow: Bool
    /// The speed slider is taken hold of, or let go.
    let onHoldSpeed: (Bool) -> Void

    var body: some View {
        HStack(spacing: narrow ? 6 : 8) {
            button("Previous paragraph", action: session.paragraphBack) {
                Image(systemName: "backward.end.fill")
                Text("Para")
            }
            button("Previous sentence", action: session.sentenceBack) {
                Image(systemName: "arrowtriangle.left.fill")
                Text("Sentence")
            }
            let playing = session.state == .playing
            Button(playing ? "Pause" : "Play", action: session.togglePlay)
                .buttonStyle(ReaderButtonStyle(palette: palette, isMain: true, isTight: narrow))
            button("Next sentence", action: session.sentenceForward) {
                Text("Sentence")
                Image(systemName: "arrowtriangle.right.fill")
            }
            button("Next paragraph", action: session.paragraphForward) {
                Text("Para")
                Image(systemName: "forward.end.fill")
            }
            SpeedControl(
                model: model, palette: palette, width: narrow ? 60 : 120, onHold: onHoldSpeed
            )
            .padding(.leading, narrow ? 2 : 10)
            if model.canAsk { askButton }
        }
        .fixedSize()
    }

    private var askButton: some View {
        let isOpen = model.panel == .ask
        return Button(action: model.toggleAsk) {
            HStack(spacing: 4) {
                Image(systemName: "questionmark.bubble")
                if !narrow { Text("Ask") }
            }
        }
        .buttonStyle(ReaderButtonStyle(palette: palette, isOn: isOpen, isTight: narrow))
        // Not on an image note, though an open panel can still be closed there.
        .disabled(!model.canToggleAsk)
        .help("Ask a question")
        .accessibilityLabel("Ask a question")
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    private func button(
        _ name: String, action: @escaping () -> Void, @ViewBuilder label: () -> some View
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4, content: label)
        }
        .buttonStyle(ReaderButtonStyle(palette: palette, isTight: narrow))
        .accessibilityLabel(name)
    }
}

/// How far into the chapter and the book. Numbers show only to a paused reader who points.
struct ProgressBars: View {
    let session: ReaderSession
    let palette: Palette

    @State private var hovering = false

    var body: some View {
        let progress = session.progress
        let numbered = hovering && session.state != .playing
        VStack(spacing: 2) {
            row("Chapter", progress.chapter, numbered: numbered)
            row("Book", progress.book, numbered: numbered)
        }
        .font(.system(size: 11))
        .foregroundStyle(Color(nsColor: palette.soft))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    private func row(_ name: String, _ share: Double, numbered: Bool) -> some View {
        let percent = share.formatted(.percent.precision(.fractionLength(0)).rounded(rule: .down))
        return HStack(spacing: 10) {
            Text(name).frame(width: 52, alignment: .leading)
            Capsule()
                .fill(Color(nsColor: palette.line))
                .overlay(alignment: .leading) {
                    GeometryReader { bar in
                        Capsule()
                            .fill(Color(nsColor: palette.soft))
                            .frame(width: bar.size.width * share)
                    }
                }
                .frame(height: 3)
            // Keeps its room when unseen, so the bars do not change length.
            Text(percent)
                .monospacedDigit()
                .frame(width: 32, alignment: .trailing)
                .opacity(numbered ? 1 : 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) progress")
        .accessibilityValue(percent)
    }
}

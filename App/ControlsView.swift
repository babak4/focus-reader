// The playback controls and the two progress bars under the text.
import ReaderCore
import SwiftUI

struct ReaderButtonStyle: ButtonStyle {
    let palette: Palette
    var isMain = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        configuration.label
            .font(.system(size: 13, weight: isMain ? .semibold : .regular))
            .foregroundStyle(Color(nsColor: palette.text))
            .frame(minWidth: isMain ? 40 : nil, minHeight: 16)
            .padding(.vertical, 7)
            .padding(.horizontal, isMain ? 20 : 11)
            .background(Color(nsColor: palette.panel), in: shape)
            .overlay(shape.strokeBorder(Color(nsColor: palette.line)))
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct ControlsView: View {
    let session: ReaderSession
    let palette: Palette

    var body: some View {
        HStack(spacing: 8) {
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
                .buttonStyle(ReaderButtonStyle(palette: palette, isMain: true))
            button("Next sentence", action: session.sentenceForward) {
                Text("Sentence")
                Image(systemName: "arrowtriangle.right.fill")
            }
            button("Next paragraph", action: session.paragraphForward) {
                Text("Para")
                Image(systemName: "forward.end.fill")
            }
            Toggle(
                "Read aloud",
                isOn: Binding(
                    get: { session.voiceOn }, set: { session.voiceOn = $0 })
            )
            .toggleStyle(.checkbox)
            .font(.system(size: 13))
            .padding(.leading, 10)
        }
        .fixedSize()
    }

    private func button(
        _ name: String, action: @escaping () -> Void, @ViewBuilder label: () -> some View
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4, content: label)
        }
        .buttonStyle(ReaderButtonStyle(palette: palette))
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

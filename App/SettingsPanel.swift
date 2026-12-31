// The panels for the type and for how the text is read. Every change applies at once.
import ReaderCore
import SwiftUI

private let controlWidth: CGFloat = 150

struct SettingsPanel: View {
    let model: AppModel
    let panel: Panel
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
            switch panel {
            case .type:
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
            case .reading:
                row("Lines above") { lines("Lines above", $storage.settings.linesAbove) }
                row("Lines below") { lines("Lines below", $storage.settings.linesBelow) }
                row("Wait after each paragraph") {
                    checkbox("Wait after each paragraph", $storage.settings.waitAfterParagraph)
                }
                if model.canAsk {
                    row("Ask about") {
                        Picker("Ask about", selection: $storage.settings.askScope) {
                            Text("Paragraph").tag(AskScope.paragraph)
                            Text("Sentence").tag(AskScope.sentence)
                        }
                        .labelsHidden()
                    }
                }
            case .ask:
                // This panel is never shown for it.
                EmptyView()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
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

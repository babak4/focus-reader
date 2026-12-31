// The panel for asking about the text: what goes with the question, what has been said and the
// box for the next question.
import ReaderCore
import SwiftUI

private let widestPanel: CGFloat = 660
/// A panel with less height than this has a shorter box.
private let shortPanel: CGFloat = 170
private let spacing: CGFloat = 8
private let margin: CGFloat = 10
private let endOfExchanges = "end"
private let agreementText =
    "Your question and the passage go to Anthropic through Claude Code, with your account's "
    + "email and basic details of this Mac. Questions count towards your Claude plan's limits."

struct AskPanel: View {
    let model: AppModel
    let discussion: Discussion
    let style: ReadingStyle
    let maxHeight: CGFloat

    /// The heights of what is above and below the exchanges, and of the exchanges in full.
    @State private var headHeight: CGFloat = 0
    @State private var footHeight: CGFloat = 0
    @State private var talkHeight: CGFloat = 0

    var body: some View {
        let palette = style.palette
        VStack(spacing: spacing) {
            header.measured($headHeight)
            if !discussion.exchanges.isEmpty { exchanges }
            foot.measured($footHeight)
        }
        .frame(maxWidth: widestPanel)
        .padding(.horizontal, 20)
        .padding(.vertical, margin)
        .frame(maxWidth: .infinity)
        .font(.system(size: 13))
        .background(Color(nsColor: palette.panel))
        .overlay(alignment: .top) { rule }
        .overlay(alignment: .bottom) { rule }
    }

    private var rule: some View {
        Color(nsColor: style.palette.line).frame(height: 1)
    }

    private var header: some View {
        @Bindable var discussion = discussion
        return HStack(spacing: 8) {
            Text("Ask about").accessibilityHidden(true)
            Picker("Ask about", selection: $discussion.scope) {
                Text("Paragraph").tag(AskScope.paragraph)
                Text("Sentence").tag(AskScope.sentence)
            }
            .pickerStyle(.radioGroup)
            .horizontalRadioGroupLayout()
            .labelsHidden()
            Spacer()
            Button(action: model.closePanel) {
                Image(systemName: "xmark")
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color(nsColor: style.palette.soft))
            .help("Close")
            .accessibilityLabel("Close")
        }
    }

    /// As tall as what has been said, until the panel is as tall as it may be; then it scrolls,
    /// and stays at the end as more arrives.
    private var exchanges: some View {
        let room = maxHeight - headHeight - footHeight - 2 * spacing - 2 * margin
        return ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(discussion.exchanges) { row($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .measured($talkHeight)
                .id(endOfExchanges)
            }
            .defaultScrollAnchor(.bottom)
            .frame(height: max(0, min(talkHeight, room)))
            .onChange(of: talkHeight) { scroller.scrollTo(endOfExchanges, anchor: .bottom) }
        }
    }

    private func row(_ exchange: Discussion.Exchange) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("You")
                .foregroundStyle(Color(nsColor: style.palette.soft))
                .frame(width: 30, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text(exchange.question)
                    .fontWeight(.semibold)
                    .textSelection(.enabled)
                if !exchange.answer.isEmpty {
                    Text(answerText(exchange.answer))
                        .lineSpacing(2)
                        .textSelection(.enabled)
                        .accessibilityLabel("Answer: \(String(answerText(exchange.answer).characters))")
                } else if exchange.state == .answering {
                    Text("…")
                        .foregroundStyle(Color(nsColor: style.palette.soft))
                        .accessibilityLabel("Waiting for the answer")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var foot: some View {
        VStack(alignment: .leading, spacing: spacing) {
            if let failure = discussion.failure {
                note(failure.message)
            }
            if !discussion.hasText {
                note("There is no text here to ask about.")
            } else if discussion.needsAgreement {
                agreement
            } else {
                question
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func note(_ words: String) -> some View {
        Text(words)
            .foregroundStyle(Color(nsColor: style.palette.soft))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var agreement: some View {
        VStack(alignment: .leading, spacing: spacing) {
            Text(agreementText).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: discussion.decline)
                    .buttonStyle(ReaderButtonStyle(palette: style.palette))
                Button("Continue", action: discussion.agree)
                    .buttonStyle(ReaderButtonStyle(palette: style.palette, isMain: true))
            }
        }
    }

    private var question: some View {
        @Bindable var discussion = discussion
        let palette = style.palette
        let shape = RoundedRectangle(cornerRadius: 8)
        return HStack(alignment: .bottom, spacing: 8) {
            QuestionField(
                text: $discussion.draft,
                prompt: discussion.exchanges.isEmpty ? "Ask a question…" : "Ask a follow-up…",
                palette: palette, maxLines: maxHeight < shortPanel ? 2 : 4,
                onSubmit: discussion.ask
            )
            .padding(.vertical, 7)
            .background(Color(nsColor: palette.background), in: shape)
            .overlay(shape.strokeBorder(Color(nsColor: palette.line)))
            if discussion.isAnswering {
                Button("Stop", action: discussion.stop)
                    .buttonStyle(ReaderButtonStyle(palette: palette, isMain: true))
            } else {
                Button("Ask", action: discussion.ask)
                    .buttonStyle(ReaderButtonStyle(palette: palette, isMain: true))
                    .disabled(!discussion.canAsk)
            }
        }
    }
}

extension View {
    /// Keeps `height` at this view's own.
    fileprivate func measured(_ height: Binding<CGFloat>) -> some View {
        onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            height.wrappedValue = $0
        }
    }
}

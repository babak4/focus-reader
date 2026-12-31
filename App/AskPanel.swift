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
/// This near the last line still counts as being at the end.
private let endSlack: CGFloat = 8
private let agreementText =
    "Your question and the passage go to Anthropic through Claude Code, with your account's "
    + "email and basic details of this Mac. Questions count towards your Claude plan's limits."

struct AskPanel: View {
    let model: AppModel
    let discussion: Discussion
    let style: ReadingStyle
    let maxHeight: CGFloat

    /// The heights of what is above and below the exchanges.
    @State private var headHeight: CGFloat = 0
    @State private var footHeight: CGFloat = 0

    var body: some View {
        let palette = style.palette
        VStack(spacing: spacing) {
            header.measured($headHeight)
            if !discussion.exchanges.isEmpty {
                Exchanges(
                    discussion: discussion, palette: style.palette,
                    room: maxHeight - headHeight - footHeight - 2 * spacing - 2 * margin)
            }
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

/// What has been said, as tall as that is until it fills its room; then it scrolls. It keeps
/// to the end as more arrives, unless the reader has scrolled back to an earlier answer.
private struct Exchanges: View {
    let discussion: Discussion
    let palette: Palette
    let room: CGFloat

    /// The height of the exchanges in full.
    @State private var talkHeight: CGFloat = 0
    @State private var atEnd = true

    var body: some View {
        let height = max(0, min(talkHeight, room))
        ScrollViewReader { scroller in
            let follow = { if atEnd { scroller.scrollTo(endOfExchanges, anchor: .bottom) } }
            ScrollView {
                ExchangeRows(discussion: discussion, palette: palette)
                    .measured($talkHeight)
                    .id(endOfExchanges)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .frame(height: height)
            .onScrollGeometryChange(for: Scrolled.self) {
                Scrolled(
                    offset: $0.contentOffset.y, talk: $0.contentSize.height,
                    room: $0.containerSize.height)
            } action: { old, new in
                // With all of it in view, the reader is at its end, whatever was resized.
                if new.talk <= new.room + endSlack { atEnd = true }
                // Otherwise only a move with nothing resized is the reader's own, or a scroll to the end.
                guard old.talk == new.talk, old.room == new.room else { return }
                atEnd = new.offset + new.room >= new.talk - endSlack
            }
            // One just asked is what the reader is looking for.
            .onChange(of: discussion.exchanges.last?.id) { old, new in
                if (new ?? 0) > (old ?? 0) { atEnd = true }
            }
            .onChange(of: talkHeight) { follow() }
            .onChange(of: height) { follow() }
        }
    }

    private struct Scrolled: Equatable {
        let offset, talk, room: CGFloat
    }
}

/// Apart from what is around them, so that typing does not build them again.
private struct ExchangeRows: View {
    let discussion: Discussion
    let palette: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(discussion.exchanges) { exchange in
                ExchangeRow(
                    exchange: exchange, palette: palette, canAskAgain: !discussion.isAnswering,
                    askAgain: { discussion.askAgain(exchange.id) })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ExchangeRow: View {
    let exchange: Discussion.Exchange
    let palette: Palette
    let canAskAgain: Bool
    let askAgain: () -> Void

    var body: some View {
        let soft = Color(nsColor: palette.soft)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("You")
                .foregroundStyle(soft)
                .frame(width: 30, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text(exchange.question)
                    .fontWeight(.semibold)
                    .textSelection(.enabled)
                if !exchange.answer.isEmpty {
                    let answer = answerText(exchange.answer)
                    Text(answer)
                        .lineSpacing(2)
                        .textSelection(.enabled)
                        .accessibilityLabel("Answer: \(String(answer.characters))")
                } else if exchange.state == .answering {
                    Text("…")
                        .foregroundStyle(soft)
                        .accessibilityLabel("Waiting for the answer")
                }
                if exchange.state == .failed {
                    Button("Ask again", action: askAgain)
                        .buttonStyle(ReaderButtonStyle(palette: palette))
                        .disabled(!canAskAgain)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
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

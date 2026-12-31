// What is sent with a question about the text, and how much room the panel for asking takes.
import Foundation

/// How much of the text is sent with a question.
public enum AskScope: String, Codable, CaseIterable, Sendable {
    case paragraph, sentence
}

extension Paragraph {
    /// The text to ask about when reading `word`, or nil if there is none, as for an image note.
    public func passage(_ scope: AskScope, at word: Int) -> String? {
        guard !words.isEmpty else { return nil }
        switch scope {
        case .paragraph:
            return text
        case .sentence:
            guard let sentence = sentences.first(where: { $0.contains(word) }) else { return nil }
            let start = words[sentence.lowerBound].range.location
            let end = NSMaxRange(words[sentence.upperBound - 1].range)
            return (text as NSString).substring(with: NSRange(location: start, length: end - start))
        }
    }
}

/// The most height the panel may take: half the window, but in a short one no more than leaves
/// the bars (144 points) and a line and a half of the text.
public func askPanelMaxHeight(window: Double, lineHeight: Double) -> Double {
    min(window / 2, window - 144 - 1.5 * lineHeight)
}

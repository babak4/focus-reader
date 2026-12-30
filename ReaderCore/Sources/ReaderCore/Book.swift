// The plain structure a book is turned into: chapters, paragraphs, sentences and words.
import Foundation

/// A word in a book. All three indexes are zero-based.
public struct Position: Codable, Hashable, Comparable, Sendable {
    public var chapter, paragraph, word: Int

    public init(chapter: Int, paragraph: Int, word: Int) {
        self.chapter = chapter
        self.paragraph = paragraph
        self.word = word
    }

    public static func < (left: Position, right: Position) -> Bool {
        (left.chapter, left.paragraph, left.word) < (right.chapter, right.paragraph, right.word)
    }
}

public struct Word: Sendable {
    /// UTF-16 range in `Paragraph.text`.
    public let range: NSRange

    public init(range: NSRange) {
        self.range = range
    }
}

public enum Emphasis: Sendable {
    case italic, bold
}

public struct Paragraph: Sendable {
    public enum Kind: Sendable {
        case text, heading, imageNote
    }

    public let kind: Kind
    public let text: String
    public let words: [Word]
    /// Ranges of word indexes.
    public let sentences: [Range<Int>]
    /// UTF-16 ranges in `text`.
    public let emphasis: [(NSRange, Emphasis)]

    /// Words and sentences are worked out from the text. A heading is one sentence, so that its
    /// number is not read apart from its name, and an image note has neither.
    public init(kind: Kind = .text, text: String, emphasis: [(NSRange, Emphasis)] = []) {
        self.kind = kind
        self.text = text
        self.emphasis = emphasis
        var (words, sentences) = kind == .imageNote ? ([], []) : splitSentences(text)
        if kind == .heading, !words.isEmpty {
            sentences = [words.indices]
        }
        self.words = words
        self.sentences = sentences
    }
}

public struct Chapter: Sendable {
    public let title: String
    public let paragraphs: [Paragraph]

    public init(title: String, paragraphs: [Paragraph]) {
        self.title = title
        self.paragraphs = paragraphs
    }
}

public struct TOCEntry: Sendable {
    public let title: String
    public let depth: Int
    public let position: Position

    public init(title: String, depth: Int, position: Position) {
        self.title = title
        self.depth = depth
        self.position = position
    }
}

public struct Book: Sendable {
    public let id: String
    public let title: String
    public let chapters: [Chapter]
    public let toc: [TOCEntry]

    public init(id: String, title: String, chapters: [Chapter], toc: [TOCEntry]) {
        self.id = id
        self.title = title
        self.chapters = chapters
        self.toc = toc
    }

    /// The contents entry being read at `place`: the one furthest on that has been reached, and of
    /// entries at the same place the last listed, which is the most deeply nested.
    public func tocIndex(at place: Position) -> Int? {
        toc.indices.filter { toc[$0].position <= place }
            .max { (toc[$0].position, $0) < (toc[$1].position, $1) }
    }
}

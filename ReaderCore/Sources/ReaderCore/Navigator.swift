// Moves through a book by sentence and paragraph, and measures how far into it a place is.

/// Apart from `clamp`, every method expects a place that exists in the book.
public struct Navigator: Sendable {
    private let book: Book
    /// Every paragraph in reading order, as the position of its first word.
    private let starts: [Position]
    /// The index in `starts` of each chapter's first paragraph, then the number of paragraphs.
    private let firstParagraphs: [Int]
    /// The number of words ahead of each paragraph in `starts`, then the number in the book.
    private let wordsBefore: [Int]

    public init(book: Book) {
        var starts: [Position] = []
        var firstParagraphs: [Int] = []
        var wordsBefore = [0]
        for (chapterIndex, chapter) in book.chapters.enumerated() {
            firstParagraphs.append(starts.count)
            for (paragraphIndex, paragraph) in chapter.paragraphs.enumerated() {
                starts.append(Position(chapter: chapterIndex, paragraph: paragraphIndex, word: 0))
                wordsBefore.append(wordsBefore[wordsBefore.count - 1] + paragraph.words.count)
            }
        }
        firstParagraphs.append(starts.count)
        self.book = book
        self.starts = starts
        self.firstParagraphs = firstParagraphs
        self.wordsBefore = wordsBefore
    }

    /// The first word of the sentence at `p`. An image note is its own start.
    public func sentenceStart(of p: Position) -> Position {
        var start = p
        start.word = paragraph(at: p).sentences.last { $0.lowerBound <= p.word }?.lowerBound ?? 0
        return start
    }

    /// The start of this sentence, or of the one before if already there.
    public func sentenceBack(from p: Position) -> Position {
        let start = sentenceStart(of: p)
        if start.word < p.word { return start }
        var previous = p
        if p.word == 0 {
            guard let before = readable(before: p) else { return firstReadable(or: p) }
            previous = before
            previous.word = paragraph(at: before).words.count
        }
        previous.word -= 1
        return sentenceStart(of: previous)
    }

    /// The start of the next sentence, or nil if there is none.
    public func sentenceForward(from p: Position) -> Position? {
        if let next = paragraph(at: p).sentences.first(where: { $0.lowerBound > p.word }) {
            return Position(chapter: p.chapter, paragraph: p.paragraph, word: next.lowerBound)
        }
        return paragraphForward(from: p, includingNotes: false)
    }

    /// The start of this paragraph, or of the one before if already there.
    public func paragraphBack(from p: Position) -> Position {
        if p.word > 0 {
            return Position(chapter: p.chapter, paragraph: p.paragraph, word: 0)
        }
        return readable(before: p) ?? firstReadable(or: p)
    }

    /// The start of the next paragraph, or nil if there is none.
    public func paragraphForward(from p: Position, includingNotes: Bool) -> Position? {
        starts[(index(of: p) + 1)...].first {
            isReadable($0) || (includingNotes && paragraph(at: $0).kind == .imageNote)
        }
    }

    /// The words before `p` as a share of its chapter's words and of the book's. Zero where
    /// there are no words.
    public func progress(at p: Position) -> (chapter: Double, book: Double) {
        let first = wordsBefore[firstParagraphs[p.chapter]]
        let end = wordsBefore[firstParagraphs[p.chapter + 1]]
        let before = wordsBefore[index(of: p)] + p.word
        return (share(before - first, of: end - first), share(before, of: wordsBefore[starts.count]))
    }

    /// Brings `p` into the book by taking each index in turn: the chapter into the book, then the
    /// paragraph into that chapter, then the word into that paragraph. So a chapter out of range
    /// keeps the paragraph and word indexes, in the first or last chapter. Needs a book whose
    /// chapters all have paragraphs, as an imported one does.
    public func clamp(_ p: Position) -> Position {
        var place = p
        place.chapter = max(0, min(p.chapter, book.chapters.count - 1))
        let paragraphs = book.chapters[place.chapter].paragraphs
        place.paragraph = max(0, min(p.paragraph, paragraphs.count - 1))
        place.word = max(0, min(p.word, paragraphs[place.paragraph].words.count - 1))
        return place
    }

    private func paragraph(at p: Position) -> Paragraph {
        book.chapters[p.chapter].paragraphs[p.paragraph]
    }

    private func index(of p: Position) -> Int {
        firstParagraphs[p.chapter] + p.paragraph
    }

    /// Whether there are words to read here, which an image note has not.
    private func isReadable(_ p: Position) -> Bool {
        !paragraph(at: p).words.isEmpty
    }

    private func readable(before p: Position) -> Position? {
        starts[..<index(of: p)].last(where: isReadable)
    }

    /// Where moving back ends up when nothing is before: never on a leading note.
    private func firstReadable(or p: Position) -> Position {
        starts.first(where: isReadable) ?? p
    }

    private func share(_ words: Int, of total: Int) -> Double {
        total == 0 ? 0 : Double(words) / Double(total)
    }
}

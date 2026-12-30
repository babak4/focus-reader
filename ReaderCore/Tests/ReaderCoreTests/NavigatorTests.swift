import Testing

@testable import ReaderCore

private func text(_ string: String) -> Paragraph { Paragraph(text: string) }
private let note = Paragraph(kind: .imageNote, text: "image skipped")

private func book(_ chapters: [[Paragraph]]) -> Book {
    Book(
        id: "id", title: "Title",
        chapters: chapters.map { Chapter(title: "", paragraphs: $0) }, toc: [])
}

private func at(_ chapter: Int, _ paragraph: Int, _ word: Int) -> Position {
    Position(chapter: chapter, paragraph: paragraph, word: word)
}

/// Ten words. Sentences start at words 0 and 3 of (0, 1), word 0 of (0, 2), and words 0 and 2 of
/// (2, 0). The book starts and ends with a note, and its middle chapter is only a note.
private let navigator = Navigator(
    book: book([
        [note, text("One two three. Four five."), text("Six seven.")],
        [note],
        [text("Eight nine. Ten."), note],
    ]))

struct NavigatorTests {
    @Test func aSentenceStartsAtItsFirstWord() {
        #expect(navigator.sentenceStart(of: at(0, 1, 2)) == at(0, 1, 0))
        #expect(navigator.sentenceStart(of: at(0, 1, 3)) == at(0, 1, 3))
        #expect(navigator.sentenceStart(of: at(0, 1, 4)) == at(0, 1, 3))
        #expect(navigator.sentenceStart(of: at(1, 0, 0)) == at(1, 0, 0))
    }

    @Test func sentenceBackGoesToTheStartAndThenToThePreviousSentence() {
        #expect(navigator.sentenceBack(from: at(0, 1, 4)) == at(0, 1, 3))
        #expect(navigator.sentenceBack(from: at(0, 1, 3)) == at(0, 1, 0))
    }

    @Test func sentenceBackReachesThePreviousParagraphsLastSentence() {
        #expect(navigator.sentenceBack(from: at(0, 2, 0)) == at(0, 1, 3))
    }

    @Test func sentenceBackCrossesChaptersAndSkipsNotes() {
        #expect(navigator.sentenceBack(from: at(2, 0, 0)) == at(0, 2, 0))
        #expect(navigator.sentenceBack(from: at(1, 0, 0)) == at(0, 2, 0))
        #expect(navigator.sentenceBack(from: at(2, 1, 0)) == at(2, 0, 2))
    }

    @Test func sentenceForwardGoesToTheNextSentence() {
        #expect(navigator.sentenceForward(from: at(0, 1, 1)) == at(0, 1, 3))
        #expect(navigator.sentenceForward(from: at(0, 1, 3)) == at(0, 2, 0))
        #expect(navigator.sentenceForward(from: at(0, 0, 0)) == at(0, 1, 0))
    }

    @Test func sentenceForwardCrossesChaptersAndSkipsNotes() {
        #expect(navigator.sentenceForward(from: at(0, 2, 1)) == at(2, 0, 0))
    }

    @Test func sentenceForwardIsNilAtTheEndOfTheBook() {
        #expect(navigator.sentenceForward(from: at(2, 0, 2)) == nil)
        #expect(navigator.sentenceForward(from: at(2, 1, 0)) == nil)
    }

    @Test func paragraphBackGoesToTheStartAndThenToThePreviousParagraph() {
        #expect(navigator.paragraphBack(from: at(0, 2, 1)) == at(0, 2, 0))
        #expect(navigator.paragraphBack(from: at(0, 2, 0)) == at(0, 1, 0))
    }

    @Test func paragraphBackCrossesChaptersAndSkipsNotes() {
        #expect(navigator.paragraphBack(from: at(2, 0, 0)) == at(0, 2, 0))
        #expect(navigator.paragraphBack(from: at(2, 1, 0)) == at(2, 0, 0))
    }

    @Test func movingBackAtTheStartStaysAtTheFirstReadablePlace() {
        for place in [at(0, 1, 0), at(0, 0, 0)] {
            #expect(navigator.sentenceBack(from: place) == at(0, 1, 0))
            #expect(navigator.paragraphBack(from: place) == at(0, 1, 0))
        }
    }

    @Test func paragraphForwardCanSkipNotes() {
        #expect(navigator.paragraphForward(from: at(0, 1, 2), includingNotes: false) == at(0, 2, 0))
        #expect(navigator.paragraphForward(from: at(0, 2, 0), includingNotes: false) == at(2, 0, 0))
        #expect(navigator.paragraphForward(from: at(2, 0, 0), includingNotes: false) == nil)
    }

    @Test func paragraphForwardCanStopOnNotes() {
        #expect(navigator.paragraphForward(from: at(0, 2, 0), includingNotes: true) == at(1, 0, 0))
        #expect(navigator.paragraphForward(from: at(1, 0, 0), includingNotes: true) == at(2, 0, 0))
        #expect(navigator.paragraphForward(from: at(2, 0, 0), includingNotes: true) == at(2, 1, 0))
        #expect(navigator.paragraphForward(from: at(2, 1, 0), includingNotes: true) == nil)
    }

    @Test func progressIsWordsBeforeTheCurrentOneDividedByTheTotal() {
        #expect(navigator.progress(at: at(0, 1, 0)) == (chapter: 0, book: 0))
        #expect(navigator.progress(at: at(0, 2, 0)) == (chapter: 5.0 / 7, book: 0.5))
        #expect(navigator.progress(at: at(2, 0, 2)) == (chapter: 2.0 / 3, book: 0.9))
    }

    @Test func progressInAChapterWithoutWordsIsZero() {
        #expect(navigator.progress(at: at(1, 0, 0)) == (chapter: 0, book: 0.7))
    }

    @Test func progressInABookWithoutWordsIsZero() {
        let pictures = Navigator(book: book([[note, note]]))
        #expect(pictures.progress(at: at(0, 1, 0)) == (chapter: 0, book: 0))
    }

    @Test func clampKeepsAValidPlace() {
        #expect(navigator.clamp(at(0, 1, 4)) == at(0, 1, 4))
        #expect(navigator.clamp(at(1, 0, 0)) == at(1, 0, 0))
    }

    @Test func clampBringsEachIndexIntoRange() {
        #expect(navigator.clamp(at(9, 0, 0)) == at(2, 0, 0))
        #expect(navigator.clamp(at(0, 9, 0)) == at(0, 2, 0))
        #expect(navigator.clamp(at(0, 1, 9)) == at(0, 1, 4))
        #expect(navigator.clamp(at(1, 0, 3)) == at(1, 0, 0))
        #expect(navigator.clamp(at(-1, -1, -1)) == at(0, 0, 0))
    }
}

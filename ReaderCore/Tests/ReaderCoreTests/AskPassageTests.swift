import Testing

@testable import ReaderCore

struct AskPassageTests {
    private let text = Paragraph(text: "One two, three. Four five.")

    @Test func theParagraphIsAllOfItsText() {
        #expect(text.passage(.paragraph, at: 3) == "One two, three. Four five.")
    }

    @Test func theSentenceIsTheOneHoldingTheWord() {
        #expect(text.passage(.sentence, at: 2) == "One two, three.")
        #expect(text.passage(.sentence, at: 3) == "Four five.")
    }

    @Test func anImageNoteHasNoPassage() {
        let note = Paragraph(kind: .imageNote, text: "image skipped")

        #expect(note.passage(.paragraph, at: 0) == nil)
        #expect(note.passage(.sentence, at: 0) == nil)
    }

    @Test func thePanelTakesHalfATallWindowAndLeavesALineInAShortOne() {
        #expect(askPanelMaxHeight(window: 800, lineHeight: 39) == 400)
        // 360 less the bars (144) and a line and a half.
        #expect(askPanelMaxHeight(window: 360, lineHeight: 58) == 129)
    }
}

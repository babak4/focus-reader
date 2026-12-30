// A few passages of a public-domain book, for looking at the reading window.
#if DEBUG
    import Foundation
    import ReaderCore

    /// The opening of chapters of Kenneth Grahame's The Wind in the Willows (1908), cut and
    /// arranged to have headings, a long paragraph, short ones and a skipped picture.
    func sampleBook() -> Book {
        let chapters = [
            chapter(
                "1. The River Bank",
                [
                    text(
                        "The Mole had been working very hard all the morning, spring-cleaning his little home. First with brooms, then with dusters; then on ladders and steps and chairs, with a brush and a pail of whitewash; till he had dust in his throat and eyes, and splashes of whitewash all over his black fur, and an aching back and weary arms. Spring was moving in the air above and in the earth below and around him, penetrating even his dark and lowly little house with its spirit of divine discontent and longing. It was small wonder, then, that he suddenly flung down his brush on the floor, said ‘Bother!’ and ‘O blow!’ and also ‘Hang spring-cleaning!’ and bolted out of the house without even waiting to put on his coat."
                    ),
                    text("‘This is fine!’ he said to himself."),
                    Paragraph(kind: .imageNote, text: "image skipped"),
                    text(
                        "The sunshine struck hot on his fur, soft breezes caressed his heated brow, and after the seclusion of the cellarage he had lived in so long the carol of happy birds fell on his dulled hearing almost like a shout."
                    ),
                ]),
            chapter(
                "2. The Open Road",
                [
                    text(
                        "‘Ratty,’ said the Mole suddenly, one bright summer morning, ‘if you please, I want to ask you a favour.’",
                        italic: "favour"),
                    text("The Rat was sitting on the river bank, singing a little song."),
                ]),
            chapter(
                "3. The Wild Wood",
                [
                    text(
                        "The Mole had long wanted to make the acquaintance of the Badger. He seemed, by all accounts, to be such an important personage and, though rarely visible, to make his unseen influence felt by everybody about the place."
                    )
                ]),
            chapter(
                "4. Mr. Badger",
                [
                    text(
                        "They waited patiently for what seemed a very long time, stamping in the snow to keep their feet warm."
                    )
                ]),
        ]
        let toc = chapters.enumerated().map { index, chapter in
            TOCEntry(
                title: chapter.title, depth: 0,
                position: Position(chapter: index, paragraph: 0, word: 0))
        }
        return Book(id: "sample", title: "The Wind in the Willows", chapters: chapters, toc: toc)
    }

    /// A chapter that opens with its title as a heading.
    private func chapter(_ title: String, _ paragraphs: [Paragraph]) -> Chapter {
        Chapter(title: title, paragraphs: [Paragraph(kind: .heading, text: title)] + paragraphs)
    }

    private func text(_ text: String, italic: String? = nil) -> Paragraph {
        let emphasis: [(NSRange, Emphasis)] =
            italic.map { [((text as NSString).range(of: $0), .italic)] } ?? []
        return Paragraph(text: text, emphasis: emphasis)
    }
#endif

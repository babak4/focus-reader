import Foundation
import Testing

@testable import ReaderCore

struct SentenceSplitterTests {
    private func words(_ text: String) -> [String] {
        splitSentences(text).words.map { (text as NSString).substring(with: $0.range) }
    }

    private func sentences(_ text: String) -> [String] {
        let split = splitSentences(text)
        return split.sentences.map { sentence in
            split.words[sentence].map { (text as NSString).substring(with: $0.range) }.joined(separator: " ")
        }
    }

    @Test func anHonorificDoesNotEndASentence() {
        let split = splitSentences("Mr. Smith left. He ran.")
        #expect(split.words.count == 5)
        #expect(split.sentences == [0..<3, 3..<5])
    }

    @Test(arguments: [
        "Mrs. Otter came.", "Dr. Toad drove.", "We saw St. Paul's.",
        "Bring food, e.g. Bread.", "The host, i.e. Badger, slept.",
        "(Mr. Toad was out.)", "He met a friend\u{2014}Mr. Toad.",
    ])
    func commonAbbreviationsDoNotEndASentence(text: String) {
        #expect(sentences(text) == [text])
    }

    @Test(arguments: ["‘Bother!’ said Mole.", "“Why?” asked the Rat.", "\"Stop!\" cried Toad."])
    func aLowercaseWordContinuesTheSentence(text: String) {
        #expect(sentences(text) == [text])
    }

    @Test func wordsSplitOnlyOnWhitespace() {
        #expect(
            words("It was spring-cleaning time\u{2014}at last.")
                == ["It", "was", "spring-cleaning", "time\u{2014}at", "last."])
        #expect(words("  two\u{00A0}\n words ") == ["two", "words"])
    }

    @Test func rangesAreInUTF16Units() {
        let split = splitSentences("🐭 ran. Café shut.")
        #expect(
            split.words.map(\.range) == [
                NSRange(location: 0, length: 2), NSRange(location: 3, length: 4),
                NSRange(location: 8, length: 4), NSRange(location: 13, length: 5),
            ])
    }

    @Test func everyWordBelongsToExactlyOneSentence() {
        let split = splitSentences("One. Two! Three? “Four,” she said. . . Five")
        #expect(split.sentences.flatMap { Array($0) } == Array(split.words.indices))
        #expect(split.sentences.allSatisfy { !$0.isEmpty })
    }

    @Test(arguments: ["", "   "])
    func textWithoutWordsHasNoSentences(text: String) {
        let split = splitSentences(text)
        #expect(split.words.isEmpty)
        #expect(split.sentences.isEmpty)
    }
}

// Finds the words and sentences of one paragraph.
import Foundation
import NaturalLanguage

/// Abbreviations after which the system's tokenizer may wrongly end a sentence.
private let abbreviations: Set<String> = ["Mr.", "Mrs.", "Dr.", "St.", "e.g.", "i.e."]

/// Splits text into words (runs without whitespace) and sentences (ranges of word indexes).
func splitSentences(_ text: String) -> (words: [Word], sentences: [Range<Int>]) {
    let words = wordRanges(text)
    guard !words.isEmpty else { return ([], []) }

    let tokenizer = NLTokenizer(unit: .sentence)
    tokenizer.string = text
    tokenizer.setLanguage(.english)
    let breaks = tokenizer.tokens(for: text.startIndex..<text.endIndex)
        .map { NSRange($0, in: text).location }

    let string = text as NSString
    var sentences: [Range<Int>] = []
    var start = 0
    var nextBreak = 0
    for index in words.indices {
        // A break inside a word takes effect at the following word.
        var crossedBreak = false
        while nextBreak < breaks.count, breaks[nextBreak] <= words[index].range.location {
            crossedBreak = true
            nextBreak += 1
        }
        guard crossedBreak, index > 0,
              !endsWithAbbreviation(string.substring(with: words[index - 1].range)),
              !startsLowercase(string.substring(with: words[index].range))
        else { continue }
        sentences.append(start..<index)
        start = index
    }
    sentences.append(start..<words.count)
    return (words, sentences)
}

private func wordRanges(_ text: String) -> [Word] {
    var words: [Word] = []
    var offset = 0
    var start: Int?
    func endWord() {
        if let from = start {
            words.append(Word(range: NSRange(location: from, length: offset - from)))
            start = nil
        }
    }
    for scalar in text.unicodeScalars {
        if scalar.properties.isWhitespace {
            endWord()
        } else if start == nil {
            start = offset
        }
        offset += UTF16.width(scalar)
    }
    endWord()
    return words
}

/// Looks past anything attached in front, such as a bracket or a dash.
private func endsWithAbbreviation(_ word: String) -> Bool {
    let tail = word.reversed().prefix { $0.isLetter || $0 == "." }
    return abbreviations.contains(String(tail.reversed()))
}

/// Looks past opening quotes and brackets.
private func startsLowercase(_ word: String) -> Bool {
    word.first { $0.isLetter || $0.isNumber }?.isLowercase ?? false
}

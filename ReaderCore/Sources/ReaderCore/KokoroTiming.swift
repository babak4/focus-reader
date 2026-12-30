// When each word of a sentence is spoken, worked out from the tokens Kokoro returns with its audio.
import Foundation

/// A piece of the text, often only part of a word, and when it is heard, in seconds from the start
/// of the audio.
public struct TimedToken: Sendable, Equatable {
    public let text: String
    public let start: TimeInterval
    public let end: TimeInterval

    public init(text: String, start: TimeInterval, end: TimeInterval) {
        self.text = text
        self.start = start
        self.end = end
    }
}

/// Every word of the sentence, as the reader splits it, with the time it begins. Times never go back.
public func wordTimings(
    for sentence: String, tokens: [TimedToken], totalDuration: TimeInterval
) -> [(time: TimeInterval, range: NSRange)] {
    let ranges = splitSentences(sentence).words.map(\.range)
    var starts = tokenStarts(of: ranges, in: sentence, tokens: tokens)
    // Tokens that match less than half of the words are not to be trusted for any of them.
    if starts.count * 2 < ranges.count { starts = [:] }

    let duration = max(0, totalDuration)
    let timed = starts.keys.sorted()
    var timings: [(time: TimeInterval, range: NSRange)] = []
    var before = (location: 0, time: 0.0)
    var next = 0
    for (index, range) in ranges.enumerated() {
        let time: TimeInterval
        if let start = starts[index] {
            time = start
            before = (range.location, start)
            next += 1
        } else {
            // Between the timed words on either side, or the ends of the audio, by position.
            let after =
                next < timed.count
                ? (location: ranges[timed[next]].location, time: starts[timed[next]]!)
                : (location: sentence.utf16.count, time: duration)
            let share = Double(range.location - before.location) / Double(after.location - before.location)
            time = before.time + share * (after.time - before.time)
        }
        timings.append((min(max(time, timings.last?.time ?? 0), duration), range))
    }
    return timings
}

/// The time of the first token found in each word, by word index.
private func tokenStarts(
    of words: [NSRange], in sentence: String, tokens: [TimedToken]
) -> [Int: TimeInterval] {
    // Both sides are compared without whitespace, so that only the characters have to agree.
    let source = comparable(sentence)
    let spoken = tokens.map { comparable($0.text).map(\.unit) }
    // The characters the two have in common, in order. Unlike a search from the last match, this
    // finds its place again after any number of missing or unfamiliar tokens.
    let changes = spoken.flatMap { $0 }.difference(from: source.map(\.unit))
    var removed: Set<Int> = []
    var inserted: Set<Int> = []
    for change in changes {
        switch change {
        case .remove(let offset, _, _): removed.insert(offset)
        case .insert(let offset, _, _): inserted.insert(offset)
        }
    }
    var kept = source.indices.filter { !removed.contains($0) }.makeIterator()

    var starts: [Int: TimeInterval] = [:]
    var offset = 0
    var word = 0
    for (token, units) in zip(tokens, spoken) {
        let found = (offset..<offset + units.count).compactMap { inserted.contains($0) ? nil : kept.next() }
        offset += units.count
        // Letters matched here and there are chance, so a token counts only if it is found whole.
        guard let first = found.first, let last = found.last, found.count == units.count,
            last - first == units.count - 1
        else { continue }
        while NSMaxRange(words[word]) <= source[first].location { word += 1 }
        if starts[word] == nil { starts[word] = token.start }
    }
    return starts
}

/// The UTF-16 units other than whitespace, with where each was, and curly quotes made straight.
private func comparable(_ text: String) -> [(unit: UInt16, location: Int)] {
    text.utf16.enumerated().compactMap { location, unit in
        if let scalar = Unicode.Scalar(unit), scalar.properties.isWhitespace { return nil }
        return switch unit {
        case 0x2018, 0x2019: (0x27, location)
        case 0x201C, 0x201D: (0x22, location)
        default: (unit, location)
        }
    }
}

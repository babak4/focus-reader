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
    let duration = max(0, totalDuration)
    var starts = tokenStarts(of: ranges, in: sentence, tokens: tokens, duration: duration)
    // Tokens that match less than half of the words are not to be trusted for any of them.
    if starts.count * 2 < ranges.count { starts = [:] }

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

/// A token put at one place in the sentence, after those of the placement before it.
private struct Placement {
    let token: Int
    /// Where it is among the characters other than whitespace.
    let at: Range<Int>
    /// How good the chain of placements ending with this one is.
    let score: Double
    let previous: Int?
}

/// The time of the first token found in each word, by word index.
private func tokenStarts(
    of words: [NSRange], in sentence: String, tokens: [TimedToken], duration: TimeInterval
) -> [Int: TimeInterval] {
    // Both sides are compared without whitespace, so that only the characters have to agree.
    let source = comparable(sentence)
    let units = source.map(\.unit)
    let length = Double(sentence.utf16.count)

    func splitsWord(before index: Int) -> Bool {
        index > 0 && index < source.count && source[index - 1].location + 1 == source[index].location
            && isLetterOrDigit(units[index - 1]) && isLetterOrDigit(units[index])
    }

    // Tokens are placed whole and in order, so that one is never spelled out of the letters of
    // several words. Of all such placements the best covers the most characters, then cuts into the
    // fewest words, then puts each token nearest to where its time says it should be.
    var placements: [Placement] = []
    /// The best placement ending at or before each place.
    var best = [Int?](repeating: nil, count: source.count + 1)
    func score(_ placement: Int?) -> Double {
        placement.map { placements[$0].score } ?? 0
    }
    for (token, timed) in tokens.enumerated() {
        let wanted = comparable(timed.text).map(\.unit)
        guard !wanted.isEmpty, wanted.count <= units.count else { continue }
        let share = duration > 0 ? timed.start / duration : 0
        // All are worked out before any is offered, so that a token is not placed twice.
        var found: [Placement] = []
        for start in 0...units.count - wanted.count
        where units[start..<start + wanted.count].elementsEqual(wanted) {
            let end = start + wanted.count
            let cuts = (splitsWord(before: start) ? 1 : 0) + (splitsWord(before: end) ? 1 : 0)
            let distance = abs(Double(source[start].location) / length - share)
            let value = Double(wanted.count) * 1_000_000 - Double(cuts) * 1_000 - distance
            found.append(
                Placement(
                    token: token, at: start..<end, score: score(best[start]) + value,
                    previous: best[start]))
        }
        guard let first = found.first else { continue }
        for placement in found {
            if placement.score > score(best[placement.at.upperBound]) {
                best[placement.at.upperBound] = placements.count
            }
            placements.append(placement)
        }
        for end in first.at.upperBound..<source.count where score(best[end]) > score(best[end + 1]) {
            best[end + 1] = best[end]
        }
    }

    var starts: [Int: TimeInterval] = [:]
    var next = best[source.count]
    var word = words.count - 1
    // From the last back to the first, so that the earliest token of a word is the one kept.
    while let index = next {
        let placement = placements[index]
        while words[word].location > source[placement.at.lowerBound].location { word -= 1 }
        starts[word] = tokens[placement.token].start
        next = placement.previous
    }
    return starts
}

private func isLetterOrDigit(_ unit: UInt16) -> Bool {
    Unicode.Scalar(unit).map(CharacterSet.alphanumerics.contains) ?? false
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

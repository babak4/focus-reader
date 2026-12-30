import Foundation
import Testing

@testable import ReaderCore

private func token(_ text: String, _ start: Double, _ end: Double) -> TimedToken {
    TimedToken(text: text, start: start, end: end)
}

private func words(_ timings: [(time: TimeInterval, range: NSRange)], of sentence: String) -> [String] {
    timings.map { (sentence as NSString).substring(with: $0.range) }
}

private func isClose(_ times: [Double], _ expected: [Double]) -> Bool {
    times.count == expected.count && zip(times, expected).allSatisfy { abs($0 - $1) < 0.0001 }
}

// Token dumps measured from Kokoro, 5.050 s of audio.
private let quoted = "Don't stop—the well-known “Mr. Smith” paid $3.50 in 1999, didn't he?"
private let quotedTokens = [
    token("Don't", 0.275, 0.475), token("stop", 0.475, 0.95), token("—", 0.95, 1.025),
    token("the", 1.025, 1.1), token("well", 1.1, 1.325), token("-", 1.325, 1.4),
    token("known", 1.4, 1.8), token("“", 1.8, 1.875), token("Mr.", 1.875, 2.1875),
    token("Smith", 2.1875, 2.6), token("”", 2.6, 2.6875), token("paid", 2.6875, 3.0375),
    token("$", 3.0375, 3.05), token("3.50", 3.05, 3.0625), token("in", 3.0625, 3.1375),
    token("1999", 3.1375, 4.075), token(",", 4.075, 4.1125), token("didn't", 4.1125, 4.325),
    token("he", 4.325, 4.725), token("?", 4.725, 4.95),
]

@Test func aPlainSentenceTakesTheStartOfEachWord() {
    let tokens = [
        token("Hello", 0.35, 0.675), token(",", 0.675, 0.725), token("world", 0.725, 1.4),
        token(".", 1.4, 1.575),
    ]
    let timings = wordTimings(for: "Hello, world.", tokens: tokens, totalDuration: 1.675)
    #expect(words(timings, of: "Hello, world.") == ["Hello,", "world."])
    #expect(timings.map(\.time) == [0.35, 0.725])
}

@Test func splitTokensAndPunctuationBelongToTheReadersWords() {
    let timings = wordTimings(for: quoted, tokens: quotedTokens, totalDuration: 5.05)
    #expect(
        words(timings, of: quoted) == [
            "Don't", "stop—the", "well-known", "“Mr.", "Smith”", "paid", "$3.50", "in", "1999,",
            "didn't", "he?",
        ])
    #expect(
        timings.map(\.time) == [
            0.275, 0.475, 1.1, 1.8, 2.1875, 2.6875, 3.0375, 3.0625, 3.1375, 4.1125, 4.325,
        ])
}

@Test func straightAndCurlyQuotesMatchEachOther() {
    let sentence = "“Don’t,” she said."
    let tokens = [
        token("\"", 0.1, 0.2), token("Don't", 0.2, 0.5), token(",", 0.5, 0.6), token("\"", 0.6, 0.7),
        token("she", 0.7, 0.9), token("said", 0.9, 1.2), token(".", 1.2, 1.3),
    ]
    let timings = wordTimings(for: sentence, tokens: tokens, totalDuration: 1.4)
    #expect(timings.map(\.time) == [0.1, 0.7, 0.9])
}

@Test func repeatedWordsAreTakenInTurn() {
    let tokens = [
        token("She", 0.325, 0.4875), token("said", 0.4875, 0.7125), token("the", 0.7125, 0.8125),
        token("the", 0.8125, 0.9375), token("thing", 0.9375, 1.55), token(".", 1.55, 1.725),
    ]
    let timings = wordTimings(for: "She said the the thing.", tokens: tokens, totalDuration: 1.825)
    #expect(timings.map(\.time) == [0.325, 0.4875, 0.7125, 0.8125, 0.9375])
}

@Test func aTokenMayCarryALineBreak() {
    let tokens = [token("Old", 0.1, 0.4), token("\nNew", 0.4, 0.8), token("York", 0.8, 1.2)]
    let timings = wordTimings(for: "Old\nNew York", tokens: tokens, totalDuration: 1.3)
    #expect(timings.map(\.time) == [0.1, 0.4, 0.8])
}

@Test func aWordWithoutATokenIsTimedBetweenItsNeighbours() {
    let tokens = [token("aa", 1, 2), token("cc", 3, 4), token("dd", 4, 5)]
    let timings = wordTimings(for: "aa bb cc dd", tokens: tokens, totalDuration: 5)
    #expect(timings.map(\.time) == [1, 2, 3, 4])
}

@Test func aLongRunOfMissingTokensDoesNotLoseTheLaterWords() {
    let kept = quotedTokens.filter { !(1.0..<2.65).contains($0.start) }
    let timings = wordTimings(for: quoted, tokens: kept, totalDuration: 5.05)
    #expect(timings.count == 11)
    #expect(timings.suffix(6).map(\.time) == [2.6875, 3.0375, 3.0625, 3.1375, 4.1125, 4.325])
    #expect(zip(timings, timings.dropFirst()).allSatisfy { $0.time < $1.time })
}

@Test func aTokenIsNotSpelledOutOfOtherWordsLetters() {
    let first = [token("that", 2, 3), token("he", 4, 5), token("came", 5, 6)]
    let one = wordTimings(for: "at that time he came", tokens: first, totalDuration: 6)
    #expect(one.map(\.time)[1] == 2)
    #expect(one.map(\.time).suffix(2) == [4, 5])

    let second = [token("and", 3, 4), token("a", 4, 5), token("man", 5, 6)]
    let two = wordTimings(for: "an ant and a man", tokens: second, totalDuration: 6)
    #expect(two.map(\.time).suffix(3) == [3, 4, 5])
}

@Test func missingTokensNeverMoveTheOtherWords() {
    let sentence = "At that time the man and an ant sat on a mat, so he came to see what the matter was."
    let parts = sentence.replacing(",", with: " ,").replacing(".", with: " .").split(separator: " ")
        .map(String.init)
    let tokens = parts.enumerated().map { token($1, Double($0), Double($0) + 1) }
    let all = wordTimings(for: sentence, tokens: tokens, totalDuration: Double(parts.count))
    let texts = words(all, of: sentence).map { $0.lowercased() }
    for first in tokens.indices {
        for second in first..<tokens.count {
            let kept = tokens.indices.filter { $0 != first && $0 != second }.map { tokens[$0] }
            let timings = wordTimings(for: sentence, tokens: kept, totalDuration: Double(parts.count))
            for (word, timing) in timings.enumerated()
            where texts.count(where: { $0 == texts[word] }) == 1
                && kept.contains(where: { $0.start == all[word].time })
            {
                #expect(timing.time == all[word].time, "\(texts[word]) without \(first), \(second)")
            }
        }
    }
}

@Test func aRepeatedWordGoesWhereItsTimeSuggests() {
    let early = [token("so", 0, 1), token("no", 1, 2), token("go", 3, 4)]
    let late = [token("so", 0, 1), token("no", 6, 7), token("go", 8, 9)]
    let sentence = "so no and no go"
    #expect(wordTimings(for: sentence, tokens: early, totalDuration: 4)[1].time == 1)
    #expect(wordTimings(for: sentence, tokens: late, totalDuration: 9)[3].time == 6)
}

@Test(arguments: [(4.5, [0.0, 1, 3.5]), (9.0, [0.0, 2, 7]), (18.0, [0.0, 4, 14])])
func theFallbackSharesWhateverTheAudioLasts(duration: Double, expected: [Double]) {
    let timings = wordTimings(for: "a bbbb cc", tokens: [], totalDuration: duration)
    #expect(isClose(timings.map(\.time), expected))
}

@Test func aTokenTheSentenceDoesNotHoldIsPassedOver() {
    let tokens = [token("aa", 1, 2), token("zebra", 2, 3), token("bb", 3, 4), token("cc", 4, 5)]
    let timings = wordTimings(for: "aa bb cc", tokens: tokens, totalDuration: 5)
    #expect(timings.map(\.time) == [1, 3, 4])
}

@Test func wordsAfterTheLastTokenShareTheRestOfTheAudio() {
    let tokens = [token("aa", 0, 1), token("bb", 1, 2)]
    let timings = wordTimings(for: "aa bb cc dd", tokens: tokens, totalDuration: 9)
    // Eight seconds are left for the eight units from "bb" to the end.
    #expect(isClose(timings.map(\.time), [0, 1, 4, 7]))
}

@Test func withoutTokensTimeIsSharedByLength() {
    let timings = wordTimings(for: "a bbbb cc", tokens: [], totalDuration: 9)
    #expect(isClose(timings.map(\.time), [0, 2, 7]))
}

@Test func tooFewMatchingTokensFallBackToSharingByLength() {
    let tokens = [token("cc", 8, 9), token("zzz", 1, 2)]
    let timings = wordTimings(for: "a bbbb cc", tokens: tokens, totalDuration: 9)
    #expect(isClose(timings.map(\.time), [0, 2, 7]))
}

@Test func timesNeverGoBackOrLeaveTheAudio() {
    let tokens = [token("aa", 2, 3), token("bb", 1, 2), token("cc", 7, 8)]
    let timings = wordTimings(for: "aa bb cc", tokens: tokens, totalDuration: 5)
    #expect(timings.map(\.time) == [2, 2, 5])
}

@Test(arguments: [(9.5, 0.675, 7.875), (4.675, 0.3, 3.8), (2.675, 0.1, 2.1875)])
func timesFollowTheAudioAtEverySpeed(duration: Double, she: Double, door: Double) {
    // Measured at half, normal and double speed; only the first and last words are written down.
    let sentence = "She walked slowly down the narrow street, looking for the house with the green door."
    let spoken = sentence.split(whereSeparator: { " ,.".contains($0) }).map(String.init)
    let step = (door - she) / Double(spoken.count - 1)
    let tokens = spoken.enumerated().map {
        token($1, she + step * Double($0), she + step * Double($0 + 1))
    }
    let timings = wordTimings(for: sentence, tokens: tokens, totalDuration: duration)
    #expect(timings.count == spoken.count)
    #expect(isClose([timings[0].time, timings[timings.count - 1].time], [she, door]))
}

@Test func rangesAreInUTF16Units() {
    let timings = wordTimings(for: "😀 ok", tokens: [], totalDuration: 1)
    #expect(timings.map(\.range) == [NSRange(location: 0, length: 2), NSRange(location: 3, length: 2)])
}

@Test func aSentenceWithoutWordsHasNoTimings() {
    #expect(wordTimings(for: "  ", tokens: [token("a", 0, 1)], totalDuration: 1).isEmpty)
}

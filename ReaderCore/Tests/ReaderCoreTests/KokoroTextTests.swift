import Foundation
import Testing

@testable import ReaderCore

private func spoken(_ source: String) -> String {
    KokoroText(source).spoken
}

/// The source text behind the first occurrence of part of the spoken text.
private func source(of part: String, in source: String) -> String {
    let text = KokoroText(source)
    let range = (text.spoken as NSString).range(of: part)
    return (source as NSString).substring(with: text.sourceRange(of: range))
}

private func halfTexts(_ text: String) -> [String] {
    guard let (first, second) = halves(of: text) else { return [] }
    return [first, second].map { (text as NSString).substring(with: $0) }
}

@Test(arguments: [
    ("Pi is 3.14.", "Pi is 3 point 1 4."),
    ("It cost $3.50 then.", "It cost 3 dollars 50 then."),
    ("£1.25 and €2.00", "1 pound 25 and 2 euros"),
    ("$3.05 or £0.09", "3 dollars 5 or 0 pounds 9"),
    ("a $5 million-dollar deal", "a 5 million-dollar deal"),
    ("a $3.5 million-dollar deal", "a 3 point 5 million-dollar deal"),
    ("a €5 million-Euro deal", "a 5 million-Euro deal"),
    ("$5 million-plus", "5 million dollars-plus"),
    ("a $2 billion-a-year firm", "a 2 billion dollars-a-year firm"),
    ("£5 million‐backed", "5 million pounds‐backed"),
    ("a $5 million-pound deal", "a 5 million dollars-pound deal"),
    ("a £5 hundred thousand-pound house", "a 5 hundred thousand-pound house"),
    ("$3.5 million", "3 point 5 million dollars"),
    ("$3.50 million", "3 point 5 0 million dollars"),
    ("£1 Billion, €20 thousand.", "1 Billion pounds, 20 thousand euros."),
    ("$1,200 trillion or $5 hundred thousand", "1,200 trillion dollars or 5 hundred thousand dollars"),
    ("$1,234.50 or $1.00", "1,234 dollars 50 or 1 dollar"),
    ("Up 3.5% or 40%.", "Up 3 point 5 percent or 40 percent."),
    ("rock & roll at AT&T", "rock and roll at AT and T"),
    ("21st, 22nd, 33rd and 45th", "twenty 1st, twenty 2nd, thirty 3rd and forty 5th"),
    ("the 101st and 2021st", "the 100 and 1st and 2000 and twenty 1st"),
    ("see [sic](1)", "see [sic] (1)"),
    ("Hi 👋 there 中文, Привет مرحبا.", "Hi  there ,  ."),
    ("a 👨‍👩‍👧 ❤️ 🇬🇧 b", "a    b"),
])
func textIsRewrittenForKokoro(source: String, expected: String) {
    #expect(spoken(source) == expected)
}

@Test(arguments: [
    "Version 1.2.3 at 3:45, on 12.30.2026.",
    "The 1st, 11th, 12th, 13th, 19th, 20th, 111th and 120th.",
    "He paid $5, £20 and 1,000 in 1999 — “naïve café”, © (12-14).",
    "100 % sure",
    // Full-width and Arabic-Indic digits.
    "$3.０５, ３.５, ５%, ２１st and $５ million",
    "$3.٠٥, ٣.٥, ٥%, ٢١st and $٥ million",
])
func textKokoroReadsWellIsLeftAlone(source: String) {
    #expect(spoken(source) == source)
}

@Test func unchangedTextMapsOneToOne() {
    let text = KokoroText("A plain sentence.")
    for location in 0..<17 {
        let range = NSRange(location: location, length: 17 - location)
        #expect(text.sourceRange(of: range) == range)
    }
}

@Test func anyPartOfAReplacementMapsToAllItReplaced() {
    let sentence = "It cost $3.50 then."
    #expect(source(of: "3", in: sentence) == "$3.50")
    #expect(source(of: "dollars", in: sentence) == "$3.50")
    #expect(source(of: "50", in: sentence) == "$3.50")
    #expect(source(of: "then.", in: sentence) == "then.")
    #expect(source(of: "cost 3 doll", in: sentence) == "cost $3.50")
}

@Test func anAmountAndItsMagnitudeAreOneReplacement() {
    let sentence = "Over $3.5 million now"
    for part in ["3", "point", "million", "dollars"] {
        #expect(source(of: part, in: sentence) == "$3.5 million")
    }
    #expect(source(of: "now", in: sentence) == "now")
}

@Test func wordsAroundReplacementsKeepTheirPlace() {
    #expect(source(of: "T", in: "AT&T now") == "T")
    #expect(source(of: "and", in: "AT&T now") == "&")
    #expect(source(of: "now", in: "21st & 3.5% now") == "now")
    #expect(source(of: "(1)", in: "[sic](1)") == "(1)")
}

@Test func removedTextBelongsToNoWordBesideIt() {
    #expect(source(of: "ab", in: "ab😀 cd") == "ab")
    #expect(source(of: "cd", in: "ab 😀cd") == "cd")
    #expect(source(of: "ab cd", in: "ab 😀cd") == "ab 😀cd")
}

@Test func rangesOutsideTheSpokenTextStayInsideTheSource() {
    let text = KokoroText("5% 😀")
    for range in [NSRange(location: 0, length: 99), NSRange(location: 99, length: 1)] {
        let mapped = text.sourceRange(of: range)
        #expect(mapped.location >= 0 && NSMaxRange(mapped) <= 5)
    }
    let nothing = NSRange(location: 0, length: 0)
    #expect(KokoroText("").sourceRange(of: NSRange(location: 0, length: 1)) == nothing)
}

@Test(arguments: [
    ("Hello.", true), ("1999", true), ("é", true), ("…—?!", false), ("中文。", false), ("😀", false),
    ("", false),
])
func onlyLatinLettersAndDigitsAreSpeech(source: String, expected: Bool) {
    #expect(KokoroText(source).hasSpeech == expected)
}

@Test func textIsHalvedAtPunctuationNearTheMiddle() {
    #expect(halfTexts("one two three, four five six") == ["one two three,", " four five six"])
    #expect(halfTexts("one two three—four five six") == ["one two three—", "four five six"])
    #expect(halfTexts("“one two,” three four") == ["“one two,”", " three four"])
    #expect(halfTexts("(one two;) three four") == ["(one two;)", " three four"])
    #expect(halfTexts("one two—” three four") == ["one two—”", " three four"])
    #expect(halfTexts("one two—\" three four") == ["one two—\"", " three four"])
    // A straight quote with a word after it opens, so it goes with that word.
    #expect(halfTexts("one two—\"three four\"") == ["one two—", "\"three four\""])
    // Not inside a number, and not far from the middle.
    #expect(halfTexts("aaaa bbbb 1,000 cccc dddd") == ["aaaa bbbb ", "1,000 cccc dddd"])
    #expect(halfTexts("a, bbbb cccc dddd eeee") == ["a, bbbb cccc ", "dddd eeee"])
}

@Test func textWithoutPunctuationIsHalvedAtASpaceOrBetweenCharacters() {
    #expect(halfTexts("alpha beta gamma") == ["alpha ", "beta gamma"])
    #expect(halfTexts("a bcdefghijklmnop") == ["a ", "bcdefghijklmnop"])
    #expect(halfTexts("abcdef") == ["abc", "def"])
    #expect(halfTexts("👨‍👩‍👧👨‍👩‍👧👨‍👩‍👧") == ["👨‍👩‍👧", "👨‍👩‍👧👨‍👩‍👧"])
}

@Test func textOfOneCharacterCannotBeHalved() {
    #expect(halves(of: "") == nil)
    #expect(halves(of: "a") == nil)
    #expect(halves(of: "👨‍👩‍👧") == nil)
}

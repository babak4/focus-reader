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
    ("a $5 million-dollar deal", "a 5 million dollar deal"),
    ("a $3.5 million-dollar deal", "a 3 point 5 million dollar deal"),
    ("a €5 million-Euro deal", "a 5 million Euro deal"),
    ("$5 million-plus", "5 million dollars plus"),
    ("a $2 billion-a-year firm", "a 2 billion dollars a year firm"),
    ("£5 million‐backed", "5 million pounds backed"),
    ("a $5 million-pound deal", "a 5 million dollars pound deal"),
    ("It was $3.5m.", "It was 3 point 5 million dollars."),
    ("$3.5-million", "3 point 5 million dollars"),
    (
        "$1.5bn, £2k, €3tn and $4M",
        "1 point 5 billion dollars, 2 thousand pounds, 3 trillion euros and 4 million dollars"
    ),
    ("£3mn", "3 million pounds"),
    ("$0.5 or $3.999", "0 point 5 dollars or 3 point 9 9 9 dollars"),
    ("$3.5x", "3 point 5 dollars x"),
    ("$5-million, €5‑million", "5 million dollars, 5 million euros"),
    ("a $5 million dollar deal", "a 5 million dollar deal"),
    ("$5 million dollars and $5m dollars", "5 million dollars and 5 million dollars"),
    ("€5 million-Europe-wide", "5 million euros Europe wide"),
    ("$5 hundred-thousand", "5 hundred thousand dollars"),
    ("$3.50 dollars and $5 dollars", "3 point 5 0 dollars and 5 dollars"),
    ("the gar\u{AD}den, a\u{200B}b\u{2060}c\u{FEFF}d", "the garden, abcd"),
    ("[a]😀(b) [c]\u{AD}(d)", "[a] (b) [c] (d)"),
    ("100 % sure", "100 percent sure"),
    ("wait...3.5 miles, ratio:3.5", "wait...3 point 5 miles, ratio:3 point 5"),
    ("At 7.30 pm, 11.45am or 9.15 a.m.", "At 7 30 pm, 11 45am or 9 15 a.m."),
    ("7.05 P.M. and 7.00 pm", "7 oh 5 P.M. and 7 pm"),
    ("a £5 hundred thousand-pound house", "a 5 hundred thousand pound house"),
    ("$5 mil\u{AD}lion", "5 million dollars"),
    ("$3.5\u{AD}m", "3 point 5 million dollars"),
    ("$3.5 mil\u{200B}lion and 2\u{2060}1st", "3 point 5 million dollars and twenty 1st"),
    ("$5.5million, $5million", "5 point 5 million dollars, 5 million dollars"),
    ("a $5million-dollar deal", "a 5 million dollar deal"),
    ("$5-10 million", "5 to 10 million dollars"),
    ("$5–$10 million and $5–10 million", "5 to 10 million dollars and 5 to 10 million dollars"),
    ("£3.5‑4.5 billion", "3 point 5 to 4 point 5 billion pounds"),
    ("a $5-10 million-dollar deal", "a 5 to 10 million dollar deal"),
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
    ("air-travel", "air travel"),
    ("state-of-the-art", "state of the art"),
    ("state‐of‐the‐art and state‑of‑the‑art", "state of the art and state of the art"),
    ("cafe\u{301}-bar", "cafe\u{301} bar"),
    ("air-\u{AD}travel", "air travel"),
    ("pre- and post-war", "pre- and post war"),
    // Function words in a run of capitals, which would be spelled out.
    ("USE OF THIS TERM WAS as problematic", "USE of this TERM was as problematic"),
    ("NASA AND THE FBI", "NASA and the FBI"),
    ("STATE-OF-THE-ART and STATE‑OF‑THE‑ART", "STATE of the ART and STATE of the ART"),
    ("END OF\nTHE  LINE", "END of\nthe  LINE"),
    ("The US AND its allies", "The US and its allies"),
    ("THIS IS A TEST. NOT I THE JURY", "this is A TEST. not I the JURY"),
    ("ÉTÉ AND E\u{301}TE\u{301} OR", "ÉTÉ and E\u{301}TE\u{301} or"),
])
func textIsRewrittenForKokoro(source: String, expected: String) {
    #expect(spoken(source) == expected)
}

@Test(arguments: [
    "Version 1.2.3 at 3:45, on 12.30.2026.",
    "The 1st, 11th, 12th, 13th, 19th, 20th, 111th and 120th.",
    "He paid $5, £20 and 1,000 in 1999 — “naïve café”, © (12-14).",
    "$5, $1,000 and $1.2.3",
    "$5-10, or $5–$10",
    // Full-width and Arabic-Indic digits.
    "$3.０５, ３.５, ５%, ２１st and $５ million",
    "$3.٠٥, ٣.٥, ٥%, ٢١st and $٥ million",
    // Hyphens beside digits or spaces, dashes, and a hyphen that ends or starts a word.
    "In 1990-1995, COVID-19 - a 10-year stop—the a–b pre- and -war",
    // A listed word alone among other words, and capitals that are also acronyms.
    "It WAS so, Of This, WHO IT US and ME AM",
    // Listed words inside other words, or beside a digit or an apostrophe.
    "OFFER THEME, BATHE ANDES, ÉAN THEÉ",
    "NASA 2OF, THE3 FBI, NASA THE'S, NASA THE’S, DON'T FBI, O'AN FBI",
    // Punctuation, a dash or a wide gap ends a run.
    "NASA, AND. FBI—THE - CIA    OF",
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

@Test func aMagnitudeKeepsItsOwnPlace() {
    let sentence = "Over $3.5 million was paid"
    for part in ["3", "point", "5"] {
        #expect(source(of: part, in: sentence) == "$3.5")
    }
    #expect(source(of: "million", in: sentence) == "million")
    // The unit is said after the magnitude, and is shown with it.
    #expect(source(of: "dollars", in: sentence) == "million")
    #expect(source(of: "million dollars was", in: sentence) == "million was")
    #expect(source(of: "was", in: sentence) == "was")
    #expect(source(of: "million", in: "$3.5-million") == "million")
    #expect(source(of: "million", in: "It was $3.5m.") == "m")
}

@Test func wordsSplitByInvisibleCharactersKeepAllOfThemselves() {
    let sentence = "$3.5\u{AD}m and $5 mil\u{AD}lion now"
    // The soft hyphen goes with the text on either side of it.
    #expect(source(of: "3 point 5", in: sentence) == "$3.5\u{AD}")
    #expect(source(of: "million dollars and", in: sentence) == "\u{AD}m and")
    #expect(source(of: "million dollars now", in: sentence) == "mil\u{AD}lion now")
    #expect(source(of: "word", in: "a \u{AD}word\u{AD} b") == "\u{AD}word\u{AD}")
}

@Test func theEndsOfARangeKeepTheirPlaces() {
    let sentence = "Raise $5-10 million now"
    #expect(source(of: "5", in: sentence) == "$5")
    #expect(source(of: "to", in: sentence) == "-")
    #expect(source(of: "10", in: sentence) == "10")
    #expect(source(of: "dollars", in: sentence) == "million")
}

@Test func wordsJoinedByAHyphenKeepTheirOwnPlaces() {
    let sentence = "He likes air-travel now"
    #expect(source(of: "air", in: sentence) == "air")
    #expect(source(of: "travel", in: sentence) == "travel")
    #expect(source(of: "now", in: sentence) == "now")
}

@Test func lowercasedWordsKeepTheirOwnPlaces() {
    let sentence = "USE OF THIS TERM WAS as problematic"
    #expect(source(of: "of", in: sentence) == "OF")
    #expect(source(of: "this", in: sentence) == "THIS")
    #expect(source(of: "TERM", in: sentence) == "TERM")
    #expect(source(of: "was", in: sentence) == "WAS")
}

@Test func offsetsSurviveInvisibleCharacters() {
    #expect(source(of: "garden", in: "the gar\u{AD}den path") == "gar\u{AD}den")
    #expect(source(of: "path", in: "the gar\u{AD}den path") == "path")
}

/// Pseudorandom numbers that are the same on every run.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

@Test func variedTextKeepsItsPlacesInOrder() {
    let pieces = [
        "$", "£", "1", "5", "21", ".", ",", ":", "-", "‑", "–", " ", " ", " ", "m", "bn", "million",
        "hundred",
        "dollars", "st", "%", "&", "[", "]", "(", ")", "pm", "😀", "中", "é", "word", "\u{AD}", "\u{200B}",
    ]
    var random = Seeded(state: 1)
    for _ in 0..<3000 {
        let count = Int.random(in: 0...14, using: &random)
        let sentence = (0..<count).map { _ in pieces.randomElement(using: &random)! }.joined()
        let text = KokoroText(sentence)
        #expect(!text.spoken.contains("]("), "\(sentence)")
        var last = (start: 0, end: 0)
        for word in wordRanges(text.spoken) {
            let range = text.sourceRange(of: word.range)
            #expect(range.location >= last.start && NSMaxRange(range) >= last.end, "\(sentence)")
            #expect(range.length >= 0 && NSMaxRange(range) <= sentence.utf16.count, "\(sentence)")
            last = (range.location, NSMaxRange(range))
        }
    }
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

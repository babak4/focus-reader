// Gets a sentence ready for Kokoro: rewrites what it would skip or misread, and remembers where each
// part came from, so that the highlight can follow the text on the page.
import Foundation

public struct KokoroText: Sendable, Equatable {
    public let spoken: String
    private let sourceLength: Int
    /// Where each unit of the source that was matched against came from: all but the invisible ones.
    private let kept: [Int]
    /// The rewritten parts, in order. All else is as it was.
    private let changes: [Change]

    private struct Change: Sendable, Equatable {
        /// The source taken out, the text put in its place, and the source that text stands for.
        let source, spoken, owner: NSRange
    }

    public init(_ source: String) {
        // Gone before anything is matched, as they may be inside a number or a word.
        let visible = source.utf16.enumerated().filter { !invisible.contains($0.element) }
        let matched = String(decoding: visible.map(\.element), as: UTF16.self)
        let text = matched as NSString
        let whole = NSRange(location: 0, length: text.length)
        var edits: [(edit: Edit, rule: Int)] = []
        for (number, rule) in rules.enumerated() {
            for match in rule.pattern.matches(in: matched, range: whole) {
                edits += rule.edits(match, text).map { ($0, number) }
            }
        }
        // Where two edits want the same text, the one starting first has it, then the longer, then
        // the one higher in the table. An insertion takes no text, so it goes ahead of them all.
        func order(_ entry: (edit: Edit, rule: Int)) -> (Int, Int, Int, Int) {
            let range = entry.edit.range
            return (range.location, range.length == 0 ? 0 : 1, -range.length, entry.rule)
        }
        var spoken = ""
        var spokenLength = 0
        var changes: [Change] = []
        var copied = 0
        for (edit, _) in edits.sorted(by: { order($0) < order($1) }) where edit.range.location >= copied {
            spoken += text.substring(with: NSRange(location: copied, length: edit.range.location - copied))
            spokenLength += edit.range.location - copied
            let range = NSRange(location: spokenLength, length: edit.replacement.utf16.count)
            changes.append(Change(source: edit.range, spoken: range, owner: edit.owner))
            spoken += edit.replacement
            spokenLength += range.length
            copied = NSMaxRange(edit.range)
        }
        spoken += text.substring(from: copied)
        self.spoken = spoken
        self.changes = changes
        kept = visible.map(\.offset)
        sourceLength = source.utf16.count
    }

    public var hasSpeech: Bool {
        spoken.range(of: "[0-9[\\p{Latin}&&\\p{L}]]", options: .regularExpression) != nil
    }

    /// The part of the source behind a part of the spoken text. Any of a replacement stands for the
    /// whole of what it replaced.
    public func sourceRange(of spokenRange: NSRange) -> NSRange {
        let length = spoken.utf16.count
        let from = min(max(spokenRange.location, 0), length)
        let to = from + min(max(spokenRange.length, 0), length - from)
        let start: Int
        if let change = changes.first(where: { NSLocationInRange(from, $0.spoken) }) {
            start = change.owner.location
        } else {
            start = unchanged(from, after: changes.last { NSMaxRange($0.spoken) <= from })
        }
        guard to > from else { return inSource(start, start) }
        let end: Int
        if let change = changes.first(where: { NSLocationInRange(to - 1, $0.spoken) }) {
            end = NSMaxRange(change.owner)
        } else {
            // Text removed just after the range is no part of it.
            end = unchanged(to, after: changes.last { NSMaxRange($0.spoken) < to })
        }
        return inSource(start, end)
    }

    /// A range of the matched text as one of the source. Invisible characters at either end belong to
    /// the word they touch.
    private func inSource(_ start: Int, _ end: Int) -> NSRange {
        let from = start > 0 ? kept[start - 1] + 1 : 0
        guard end > start else { return NSRange(location: from, length: 0) }
        let to = end < kept.count ? kept[end] : sourceLength
        return NSRange(location: from, length: to - from)
    }

    /// Where a place in text left as it was came from, given the last change before it.
    private func unchanged(_ place: Int, after change: Change?) -> Int {
        guard let change else { return place }
        return NSMaxRange(change.source) + place - NSMaxRange(change.spoken)
    }
}

/// A part of the source to write differently.
private struct Edit {
    let range: NSRange
    let replacement: String
    /// The source the new text stands for, which the highlight shows while it is spoken.
    let owner: NSRange

    init(_ range: NSRange, _ replacement: String, owner: NSRange? = nil) {
        self.range = range
        self.replacement = replacement
        self.owner = owner ?? range
    }
}

/// The edits to make at each match of a pattern.
private struct Rule: Sendable {
    let pattern: NSRegularExpression
    let edits: @Sendable (NSTextCheckingResult, NSString) -> [Edit]

    init(_ pattern: String, edits: @escaping @Sendable (NSTextCheckingResult, NSString) -> [Edit]) {
        self.pattern = try! NSRegularExpression(pattern: pattern)
        self.edits = edits
    }

    /// A rule that writes something else in place of the whole match, or leaves it for nil.
    init(_ pattern: String, _ replacement: @escaping @Sendable (NSTextCheckingResult, NSString) -> String?) {
        self.init(pattern) { match, text in
            replacement(match, text).map { [Edit(match.range, $0)] } ?? []
        }
    }
}

/// A whole number, with or without commas between the thousands.
private let number = #"(?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)"#

/// A number is not taken from the middle of a version, a date, a time or a longer number.
private let numberStart = #"(?<![0-9]|[0-9][.:,])"#

/// What may join a number to the word after it.
private let hyphens = "[-‐‑]"

private let magnitude = #"(?i:hundred|thousand|million|billion|trillion)\b"#

/// Magnitudes written against the number, as in "$3.5m".
private let shortMagnitudes = [
    "k": "thousand", "m": "million", "mn": "million", "bn": "billion", "tn": "trillion",
]

private let currencies = ["$": "dollar", "£": "pound", "€": "euro"]

/// Words that are lowercased in a run of capitals. US, IT, WHO, ME and AM are left out, as they are
/// also acronyms.
private let functionWords = """
    an the and or but so if as than that this these those of in on at by to for from with up down \
    through is are was were be been has have had will would shall should can could might not its he \
    him his she her they them their we our you your my whose which what when where why how there some \
    while though per
    """

/// A listed word in capitals, next to another word wholly in capitals, with perhaps "A" or "I" between.
private let capitalFunctionWord: String = {
    // What a word may not touch: it would be part of a longer one, or of a number or contraction.
    let edge = #"[\p{L}\p{M}\p{N}'’]"#
    let words = functionWords.uppercased().split(separator: " ").joined(separator: "|")
    let word = "(?<!\(edge))(?:\(words))(?!\(edge))"
    // ICU needs a lookbehind to be bounded, so every repeat here is.
    let other = #"(?:\p{Lu}\p{M}{0,3}){2,40}"#
    let space = "(?:\\s{1,3}|\(hyphens))"
    let gap = "\(space)(?:[AI]\(space))?"
    return "(?<=(?<!\(edge))\(other)\(gap))\(word)|\(word)(?=\(gap)\(other)(?!\(edge)))"
}()

/// The invisible breaks found in books, which garble the word around them: soft hyphen, zero width
/// space, word joiner and byte order mark.
private let invisible: Set<UInt16> = [0xAD, 0x200B, 0x2060, 0xFEFF]

/// Characters that Kokoro cannot read: letters of other scripts and emoji, each of which comes out as
/// a stray syllable.
private let unreadable =
    #"(?:[[\p{L}\p{M}]--[\p{Latin}\p{Common}\p{Inherited}]]"#
    + #"|[\p{Emoji_Presentation}[\p{Extended_Pictographic}--[©®‼⁉™]]]"#
    + #"|[\x{200D}\x{FE0F}\x{20E3}\x{E0020}-\x{E007F}])"#

/// The digits after a decimal point are said one at a time.
private func spacedDigits(_ digits: String) -> String {
    digits.map(String.init).joined(separator: " ")
}

/// A number as it is said: "3 point 5".
private func said(_ whole: String, _ decimals: String?) -> String {
    decimals.map { "\(whole) point \(spacedDigits($0))" } ?? whole
}

/// Whether the text goes on to name the unit, as in "a $5 million-dollar deal".
private func namesUnit(_ unit: String, _ text: NSString, at place: Int) -> Bool {
    let pattern = "^(?:\\s+|\(hyphens))\(unit)s?\\b"
    return text.substring(from: place).range(of: pattern, options: [.regularExpression, .caseInsensitive])
        != nil
}

/// The unit, said after the last word of a magnitude and shown with it. Nil if the text names it.
private func unit(_ unit: String, after words: NSRange, in text: NSString) -> Edit? {
    guard !namesUnit(unit, text, at: NSMaxRange(words)) else { return nil }
    let last = text.range(of: "[A-Za-z]+$", options: .regularExpression, range: words)
    return Edit(NSRange(location: NSMaxRange(words), length: 0), " \(unit)s", owner: last)
}

private func part(_ group: Int, of match: NSTextCheckingResult, in text: NSString) -> String? {
    let range = match.range(at: group)
    return range.location == NSNotFound ? nil : text.substring(with: range)
}

/// The first amount and the dash of "$5-10 million". A second sign, as in "$5–$10 million", leaves
/// the second amount and the unit to the rule for money.
private func moneyRange(_ match: NSTextCheckingResult, _ text: NSString) -> [Edit] {
    let currency = currencies[part(1, of: match, in: text)!]!
    let dash = match.range(at: 4)
    var edits = [
        Edit(
            NSRange(location: match.range.location, length: dash.location - match.range.location),
            said(part(2, of: match, in: text)!, part(3, of: match, in: text))),
        Edit(dash, " to "),
    ]
    if match.range(at: 5).length == 0, let last = unit(currency, after: match.range(at: 6), in: text) {
        edits.append(last)
    }
    return edits
}

/// Kokoro says the currency's name straight after the number, and is silent for most decimals, so
/// amounts are written out in the order they are said: "$3.5m" as "3 point 5 million dollars".
private func money(_ match: NSTextCheckingResult, _ text: NSString) -> [Edit] {
    let currency = currencies[part(1, of: match, in: text)!]!
    let (whole, decimals) = (part(2, of: match, in: text)!, part(3, of: match, in: text))
    let (short, words) = (part(4, of: match, in: text), part(6, of: match, in: text))
    let named = namesUnit(currency, text, at: NSMaxRange(match.range))
    let amountEnd = match.range(at: decimals == nil ? 2 : 3)
    let amountRange = NSRange(
        location: match.range.location, length: NSMaxRange(amountEnd) - match.range.location)

    // Cents are read as they stand: "3 dollars 50".
    if let decimals, decimals.count == 2, short == nil, words == nil, !named {
        let amount = "\(whole) \(currency)\(whole == "1" ? "" : "s")"
        // A leading zero would be read out.
        let cents = Int(decimals) ?? 0
        return [Edit(amountRange, cents == 0 ? amount : "\(amount) \(cents)")]
    }
    // A whole number of dollars is read well as it is.
    if decimals == nil, short == nil, words == nil, !named { return [] }

    let amount = said(whole, decimals)
    let plural = named ? "" : " \(currency)s"
    if let short {
        return [
            Edit(amountRange, amount),
            Edit(match.range(at: 4), " \(shortMagnitudes[short.lowercased()]!)\(plural)"),
        ]
    }
    if words != nil {
        var edits = [Edit(amountRange, amount)]
        let joint = match.range(at: 5)
        // A hyphen, or nothing at all, becomes a space.
        if joint.length == 0 || !text.substring(with: joint).allSatisfy(\.isWhitespace) {
            edits.append(Edit(joint, " "))
        }
        if let last = unit(currency, after: match.range(at: 6), in: text) { edits.append(last) }
        return edits
    }
    // Letters stuck to the amount must not run into the unit.
    let next = text.substring(from: NSMaxRange(match.range)).first
    let gap = !named && next?.isLetter == true ? " " : ""
    return [Edit(amountRange, amount + plural + gap)]
}

private let tensWords = [
    "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
]

/// What is rewritten, in order: the higher of two rules that match the same text has it.
private let rules: [Rule] = [
    // Times with a dot, "7.30 pm", which would be read as decimals.
    Rule(
        #"(?<![0-9]|[0-9][.:]|[$£€])([0-9]{1,2})\.([0-5][0-9])(?=\s?(?i:[ap]\.m\.|[ap]m\b))"#
    ) { match, text in
        let hour = text.substring(with: match.range(at: 1))
        let minutes = text.substring(with: match.range(at: 2))
        // As said aloud: "7 pm", "7 oh 5 pm".
        if minutes == "00" { return hour }
        return minutes.hasPrefix("0") ? "\(hour) oh \(minutes.dropFirst())" : "\(hour) \(minutes)"
    },
    // A range of amounts before "million" and the like. Above the rule for money, which would take the
    // first amount as one of its own.
    Rule(
        #"([$£€])("# + number + #")(?:\.([0-9]+))?([-‐‑–])(?=(\1?)"# + number + #"(?:\.[0-9]+)?"#
            + "((?:(?:\(hyphens)|\\s*)\(magnitude))+))",
        edits: moneyRange),
    // Money: the sign, the number, then perhaps "m" and the like, or words such as "million".
    Rule(
        #"([$£€])("# + number + #")(?:\.([0-9]+))?(?![0-9]|[.,][0-9])"#
            + #"(?:((?i:k|mn|m|bn|tn))(?![\p{L}\p{N}])"#
            + "|(\(hyphens)|\\s*)(\(magnitude)(?:(?:\\s+|\(hyphens))\(magnitude))*))?",
        edits: money),
    // Other decimals, which are otherwise silent. Those after a currency sign are left to the above.
    Rule(numberStart + #"(?<![$£€])("# + number + #")\.([0-9]+)(?![0-9]|\.[0-9])"#) { match, text in
        let whole = text.substring(with: match.range(at: 1))
        return "\(whole) point \(spacedDigits(text.substring(with: match.range(at: 2))))"
    },
    // "%" after a number, with or without a space, is silent.
    Rule(#"(?<=[0-9]|[0-9]\s)%"#) { match, text in
        let before = text.substring(with: NSRange(location: match.range.location - 1, length: 1))
        return before.first!.isWhitespace ? "percent" : " percent"
    },
    // "&" is silent.
    Rule("&") { match, text in
        func isJoined(_ location: Int) -> Bool {
            guard location >= 0, location < text.length else { return false }
            let next = text.substring(with: text.rangeOfComposedCharacterSequence(at: location))
            return next.first!.isLetter || next.first!.isNumber
        }
        return (isJoined(match.range.location - 1) ? " " : "") + "and"
            + (isJoined(NSMaxRange(match.range)) ? " " : "")
    },
    // Kokoro drops the tens of an ordinal, reading "21st" as "first".
    Rule(numberStart + "(" + number + #")(st|nd|rd|th)\b"#) { match, text in
        let digits = text.substring(with: match.range(at: 1)).filter { $0 != "," }
        guard let value = Int(digits) else { return nil }
        let (tens, ones) = (value % 100 / 10, value % 10)
        // The teens and the round numbers are read as they stand.
        guard value > 20, tens != 1, ones != 0 else { return nil }
        let above = value - value % 100
        let parts = [
            above > 0 ? "\(above) and" : nil,
            tens > 1 ? tensWords[tens - 2] : nil,
            "\(ones)\(text.substring(with: match.range(at: 2)))",
        ]
        return parts.compactMap { $0 }.joined(separator: " ")
    },
    // "[a](b)" would be taken as a note on how to say "a". The two may only meet once what is between
    // them has been removed.
    Rule(#"(?<=\])(?="# + unreadable + #"*\()"#) { match, text in
        let bracket = NSRange(location: match.range.location - 1, length: 1)
        return [Edit(match.range, " ", owner: bracket)]
    },
    // What cannot be read at all.
    Rule(unreadable + "+") { _, _ in "" },
    // Kokoro's phonemizer spells out an unstressed word in capitals, as in "O-F", when the run of
    // capitals is taken for an organisation's name.
    Rule(capitalFunctionWord) { match, text in text.substring(with: match.range).lowercased() },
    // Kokoro pauses at a hyphen inside a word as at a dash. Those beside digits are left, as they may be
    // ranges. Last, so that the rules for money have their own hyphens.
    Rule(#"(?<=[\p{L}\p{M}])"# + hyphens + #"(?=\p{L})"#) { _, _ in " " },
]

/// Cuts a text too long to speak in one go into two parts that together cover it, as near the middle
/// as a good place allows. Nil if it is a single character.
public func halves(of text: String) -> (NSRange, NSRange)? {
    let cuts = text.indices.dropFirst()
    let length = text.utf16.count
    let middleHalf = length / 4...length - length / 4
    func offset(_ index: String.Index) -> Int { index.utf16Offset(in: text) }
    func distance(_ index: String.Index) -> Int { abs(offset(index) * 2 - length) }
    func isNearMiddle(_ index: String.Index) -> Bool { middleHalf.contains(offset(index)) }
    func followsSpace(_ index: String.Index) -> Bool { text[text.index(before: index)].isWhitespace }
    /// Whether a quote or bracket at this place ends what is before it.
    func closes(_ index: String.Index) -> Bool {
        if "”’)]}".contains(text[index]) { return true }
        // A straight quote may also open, unless a space or nothing follows it.
        let after = text.index(after: index)
        return "\"'".contains(text[index]) && (after == text.endIndex || text[after].isWhitespace)
    }
    func followsPunctuation(_ index: String.Index) -> Bool {
        // Closing quotes and brackets stay with the punctuation before them.
        if closes(index) { return false }
        let before = text[..<index]
        guard let last = before.last(where: { !"\"'”’)]}".contains($0) }) else { return false }
        // A dash needs no space after it. A comma or colon without one is inside a number or a time.
        if last == "—", let previous = before.last, "—”’)]}".contains(previous) { return true }
        return ";:,—".contains(last) && text[index].isWhitespace
    }
    let places: [(String.Index) -> Bool] = [
        { isNearMiddle($0) && followsPunctuation($0) },
        { isNearMiddle($0) && followsSpace($0) },
        followsSpace,
        { _ in true },
    ]
    for isGood in places {
        if let cut = cuts.filter(isGood).min(by: { distance($0) < distance($1) }) {
            let at = offset(cut)
            return (NSRange(location: 0, length: at), NSRange(location: at, length: length - at))
        }
    }
    return nil
}

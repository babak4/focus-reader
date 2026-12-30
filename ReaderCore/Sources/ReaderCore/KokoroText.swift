// Gets a sentence ready for Kokoro: rewrites what it would skip or misread, and remembers where each
// part came from, so that the highlight can follow the text on the page.
import Foundation

public struct KokoroText: Sendable, Equatable {
    public let spoken: String
    private let sourceLength: Int
    /// The rewritten parts, in order. All else is as it was.
    private let changes: [Change]

    private struct Change: Sendable, Equatable {
        let source, spoken: NSRange
    }

    public init(_ source: String) {
        let text = source as NSString
        let whole = NSRange(location: 0, length: text.length)
        var edits: [(range: NSRange, replacement: String)] = []
        for rule in rules {
            for match in rule.pattern.matches(in: source, range: whole) {
                if let replacement = rule.replacement(match, text) {
                    edits.append((match.range, replacement))
                }
            }
        }
        var spoken = ""
        var changes: [Change] = []
        var copied = 0
        // Where two rules want the same text, the one starting first has it, or else the longer.
        let inOrder = edits.sorted {
            ($0.range.location, -$0.range.length) < ($1.range.location, -$1.range.length)
        }
        for edit in inOrder where edit.range.location >= copied {
            spoken += text.substring(with: NSRange(location: copied, length: edit.range.location - copied))
            let range = NSRange(location: spoken.utf16.count, length: edit.replacement.utf16.count)
            changes.append(Change(source: edit.range, spoken: range))
            spoken += edit.replacement
            copied = NSMaxRange(edit.range)
        }
        spoken += text.substring(from: copied)
        self.spoken = spoken
        self.changes = changes
        sourceLength = text.length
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
            start = change.source.location
        } else {
            start = unchanged(from, after: changes.last { NSMaxRange($0.spoken) <= from })
        }
        guard to > from else { return NSRange(location: min(start, sourceLength), length: 0) }
        let end: Int
        if let change = changes.first(where: { NSLocationInRange(to - 1, $0.spoken) }) {
            end = NSMaxRange(change.source)
        } else {
            // Text removed just after the range is no part of it.
            end = unchanged(to, after: changes.last { NSMaxRange($0.spoken) < to })
        }
        return NSRange(location: start, length: end - start)
    }

    /// Where a place in text left as it was came from, given the last change before it.
    private func unchanged(_ place: Int, after change: Change?) -> Int {
        guard let change else { return place }
        return NSMaxRange(change.source) + place - NSMaxRange(change.spoken)
    }
}

/// What to write in place of each match of a pattern, or nil to leave it.
private struct Rule: Sendable {
    let pattern: NSRegularExpression
    let replacement: @Sendable (NSTextCheckingResult, NSString) -> String?

    init(_ pattern: String, _ replacement: @escaping @Sendable (NSTextCheckingResult, NSString) -> String?) {
        self.pattern = try! NSRegularExpression(pattern: pattern)
        self.replacement = replacement
    }
}

/// A whole number, with or without commas between the thousands.
private let number = #"(?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)"#

/// A number is not taken from the middle of a version, a date, a time or a longer number.
private let numberStart = #"(?<![0-9.:]|[0-9],)"#

private let currencies = ["$": "dollar", "£": "pound", "€": "euro"]

/// The digits after a decimal point are said one at a time.
private func spacedDigits(_ digits: String) -> String {
    digits.map(String.init).joined(separator: " ")
}

private let tensWords = [
    "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
]

private let rules: [Rule] = [
    // Money in millions and the like, where the unit is said last.
    Rule(
        #"([$£€])("# + number + #")(?:\.([0-9]+))?((?:\s+(?i:hundred|thousand|million|billion|trillion)\b)+)"#
    ) { match, text in
        var amount = text.substring(with: match.range(at: 2))
        if match.range(at: 3).location != NSNotFound {
            amount += " point " + spacedDigits(text.substring(with: match.range(at: 3)))
        }
        let magnitude = text.substring(with: match.range(at: 4))
        let unit = currencies[text.substring(with: match.range(at: 1))]!
        // "a $5 million-dollar deal" already names the unit.
        let rest = text.substring(from: NSMaxRange(match.range))
        let namesUnit = rest.range(of: "^[-‐]\(unit)", options: [.regularExpression, .caseInsensitive])
        return namesUnit == nil ? "\(amount)\(magnitude) \(unit)s" : amount + magnitude
    },
    // Money with cents, which is otherwise silent.
    Rule(#"([$£€])("# + number + #")\.([0-9][0-9])(?![0-9]|\.[0-9])"#) { match, text in
        let whole = text.substring(with: match.range(at: 2))
        let cents = text.substring(with: match.range(at: 3))
        let unit = currencies[text.substring(with: match.range(at: 1))]!
        let amount = "\(whole) \(unit)\(whole == "1" ? "" : "s")"
        // A leading zero would be read out.
        return cents == "00" ? amount : "\(amount) \(Int(cents) ?? 0)"
    },
    // Decimals, which are otherwise silent.
    Rule(numberStart + "(" + number + #")\.([0-9]+)(?![0-9]|\.[0-9])"#) { match, text in
        let whole = text.substring(with: match.range(at: 1))
        return "\(whole) point \(spacedDigits(text.substring(with: match.range(at: 2))))"
    },
    Rule(#"(?<=[0-9])%"#) { _, _ in " percent" },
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
    // "[a](b)" would be taken as a note on how to say "a".
    Rule(#"(?<=\])\("#) { _, _ in " (" },
    // Emoji and letters of other scripts, each of which comes out as a stray syllable.
    Rule(
        #"(?:[[\p{L}\p{M}]--[\p{Latin}\p{Common}\p{Inherited}]]"#
            + #"|[\p{Emoji_Presentation}[\p{Extended_Pictographic}--[©®‼⁉™]]]"#
            + #"|[\x{200D}\x{FE0F}\x{20E3}\x{E0020}-\x{E007F}])+"#
    ) { _, _ in "" },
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

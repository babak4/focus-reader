// Which lines of a paragraph are shown around the one being read, and how they slide into place.
import Foundation

/// A jump further than this many lines slides in from only this far.
private let longestSlide: CGFloat = 3

/// The zero-based lines to show: the current one, with up to `above` and `below` others, as far
/// as the paragraph goes and there is room. `current` must be a line of the `count`.
public func visibleLines(
    count: Int, current: Int, above: Int, below: Int, capacityAbove: Int, capacityBelow: Int
) -> ClosedRange<Int> {
    let first = max(0, current - max(0, min(above, capacityAbove)))
    let last = min(count - 1, current + max(0, min(below, capacityBelow)))
    return first...last
}

/// How many whole lines fit between the current one and an edge, `space` being measured from the
/// middle of the current line.
public func lineCapacity(space: CGFloat, lineHeight: CGFloat) -> Int {
    Int(max(0, space - lineHeight / 2) / lineHeight)
}

/// How far the text is slid when the line being read moves by `distance`.
public func slideDistance(_ distance: CGFloat, lineHeight: CGFloat) -> CGFloat {
    let limit = longestSlide * lineHeight
    return max(-limit, min(limit, distance))
}

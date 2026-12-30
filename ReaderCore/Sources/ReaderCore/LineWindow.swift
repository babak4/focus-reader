// Which lines of a paragraph are shown around the one being read.

/// The zero-based lines to show: the current one, with up to `above` and `below` others, as far
/// as the paragraph goes and there is room. `current` must be a line of the `count`.
public func visibleLines(
    count: Int, current: Int, above: Int, below: Int, capacityAbove: Int, capacityBelow: Int
) -> ClosedRange<Int> {
    let first = max(0, current - max(0, min(above, capacityAbove)))
    let last = min(count - 1, current + max(0, min(below, capacityBelow)))
    return first...last
}

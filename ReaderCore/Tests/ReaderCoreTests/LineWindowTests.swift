import Testing
@testable import ReaderCore

private func lines(
    count: Int = 10, current: Int = 4, above: Int = 1, below: Int = 2,
    capacityAbove: Int = 20, capacityBelow: Int = 20
) -> ClosedRange<Int> {
    visibleLines(
        count: count, current: current, above: above, below: below,
        capacityAbove: capacityAbove, capacityBelow: capacityBelow)
}

@Test func showsTheLinesAskedForAroundTheCurrentOne() {
    #expect(lines() == 3...6)
}

@Test func stopsAtTheStartAndEndOfTheParagraph() {
    #expect(lines(current: 0) == 0...2)
    #expect(lines(current: 9) == 8...9)
    #expect(lines(count: 1, current: 0, above: 5, below: 5) == 0...0)
}

@Test func showsOnlyTheCurrentLineWhenThereIsNoRoom() {
    #expect(lines(capacityAbove: 0, capacityBelow: 0) == 4...4)
}

@Test func dropsTheLinesThereIsNoRoomFor() {
    #expect(lines(above: 5, below: 5, capacityAbove: 2, capacityBelow: 3) == 2...7)
}

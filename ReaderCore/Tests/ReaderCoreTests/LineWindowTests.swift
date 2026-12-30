import Foundation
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

@Test(arguments: [(0.0, 0), (19.0, 0), (59.0, 0), (60.0, 1), (99.0, 1), (100.0, 2), (260.0, 6)])
func countsTheWholeLinesBetweenTheCurrentOneAndAnEdge(space: CGFloat, lines: Int) {
    // The current line, 40 tall, takes 20 of the space on each side of its middle.
    #expect(lineCapacity(space: space, lineHeight: 40) == lines)
}

@Test(arguments: [(40.0, 40.0), (-80, -80), (120, 120), (121, 120), (-400, -120)])
func neverSlidesFromFurtherThanThreeLines(distance: CGFloat, slide: CGFloat) {
    #expect(slideDistance(distance, lineHeight: 40) == slide)
}

import XCTest
@testable import Voanisa

final class SongReorderTests: XCTestCase {
    private func songs(_ titles: [String]) -> [Track] {
        titles.map { title in
            Track(
                id: UUID(),
                title: title,
                artist: "",
                album: "",
                duration: 1,
                fileName: "\(title).mp3",
                coverFileName: nil,
                format: "MP3",
                contentHash: title,
                dateAdded: Date(timeIntervalSince1970: 0)
            )
        }
    }

    func testMovesFirstSongToTheEnd() {
        let list = songs(["A", "B", "C"])
        let result = SongReorder.moving(list[0].id, toSlot: 3, in: list)
        XCTAssertEqual(result.map(\.title), ["B", "C", "A"])
    }

    func testMovesLastSongToTheFront() {
        let list = songs(["A", "B", "C"])
        let result = SongReorder.moving(list[2].id, toSlot: 0, in: list)
        XCTAssertEqual(result.map(\.title), ["C", "A", "B"])
    }

    func testMoveToGapAboveItselfIsANoOp() {
        let list = songs(["A", "B", "C"])
        let result = SongReorder.moving(list[1].id, toSlot: 1, in: list)
        XCTAssertEqual(result.map(\.title), ["A", "B", "C"])
    }

    func testMoveToGapBelowItselfIsANoOp() {
        let list = songs(["A", "B", "C"])
        let result = SongReorder.moving(list[1].id, toSlot: 2, in: list)
        XCTAssertEqual(result.map(\.title), ["A", "B", "C"])
    }

    func testClampsOutOfRangeSlots() {
        let list = songs(["A", "B", "C"])
        let result = SongReorder.moving(list[1].id, toSlot: 99, in: list)
        XCTAssertEqual(result.map(\.title), ["A", "C", "B"])
    }

    func testUnknownIDLeavesTheListUnchanged() {
        let list = songs(["A", "B", "C"])
        let result = SongReorder.moving(UUID(), toSlot: 0, in: list)
        XCTAssertEqual(result.map(\.title), ["A", "B", "C"])
    }

    func testEmptyListStaysEmpty() {
        let result = SongReorder.moving(UUID(), toSlot: 0, in: [])
        XCTAssertTrue(result.isEmpty)
    }

    private func rows(_ indices: [Int], height: CGFloat = 50, top: CGFloat = 100)
        -> [(index: Int, frame: CGRect)] {
        indices.map { index in
            let y = top + CGFloat(index - (indices.first ?? index)) * height
            return (index, CGRect(x: 0, y: y, width: 300, height: height))
        }
    }

    func testDropSlotFollowsVisibleRowsAfterScrolling() {
        // Only songs 40...42 are on screen; dropping above the first one must
        // land at its index, not at a slot derived from the drag start.
        let visible = rows([40, 41, 42])
        // Frames: 40 → 100...150, 41 → 150...200, 42 → 200...250.

        XCTAssertEqual(SongReorder.slot(draggedCentreY: 60, rows: visible), 40)
        XCTAssertEqual(SongReorder.slot(draggedCentreY: 180, rows: visible), 42)
        XCTAssertEqual(SongReorder.slot(draggedCentreY: 400, rows: visible), 43)
    }

    func testDropLineSitsOnTheNearestDivider() {
        let visible = rows([10, 11, 12])
        // Frames: 10 → 100...150, 11 → 150...200, 12 → 200...250.

        let aboveFirst = SongReorder.dropTarget(draggedCentreY: 60, rows: visible)
        XCTAssertEqual(aboveFirst?.slot, 10)
        XCTAssertEqual(aboveFirst?.lineY, 100)

        // 170 is still above row 11's centre (175), so the line sits on the
        // divider above row 11 and the row would land in slot 11.
        let middle = SongReorder.dropTarget(draggedCentreY: 170, rows: visible)
        XCTAssertEqual(middle?.slot, 11)
        XCTAssertEqual(middle?.lineY, 150)

        let belowLast = SongReorder.dropTarget(draggedCentreY: 400, rows: visible)
        XCTAssertEqual(belowLast?.slot, 13)
        XCTAssertEqual(belowLast?.lineY, 250)
    }

    func testDropTargetIsNilWithoutVisibleRows() {
        XCTAssertNil(SongReorder.dropTarget(draggedCentreY: 10, rows: []))
        XCTAssertNil(SongReorder.slot(draggedCentreY: 10, rows: []))
    }
}

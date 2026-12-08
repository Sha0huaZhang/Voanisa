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

    func testDropSlotFollowsVisibleRowsAfterScrolling() {
        // The list has scrolled so only songs 40...42 are on screen; their
        // centres move with the scroll. Dropping above the first visible row
        // must land at its index, not at a slot derived from the drag start.
        let rows = [(index: 40, centreY: CGFloat(100)),
                    (index: 41, centreY: CGFloat(150)),
                    (index: 42, centreY: CGFloat(200))]

        XCTAssertEqual(SongReorder.slot(draggedCentreY: 60, visibleRows: rows), 40)
        XCTAssertEqual(SongReorder.slot(draggedCentreY: 120, visibleRows: rows), 41)
        XCTAssertEqual(SongReorder.slot(draggedCentreY: 180, visibleRows: rows), 42)
        XCTAssertEqual(SongReorder.slot(draggedCentreY: 400, visibleRows: rows), 43)
    }

    func testDropSlotIsNilWithoutVisibleRows() {
        XCTAssertNil(SongReorder.slot(draggedCentreY: 10, visibleRows: []))
    }
}

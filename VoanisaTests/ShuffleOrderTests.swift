import XCTest
@testable import Voanisa

final class ShuffleOrderTests: XCTestCase {
    private func tracks(_ count: Int) -> [Track] {
        (0..<count).map { index in
            Track(
                id: UUID(),
                title: "Song \(index)",
                artist: "",
                album: "",
                duration: 1,
                fileName: "song-\(index).mp3",
                coverFileName: nil,
                format: "MP3",
                contentHash: "hash-\(index)",
                dateAdded: Date(timeIntervalSince1970: 0)
            )
        }
    }

    func testSameSeedGivesTheSameOrder() {
        let ids = tracks(20).map(\.id)

        XCTAssertEqual(
            ShuffleOrder.shuffledIDs(ids, seed: 42),
            ShuffleOrder.shuffledIDs(ids, seed: 42)
        )
    }

    func testShuffleIsAPermutation() {
        let ids = tracks(50).map(\.id)
        let shuffled = ShuffleOrder.shuffledIDs(ids, seed: 7)

        XCTAssertEqual(shuffled.count, ids.count)
        XCTAssertEqual(Set(shuffled), Set(ids))
    }

    func testTableOrdersTracksAndKeepsNewcomersAtTheEnd() {
        let list = tracks(4)
        let table = ShuffleTable(seed: 1, ids: [list[2].id, list[0].id, list[3].id])
        let newcomer = tracks(1)[0]

        let ordered = table.apply(to: list + [newcomer])

        XCTAssertEqual(
            ordered.map(\.id),
            [list[2].id, list[0].id, list[3].id, list[1].id, newcomer.id]
        )
    }

    func testTableDropsTracksThatAreGone() {
        let list = tracks(2)
        let table = ShuffleTable(seed: 1, ids: [list[1].id, UUID(), list[0].id])

        XCTAssertEqual(table.apply(to: list).map(\.id), [list[1].id, list[0].id])
    }
}

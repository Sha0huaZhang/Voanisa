import XCTest
@testable import Voanisa

final class AlbumTests: XCTestCase {
    private func track(
        _ title: String,
        disc: Int? = nil,
        number: Int? = nil
    ) -> Track {
        Track(
            id: UUID(),
            title: title,
            artist: "",
            album: "",
            duration: 1,
            fileName: "\(title).mp3",
            coverFileName: nil,
            format: "MP3",
            contentHash: "hash-\(title)",
            dateAdded: Date(timeIntervalSince1970: 0),
            trackNumber: number,
            discNumber: disc
        )
    }

    func testOrderedTracksSortByDiscThenTrackThenInsertion() {
        let disc2 = track("D2T1", disc: 2, number: 1)
        let disc1Track2 = track("D1T2", disc: 1, number: 2)
        let disc1Track1 = track("D1T1", disc: 1, number: 1)
        let numberedLater = track("D1T1b", disc: 1, number: 1)
        let unnumbered = track("NoNumber")

        // Deliberately scrambled membership order.
        let album = Album(
            name: "Record",
            trackIDs: [
                unnumbered.id,
                disc2.id,
                numberedLater.id,
                disc1Track2.id,
                disc1Track1.id
            ]
        )

        let ordered = album.orderedTracks(
            from: [unnumbered, disc2, numberedLater, disc1Track2, disc1Track1]
        )

        // Disc and track first; ties keep insertion order; unset numbers last.
        XCTAssertEqual(
            ordered.map(\.title),
            ["D1T1b", "D1T1", "D1T2", "D2T1", "NoNumber"]
        )
    }

    func testOrderedTracksIgnoresMembersMissingFromLibrary() {
        let present = track("Present", number: 1)
        let missingID = UUID()
        let album = Album(name: "Record", trackIDs: [missingID, present.id])

        XCTAssertEqual(album.orderedTracks(from: [present]), [present])
    }
}

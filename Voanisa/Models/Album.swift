import Foundation

/// A user-created album: a name, an optional cover the user picked, and songs.
///
/// Unlike a playlist, an album reads like a record: its songs are shown in disc
/// and track order, so only membership is stored and only membership can change.
struct Album: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    /// File name inside the library's album cover folder.
    var coverFileName: String?
    var trackIDs: [UUID]

    init(
        id: UUID = UUID(),
        name: String,
        coverFileName: String? = nil,
        trackIDs: [UUID] = []
    ) {
        self.id = id
        self.name = name
        self.coverFileName = coverFileName
        self.trackIDs = trackIDs
    }

    /// The album's songs in record order.
    ///
    /// Disc first, then track number; songs without numbers go last, and songs
    /// that tie keep the order they were added. `sorted` is not stable, so the
    /// insertion index is carried along as the final tiebreaker.
    func orderedTracks(from tracks: [Track]) -> [Track] {
        var byID: [UUID: Track] = [:]
        for track in tracks where byID[track.id] == nil {
            byID[track.id] = track
        }

        return trackIDs.enumerated()
            .compactMap { index, id in byID[id].map { (index, $0) } }
            .sorted { left, right in
                let leftDisc = Self.number(left.1.discNumber)
                let rightDisc = Self.number(right.1.discNumber)
                if leftDisc != rightDisc { return leftDisc < rightDisc }

                let leftTrack = Self.number(left.1.trackNumber)
                let rightTrack = Self.number(right.1.trackNumber)
                if leftTrack != rightTrack { return leftTrack < rightTrack }

                return left.0 < right.0
            }
            .map(\.1)
    }

    /// `nil` and 0 both mean "not set", which sorts after every real number.
    private static func number(_ value: Int?) -> Int {
        guard let value, value > 0 else { return .max }
        return value
    }
}

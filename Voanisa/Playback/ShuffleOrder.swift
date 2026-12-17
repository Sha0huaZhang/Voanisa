import Foundation

/// A fixed random order for one list.
///
/// Shuffle is not “pick a random song each time”: the whole list is laid out in
/// a random order once, and everything follows that order — the songs on
/// screen, previous/next, and what plays when a song ends. Every song appears
/// exactly once, so “previous” really goes back to the song just played.
struct ShuffleTable: Equatable, Sendable {
    /// The seed that produced this table, so the same order can be rebuilt.
    let seed: UInt64
    /// Track IDs in the order they should play.
    let ids: [UUID]

    /// Reorders `tracks` into this table's order.
    ///
    /// Songs that were added after the table was made (or that are missing
    /// from it) keep their relative order at the end, so nothing disappears.
    func apply(to tracks: [Track]) -> [Track] {
        let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        var placed = Set<UUID>()
        var ordered: [Track] = []
        ordered.reserveCapacity(tracks.count)

        for id in ids {
            if let track = byID[id], placed.insert(id).inserted {
                ordered.append(track)
            }
        }
        for track in tracks where placed.insert(track.id).inserted {
            ordered.append(track)
        }
        return ordered
    }
}

enum ShuffleOrder {
    /// SplitMix64: same seed, same order, and it does not touch the global
    /// random source — the result is decided by the table alone.
    struct Generator: RandomNumberGenerator {
        private var state: UInt64

        init(seed: UInt64) { state = seed }

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// Fisher–Yates: every song appears once and only once.
    static func shuffledIDs(_ ids: [UUID], seed: UInt64) -> [UUID] {
        guard ids.count > 1 else { return ids }
        var generator = Generator(seed: seed)
        var result = ids
        for i in stride(from: result.count - 1, to: 0, by: -1) {
            let j = Int.random(in: 0...i, using: &generator)
            result.swapAt(i, j)
        }
        return result
    }

    /// Builds a new table for a list.
    static func makeTable(
        from tracks: [Track],
        seed: UInt64 = UInt64.random(in: UInt64.min...UInt64.max)
    ) -> ShuffleTable {
        ShuffleTable(seed: seed, ids: shuffledIDs(tracks.map(\.id), seed: seed))
    }
}

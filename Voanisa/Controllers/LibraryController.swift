import AppKit
import Foundation

/// Owns the local library: tracks, search text, persistence, file trash and
/// artwork cache. Playback and import orchestration stay in AppModel.
@MainActor
final class LibraryController: ObservableObject {
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var albums: [Album] = []
    @Published var searchText = ""

    var onError: ((String) -> Void)?

    /// Covers are decoded lazily and cached, but the cache must not grow with the
    /// library: NSCache only evicts under memory pressure, which on a machine with
    /// plenty of RAM can leave thousands of images resident. The count and byte
    /// limits keep it flat while still covering a whole screen of rows.
    private let artworkCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 300
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    init() {
        do {
            try LibraryLocation.ensureDirectories()
        } catch {
            Diagnostics.log("无法创建曲库目录：\(error.localizedDescription)")
        }
        tracks = LibraryStore.load()
        LibraryStore.migrateIfNeeded(tracks)
        playlists = LibraryStore.loadPlaylists()
        LibraryStore.migratePlaylistsIfNeeded(playlists, tracks: tracks)
        albums = LibraryStore.loadAlbums()
        LibraryStore.migrateAlbumsIfNeeded(albums, tracks: tracks)
        truncateOverlongNames()
    }

    /// Older builds accepted names of any length. A 40 000-character one stalls
    /// the sidebar layout before the user can rename it, so shorten it here —
    /// at load time, on the way in — and write the shortened name back.
    private func truncateOverlongNames() {
        truncateOverlongPlaylistNames()
        truncateOverlongAlbumNames()
    }

    private func truncateOverlongAlbumNames() {
        for index in albums.indices {
            let stored = albums[index].name
            let shortened = LibraryLimits.normalized(stored, limit: LibraryLimits.albumName)
            guard !shortened.isEmpty, shortened != stored else { continue }

            do {
                try RustStore.renameAlbum(
                    path: LibraryLocation.databaseURL,
                    id: albums[index].id.uuidString,
                    name: shortened
                ).get()
                albums[index].name = shortened
                Diagnostics.log("专辑名过长，已缩短（\(stored.count) → \(shortened.count) 个字符）")
            } catch {
                reportAlbumError(error, context: "library.album.shorten")
            }
        }
    }

    private func truncateOverlongPlaylistNames() {
        for index in playlists.indices {
            let stored = playlists[index].name
            let shortened = LibraryLimits.normalized(stored, limit: LibraryLimits.playlistName)
            guard !shortened.isEmpty, shortened != stored else { continue }

            do {
                try RustStore.renamePlaylist(
                    path: LibraryLocation.databaseURL,
                    id: playlists[index].id.uuidString,
                    name: shortened
                ).get()
                playlists[index].name = shortened
                Diagnostics.log("歌单名过长，已缩短（\(stored.count) → \(shortened.count) 个字符）")
            } catch {
                reportPlaylistError(error, context: "library.playlist.shorten")
            }
        }
    }

    var visibleTracks: [Track] {
        SongSearch.filter(tracks, query: searchText)
    }

    func track(id: UUID?) -> Track? {
        guard let id else { return nil }
        return tracks.first { $0.id == id }
    }

    func append(_ newTracks: [Track]) {
        tracks.append(contentsOf: newTracks)
        save()
    }

    func reorder(_ newTracks: [Track]) {
        tracks = newTracks
        save()
    }

    func save() {
        do {
            try LibraryStore.save(tracks, playlists: playlists, albums: albums)
        } catch {
            Diagnostics.error(error.localizedDescription, context: "library.save")
            onError?(error.localizedDescription)
        }
    }

    func exportLibrary(to url: URL) {
        do {
            try LibraryStore.exportJSON(
                tracks,
                playlists: playlists,
                albums: albums,
                to: url
            )
            Diagnostics.log("Exported \(tracks.count) tracks to \(url.path)")
        } catch {
            Diagnostics.error(error.localizedDescription, context: "library.export")
            onError?(error.localizedDescription)
        }
    }

    @discardableResult
    func updateMetadata(
        _ track: Track,
        edit: TrackMetadataEdit,
        cover: TrackCoverEdit
    ) -> Track? {
        guard edit.isValid,
              let index = tracks.firstIndex(where: { $0.id == track.id }) else {
            return nil
        }

        do {
            var updated = edit.applying(to: tracks[index])
            // A fresh rendered name bypasses any in-memory image cache in the rows.
            let coverName = "\(track.id.uuidString)-\(UUID().uuidString.prefix(8)).jpg"
            let originalName = "\(track.id.uuidString).jpg"

            switch cover {
            case .keep:
                break

            case .replace(let jpeg, let original):
                try jpeg.write(
                    to: LibraryLocation.coverURL(for: coverName),
                    options: .atomic
                )
                if let oldName = updated.coverFileName, oldName != coverName {
                    try? FileManager.default.trashItem(
                        at: LibraryLocation.coverURL(for: oldName),
                        resultingItemURL: nil
                    )
                }
                updated.coverFileName = coverName

                if let original {
                    do {
                        try original.write(
                            to: LibraryLocation.originalCoversURL
                                .appendingPathComponent(originalName),
                            options: .atomic
                        )
                        removeOriginalCovers(for: track.id, keeping: originalName)
                    } catch {
                        Diagnostics.error(
                            error.localizedDescription,
                            context: "library.metadata.originalCover"
                        )
                    }
                } else {
                    removeOriginalCovers(for: track.id)
                }

            case .remove:
                if let oldName = updated.coverFileName {
                    try? FileManager.default.trashItem(
                        at: LibraryLocation.coverURL(for: oldName),
                        resultingItemURL: nil
                    )
                }
                removeOriginalCovers(for: track.id)
                updated.coverFileName = nil
            }

            tracks[index] = updated
            artworkCache.removeObject(forKey: track.id.uuidString as NSString)
            save()

            // Mirror the edit into the file as well: the library stays the
            // source of truth, so a failed write is logged, never fatal.
            if !RustCore.writeTags(
                url: LibraryLocation.mediaURL(for: updated.fileName),
                tags: RustTagWrite(track: updated)
            ) {
                Diagnostics.error(
                    "标签写回失败：\(updated.fileName)",
                    context: "library.tags.write"
                )
            }

            Diagnostics.log("更新《\(updated.title)》的元数据")
            return updated
        } catch {
            Diagnostics.error(error.localizedDescription, context: "library.metadata")
            onError?(error.localizedDescription)
            return nil
        }
    }

    // MARK: - Playlists

    func playlist(id: UUID) -> Playlist? {
        playlists.first { $0.id == id }
    }

    func tracks(in playlist: Playlist) -> [Track] {
        playlist.trackIDs.compactMap { track(id: $0) }
    }

    @discardableResult
    func createPlaylist(name: String, trackIDs: [UUID] = []) -> Playlist? {
        let trimmed = LibraryLimits.normalized(name, limit: LibraryLimits.playlistName)
        guard !trimmed.isEmpty else { return nil }

        let playlist = Playlist(name: trimmed)
        do {
            _ = try RustStore.createPlaylist(
                path: LibraryLocation.databaseURL,
                id: playlist.id.uuidString,
                name: playlist.name
            ).get()
            playlists.append(playlist)
            save()

            let valid = Set(tracks.map(\.id))
            let chosen = trackIDs.filter(valid.contains)
            if !chosen.isEmpty {
                setPlaylistTracks(chosen, for: playlist.id)
            }

            Diagnostics.log("创建歌单《\(playlist.name)》")
            return playlists.first { $0.id == playlist.id } ?? playlist
        } catch {
            reportPlaylistError(error, context: "library.playlist.create")
            return nil
        }
    }

    func renamePlaylist(_ playlist: Playlist, to name: String) {
        let trimmed = LibraryLimits.normalized(name, limit: LibraryLimits.playlistName)
        guard !trimmed.isEmpty,
              let index = playlists.firstIndex(where: { $0.id == playlist.id }) else {
            return
        }

        do {
            try RustStore.renamePlaylist(
                path: LibraryLocation.databaseURL,
                id: playlist.id.uuidString,
                name: trimmed
            ).get()
            playlists[index].name = trimmed
            save()
        } catch {
            reportPlaylistError(error, context: "library.playlist.rename")
        }
    }

    func deletePlaylist(_ playlist: Playlist) {
        do {
            _ = try RustStore.deletePlaylist(
                path: LibraryLocation.databaseURL,
                id: playlist.id.uuidString
            ).get()
            playlists.removeAll { $0.id == playlist.id }
            save()
            Diagnostics.log("删除歌单《\(playlist.name)》")
        } catch {
            reportPlaylistError(error, context: "library.playlist.delete")
        }
    }

    func add(_ track: Track, to playlistID: UUID) {
        guard let playlist = playlist(id: playlistID),
              !playlist.trackIDs.contains(track.id) else {
            return
        }
        setPlaylistTracks(playlist.trackIDs + [track.id], for: playlistID)
    }

    func remove(_ track: Track, from playlistID: UUID) {
        guard let playlist = playlist(id: playlistID) else { return }
        setPlaylistTracks(
            playlist.trackIDs.filter { $0 != track.id },
            for: playlistID
        )
    }

    /// Reorders the songs inside a playlist. Only the ids the playlist already
    /// holds are written back, so a stale drag can never add a song.
    func reorder(_ newTracks: [Track], in playlistID: UUID) {
        guard let playlist = playlist(id: playlistID) else { return }
        let allowed = Set(playlist.trackIDs)
        let ordered = newTracks.map(\.id).filter(allowed.contains)
        guard ordered != playlist.trackIDs else { return }
        setPlaylistTracks(ordered, for: playlistID)
    }

    private func setPlaylistTracks(_ trackIDs: [UUID], for playlistID: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else {
            return
        }

        var seen = Set<UUID>()
        let unique = trackIDs.filter { seen.insert($0).inserted }

        do {
            try RustStore.setPlaylistTracks(
                path: LibraryLocation.databaseURL,
                id: playlistID.uuidString,
                trackIDs: unique.map(\.uuidString)
            ).get()
            playlists[index].trackIDs = unique
            save()
        } catch {
            reportPlaylistError(error, context: "library.playlist.tracks")
        }
    }

    // MARK: - Albums

    func album(id: UUID) -> Album? {
        albums.first { $0.id == id }
    }

    /// The album's songs in record order (disc, then track number).
    func tracks(in album: Album) -> [Track] {
        album.orderedTracks(from: tracks)
    }

    /// Creates an album and, when given, stores its square cover.
    @discardableResult
    func createAlbum(
        name: String,
        coverJPEG: Data? = nil,
        trackIDs: [UUID] = []
    ) -> Album? {
        let trimmed = LibraryLimits.normalized(name, limit: LibraryLimits.albumName)
        guard !trimmed.isEmpty else { return nil }

        var album = Album(name: trimmed)
        do {
            _ = try RustStore.createAlbum(
                path: LibraryLocation.databaseURL,
                id: album.id.uuidString,
                name: album.name
            ).get()

            if let coverJPEG, let fileName = writeAlbumCover(coverJPEG, for: album.id) {
                try RustStore.setAlbumCover(
                    path: LibraryLocation.databaseURL,
                    id: album.id.uuidString,
                    fileName: fileName
                ).get()
                album.coverFileName = fileName
            }

            albums.append(album)
            save()

            let valid = Set(tracks.map(\.id))
            let chosen = trackIDs.filter(valid.contains)
            if !chosen.isEmpty {
                setAlbumTracks(chosen, for: album.id)
            }

            Diagnostics.log("创建专辑《\(album.name)》")
            return albums.first { $0.id == album.id } ?? album
        } catch {
            reportAlbumError(error, context: "library.album.create")
            return nil
        }
    }

    func renameAlbum(_ album: Album, to name: String) {
        let trimmed = LibraryLimits.normalized(name, limit: LibraryLimits.albumName)
        guard !trimmed.isEmpty,
              let index = albums.firstIndex(where: { $0.id == album.id }) else {
            return
        }

        do {
            try RustStore.renameAlbum(
                path: LibraryLocation.databaseURL,
                id: album.id.uuidString,
                name: trimmed
            ).get()
            albums[index].name = trimmed
            save()
        } catch {
            reportAlbumError(error, context: "library.album.rename")
        }
    }

    func deleteAlbum(_ album: Album) {
        do {
            _ = try RustStore.deleteAlbum(
                path: LibraryLocation.databaseURL,
                id: album.id.uuidString
            ).get()
            removeAlbumCover(named: album.coverFileName)
            albums.removeAll { $0.id == album.id }
            save()
            Diagnostics.log("删除专辑《\(album.name)》")
        } catch {
            reportAlbumError(error, context: "library.album.delete")
        }
    }

    /// Replaces the album's cover, or clears it with `nil`.
    func setAlbumCover(_ album: Album, jpeg: Data?) {
        guard let index = albums.firstIndex(where: { $0.id == album.id }) else { return }
        let previous = albums[index].coverFileName

        do {
            let fileName: String?
            if let jpeg {
                guard let written = writeAlbumCover(jpeg, for: album.id) else {
                    onError?(String(localized: "error.cover"))
                    return
                }
                fileName = written
            } else {
                fileName = nil
            }

            try RustStore.setAlbumCover(
                path: LibraryLocation.databaseURL,
                id: album.id.uuidString,
                fileName: fileName
            ).get()
            albums[index].coverFileName = fileName
            if fileName != previous {
                removeAlbumCover(named: previous)
            }
            save()
        } catch {
            reportAlbumError(error, context: "library.album.cover")
        }
    }

    func add(_ track: Track, toAlbum albumID: UUID) {
        guard let album = album(id: albumID),
              !album.trackIDs.contains(track.id) else {
            return
        }
        setAlbumTracks(album.trackIDs + [track.id], for: albumID)
    }

    func remove(_ track: Track, fromAlbum albumID: UUID) {
        guard let album = album(id: albumID) else { return }
        setAlbumTracks(album.trackIDs.filter { $0 != track.id }, for: albumID)
    }

    func setAlbumTracks(_ trackIDs: [UUID], for albumID: UUID) {
        guard let index = albums.firstIndex(where: { $0.id == albumID }) else {
            return
        }

        var seen = Set<UUID>()
        let unique = trackIDs.filter { seen.insert($0).inserted }

        do {
            try RustStore.setAlbumTracks(
                path: LibraryLocation.databaseURL,
                id: albumID.uuidString,
                trackIDs: unique.map(\.uuidString)
            ).get()
            albums[index].trackIDs = unique
            save()
        } catch {
            reportAlbumError(error, context: "library.album.tracks")
        }
    }

    /// Writes a square JPEG named after the album plus a token, so a replaced
    /// cover is a new file and no image cache can show the old one.
    private func writeAlbumCover(_ jpeg: Data, for id: UUID) -> String? {
        let fileName = "\(id.uuidString)-\(UUID().uuidString.prefix(8)).jpg"
        do {
            try FileManager.default.createDirectory(
                at: LibraryLocation.albumCoversURL,
                withIntermediateDirectories: true
            )
            try jpeg.write(
                to: LibraryLocation.albumCoverURL(for: fileName),
                options: .atomic
            )
            return fileName
        } catch {
            Diagnostics.error(error.localizedDescription, context: "library.album.cover.write")
            return nil
        }
    }

    private func removeAlbumCover(named fileName: String?) {
        guard let fileName else { return }
        try? FileManager.default.removeItem(
            at: LibraryLocation.albumCoverURL(for: fileName)
        )
    }

    private func reportAlbumError(_ error: Error, context: String) {
        Diagnostics.error(error.localizedDescription, context: context)
        onError?(error.localizedDescription)
    }

    private func reportPlaylistError(_ error: Error, context: String) {
        Diagnostics.error(error.localizedDescription, context: context)
        onError?(error.localizedDescription)
    }

    private func removeOriginalCovers(for id: UUID, keeping keptName: String? = nil) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: LibraryLocation.originalCoversURL,
            includingPropertiesForKeys: nil
        ) else {
            return
        }

        for file in files {
            guard file.deletingPathExtension().lastPathComponent == id.uuidString else {
                continue
            }
            guard file.lastPathComponent != keptName else { continue }
            try? FileManager.default.trashItem(at: file, resultingItemURL: nil)
        }
    }

    func remove(_ track: Track) {
        tracks.removeAll { $0.id == track.id }
        for index in playlists.indices {
            playlists[index].trackIDs.removeAll { $0 == track.id }
        }
        save()

        do {
            try FileManager.default.trashItem(
                at: LibraryLocation.mediaURL(for: track.fileName),
                resultingItemURL: nil
            )
        } catch {
            Diagnostics.error(error.localizedDescription, context: "library.trash.audio")
        }
        if let cover = track.coverFileName {
            do {
                try FileManager.default.trashItem(
                    at: LibraryLocation.coverURL(for: cover),
                    resultingItemURL: nil
                )
            } catch {
                Diagnostics.error(error.localizedDescription, context: "library.trash.cover")
            }
        }
        artworkCache.removeObject(forKey: track.id.uuidString as NSString)
        Diagnostics.log("移除《\(track.title)》")
    }

    func showInFinder(_ track: Track) {
        NSWorkspace.shared.activateFileViewerSelecting([
            LibraryLocation.mediaURL(for: track.fileName)
        ])
    }

    func artwork(for track: Track) async -> NSImage? {
        let key = track.id.uuidString as NSString
        if let cached = artworkCache.object(forKey: key) { return cached }

        let coverName = track.coverFileName
        let image = await Task.detached(priority: .utility) {
            Artwork.image(for: coverName)
        }.value
        artworkCache.setObject(image, forKey: key, cost: Self.artworkCost(of: image))
        return image
    }

    /// Approximate decoded size in bytes; NSCache needs a cost for
    /// `totalCostLimit` to mean anything.
    private static func artworkCost(of image: NSImage) -> Int {
        let pixels = image.representations.reduce(0) { total, representation in
            total + representation.pixelsWide * representation.pixelsHigh
        }
        return max(pixels, 1) * 4
    }
}

enum SongSearch {
    static func isActive(_ query: String) -> Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func filter(_ tracks: [Track], query: String) -> [Track] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return tracks }
        return tracks.filter { track in
            track.title.localizedCaseInsensitiveContains(trimmed)
                || track.artist.localizedCaseInsensitiveContains(trimmed)
                || track.album.localizedCaseInsensitiveContains(trimmed)
                || track.albumArtist.localizedCaseInsensitiveContains(trimmed)
        }
    }
}

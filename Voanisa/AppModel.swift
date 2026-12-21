import AppKit
import Foundation

@MainActor
final class AppModel: ObservableObject {
    @Published var selection: SidebarItem? = .songs {
        didSet {
            if selection != oldValue { syncShuffleScope() }
        }
    }
    /// 播放模式：顺序播放 / 列表循环 / 单曲循环 / 随机播放，由控制条那一颗按钮循环切换
    @Published var playbackMode: PlaybackMode = .sequential

    /// 随机播放表；nil 表示不在随机播放
    @Published private(set) var shuffleTable: ShuffleTable?
    /// 建表时所在的列表：换了列表就按新列表重排，所以歌单里随机只在歌单内随机
    private var shuffleScope: PlaybackScope?

    @Published var errorMessage: String?
    @Published var isShowingError = false
    /// Shown once per version: WMA needs a local ffmpeg copy, and users find
    /// that out by importing a folder full of it and seeing every row rejected.
    @Published var isShowingWMASetup = false

    @Published var deleteTargets: [Track] = []
    @Published var metadataTarget: Track?
    /// The now-playing lyrics page.
    @Published var isShowingLyrics = false
    /// The track receiving pasted lyrics from the row menu.
    @Published var lyricPasteTarget: Track?
    /// The song whose title is being renamed from the row's context menu.
    @Published var renameTarget: Track?
    /// The song whose cover is being replaced from the row's context menu.
    @Published var coverTarget: Track?
    /// Shows the "choose songs to delete" picker when the toolbar button is
    /// pressed without a selected row (Elysia's behaviour).
    @Published var isPickingSongsToDelete = false
    /// Shows the "choose a playlist to delete" picker.
    @Published var isPickingPlaylistToDelete = false
    @Published var playlistDeleteSelection: Set<UUID> = []
    /// The row the user clicked most recently; Delete and the Edit menu act on it.
    @Published var selectedTrackID: UUID?

    /// The album open inside the albums page; `nil` shows the album list.
    @Published var openedAlbumID: UUID?
    /// Shows the "New Album" song picker.
    @Published var isCreatingAlbum = false
    /// The album being renamed; `nil` hides the rename dialog.
    @Published var albumRenameTarget: Album?
    /// Shows the confirmation before an album is deleted.
    @Published var albumDeleteTarget: Album?

    let player = PlaybackEngine()
    let imports = ImportController()
    let library = LibraryController()
    let lyrics = LyricsController()

    init() {
        Diagnostics.markSession()
        Diagnostics.log("Rust core \(RustCore.version)")

        player.onFinished = { [weak self] in
            self?.advanceAfterFinish()
        }
        imports.onError = { [weak self] message in
            self?.presentError(message, context: "import")
        }
        library.onError = { [weak self] message in
            self?.presentError(message, context: "library")
        }

        MediaKeys.install(
            onPrevious: { [weak self] in self?.playOffset(-1) },
            onNext: { [weak self] in self?.playOffset(1) },
            onTogglePlayPause: { [weak self] in self?.togglePlayPause() }
        )

        runDebugImportIfRequested()
        presentWMASetupIfNeeded()
    }

    /// WMA is only decodable through a local ffmpeg copy, because neither macOS
    /// nor the portable core has an ASF decoder. Ask once per version — first
    /// install and every update — instead of letting an entire album arrive as
    /// “unsupported”.
    private func presentWMASetupIfNeeded() {
        guard !FFmpegLocation.isInstalled else { return }

        let key = "wmaSetup.version"
        guard UserDefaults.standard.string(forKey: key) != AppVersion.current else { return }

        UserDefaults.standard.set(AppVersion.current, forKey: key)
        isShowingWMASetup = true
        Diagnostics.log("提示 WMA 支持需要 ffmpeg（版本 \(AppVersion.current)）")
    }

    /// `open -a Voanisa --args --import-test <path>` opens the import sheet for
    /// that file without going through the open panel. Used to check sheet
    /// presentation while developing; it prepares candidates only and never
    /// writes to the library.
    private func runDebugImportIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "--import-test"),
              arguments.count > flag + 1 else { return }
        let path = arguments[flag + 1]
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            Diagnostics.log("调试：触发导入 \(path)")
            self?.imports.importURLs([URL(fileURLWithPath: path)])
        }
    }

    var currentTrack: Track? {
        library.track(id: player.currentTrackID)
    }

    var selectedTrack: Track? {
        library.track(id: selectedTrackID)
    }

    /// The list currently on screen. This is the source of truth for next/previous,
    /// matching Elysia's "the visible list is the playback order" rule.
    var activeScope: PlaybackScope {
        switch selection ?? .songs {
        case .playlist(let id):
            return .playlist(id)
        default:
            return .library
        }
    }

    /// 当前列表本身的顺序（界面显示用的顺序，不受随机播放影响）
    var baseTracks: [Track] {
        switch activeScope {
        case .library:
            return library.tracks
        case .playlist(let id):
            guard let playlist = library.playlist(id: id) else { return [] }
            return library.tracks(in: playlist)
        }
    }

    /// 播放实际使用的顺序：随机播放时套随机表。只给上一首/下一首、曲末接歌用；
    /// 界面列表仍按 `baseTracks` 显示——随机表只留在程序内部。
    var activeTracks: [Track] {
        guard playbackMode == .shuffle, let shuffleTable else { return baseTracks }
        return shuffleTable.apply(to: baseTracks)
    }

    // MARK: - Playback

    func play(_ track: Track) {
        if player.currentTrackID == track.id {
            player.togglePlayPause()
            return
        }

        do {
            try player.play(track: track)
        } catch {
            presentError(
                String(localized: "error.play") + "\n" + error.localizedDescription,
                context: "playback"
            )
        }
    }

    func togglePlayPause() {
        if player.currentTrackID == nil {
            if let first = activeTracks.first { play(first) }
        } else {
            player.togglePlayPause()
        }
    }

    func playOffset(_ offset: Int) {
        let list = activeTracks
        guard !list.isEmpty else { return }

        guard let currentID = player.currentTrackID else {
            if let first = list.first { play(first) }
            return
        }

        // Elysia's rule: if the playing song is not in the list currently shown,
        // there is no safe anchor. Do not jump to an arbitrary song.
        guard list.contains(where: { $0.id == currentID }) else {
            Diagnostics.log("切歌跳过：当前曲目不在当前列表（\(list.count) 首）")
            return
        }

        guard let targetID = PlaybackNavigation.targetID(
            currentID: currentID,
            trackIDs: list.map(\.id),
            offset: offset,
            repeatAll: isListLooping
        ), let target = list.first(where: { $0.id == targetID }) else {
            return
        }
        play(target)
    }

    /// 列表是否首尾相接：列表循环与随机播放都算（随机播放播到表尾回到表头）
    private var isListLooping: Bool {
        playbackMode == .loop || playbackMode == .shuffle
    }

    /// 模式按钮：顺序播放 → 列表循环 → 单曲循环 → 随机播放 → 顺序播放
    func cyclePlaybackMode() {
        let all = PlaybackMode.allCases
        let index = all.firstIndex(of: playbackMode) ?? 0
        setPlaybackMode(all[(index + 1) % all.count])
    }

    /// 切换播放模式。进随机播放时把当前列表整张排成随机顺序（见 ShuffleTable），
    /// 离开时丢掉表、恢复列表原来的顺序；再次进入会重新排一次。
    func setPlaybackMode(_ mode: PlaybackMode) {
        let previous = playbackMode
        playbackMode = mode

        if mode == .shuffle {
            let table = ShuffleOrder.makeTable(from: baseTracks)
            shuffleTable = table
            shuffleScope = activeScope
            Diagnostics.log("随机播放：\(scopeName)共 \(table.ids.count) 首，种子 \(table.seed)")
        } else if let table = shuffleTable {
            shuffleTable = nil
            shuffleScope = nil
            Diagnostics.log("关闭随机播放：恢复列表顺序（原表共 \(table.ids.count) 首）")
        }
        Diagnostics.log("播放模式 -> \(playbackMode.rawValue)")
    }

    /// 换到别的列表（曲库 ↔ 某个歌单）后按新列表重排随机表。
    /// 只重建表，不动正在播放的曲目：随机播放只是重新决定顺序。
    private func syncShuffleScope() {
        guard playbackMode == .shuffle, shuffleScope != activeScope else { return }
        let table = ShuffleOrder.makeTable(from: baseTracks)
        shuffleTable = table
        shuffleScope = activeScope
        Diagnostics.log("随机播放：换到\(scopeName)，重新排表共 \(table.ids.count) 首，种子 \(table.seed)")
    }

    private var scopeName: String {
        switch activeScope {
        case .library:
            return "曲库"
        case .playlist(let id):
            return "歌单《\(library.playlist(id: id)?.name ?? "?")》"
        }
    }

    private func advanceAfterFinish() {
        switch playbackMode {
        case .single:
            player.seek(to: 0)
            player.togglePlayPause()
        case .loop, .shuffle, .sequential:
            // 随机播放按随机表走（表尾回到表头）；顺序播放到列表末尾就停下，
            // 因为 repeatAll 是 false，playOffset 不产生目标。
            playOffset(1)
        }
    }

    // MARK: - Library

    func requestDelete(_ track: Track) {
        requestDelete([track])
    }

    func requestDelete(_ tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        deleteTargets = tracks
    }

    /// Menu and keyboard entry point: acts on the row the user selected.
    func deleteSelectedTrack() {
        guard let track = selectedTrack else { return }
        requestDelete(track)
    }

    /// Toolbar entry point: an explicit selection wins, otherwise the picker
    /// opens so the user names the target himself.
    func requestDeleteFromToolbar() {
        if let track = selectedTrack {
            requestDelete(track)
        } else {
            isPickingSongsToDelete = true
        }
    }

    func confirmDelete() {
        let targets = deleteTargets
        deleteTargets = []
        for track in targets {
            if player.currentTrackID == track.id {
                player.stop()
            }
            if selectedTrackID == track.id {
                selectedTrackID = nil
            }
            library.remove(track)
        }
    }

    func requestMetadataEdit(_ track: Track) {
        metadataTarget = track
    }

    /// “更换封面” acts on the cover alone, so it skips the metadata sheet.
    func requestCoverChange(_ track: Track) {
        coverTarget = track
    }

    func requestRename(_ track: Track) {
        renameTarget = track
    }

    /// Renames only the title. The file name and hash never change, so two songs
    /// may share a name; the dialog warns, this does not refuse.
    func rename(_ track: Track, to name: String) {
        let trimmed = LibraryLimits.normalized(name, limit: LibraryLimits.trackTitle)
        guard !trimmed.isEmpty else { return }

        var edit = TrackMetadataEdit(track: track)
        edit.title = trimmed
        if let updated = library.updateMetadata(track, edit: edit, cover: .keep) {
            player.refresh(track: updated)
        }
        renameTarget = nil
    }

    /// Same title and artist, ignoring case: what the rename dialog warns about.
    func hasDuplicateTitle(_ title: String, artist: String, excluding id: UUID) -> Bool {
        let trimmed = LibraryLimits.normalized(title, limit: LibraryLimits.trackTitle)
        guard !trimmed.isEmpty else { return false }

        return library.tracks.contains { other in
            other.id != id
                && other.title.compare(trimmed, options: .caseInsensitive) == .orderedSame
                && other.displayArtist.compare(artist, options: .caseInsensitive) == .orderedSame
        }
    }

    func saveCover(_ track: Track, cover: TrackCoverEdit) {
        if let updated = library.updateMetadata(
            track,
            edit: TrackMetadataEdit(track: track),
            cover: cover
        ) {
            player.refresh(track: updated)
        }
        coverTarget = nil
    }

    func saveMetadata(
        _ track: Track,
        edit: TrackMetadataEdit,
        cover: TrackCoverEdit
    ) {
        if let updated = library.updateMetadata(track, edit: edit, cover: cover) {
            player.refresh(track: updated)
        }
        metadataTarget = nil
    }

    // MARK: - Playlists

    @discardableResult
    func createPlaylist(name: String) -> Playlist? {
        library.createPlaylist(name: name)
    }

    func renamePlaylist(_ playlist: Playlist, to name: String) {
        library.renamePlaylist(playlist, to: name)
    }

    func deletePlaylist(_ playlist: Playlist) {
        if selection == .playlist(playlist.id) {
            selection = .songs
        }
        library.deletePlaylist(playlist)
    }

    /// Opens the playlist picker, pre-selecting the playlist the user was in.
    func requestPlaylistDelete(_ playlist: Playlist?) {
        playlistDeleteSelection = playlist.map { [$0.id] } ?? []
        isPickingPlaylistToDelete = true
    }

    // MARK: - Albums

    var openedAlbum: Album? {
        guard let openedAlbumID else { return nil }
        return library.album(id: openedAlbumID)
    }

    func openAlbum(_ album: Album) {
        openedAlbumID = album.id
        Diagnostics.log("进入专辑《\(album.name)》")
    }

    func requestNewAlbum() {
        isCreatingAlbum = true
    }

    /// Creates an album from the picker: it is named, filled with the chosen
    /// songs, and opened straight away.
    func createAlbum(named name: String, trackIDs: [UUID]) {
        guard let album = library.createAlbum(name: name, trackIDs: trackIDs) else {
            return
        }
        openedAlbumID = album.id
    }

    func requestAlbumRename(_ album: Album) {
        albumRenameTarget = album
    }

    func renameAlbum(_ album: Album, to name: String) {
        library.renameAlbum(album, to: name)
    }

    func setAlbumCover(_ album: Album, jpeg: Data?) {
        library.setAlbumCover(album, jpeg: jpeg)
    }

    func setAlbumTracks(_ album: Album, trackIDs: [UUID]) {
        library.setAlbumTracks(trackIDs, for: album.id)
    }

    func remove(_ track: Track, from album: Album) {
        library.remove(track, fromAlbum: album.id)
    }

    func requestAlbumDelete(_ album: Album) {
        albumDeleteTarget = album
    }

    func deleteAlbum(_ album: Album) {
        if openedAlbumID == album.id {
            openedAlbumID = nil
        }
        library.deleteAlbum(album)
    }

    func add(_ track: Track, to playlist: Playlist) {
        library.add(track, to: playlist.id)
    }

    /// The row menu ticks playlists on and off instead of adding to one.
    func toggle(_ track: Track, in playlist: Playlist) {
        if playlist.trackIDs.contains(track.id) {
            remove(track, from: playlist)
        } else {
            add(track, to: playlist)
        }
    }

    func remove(_ track: Track, from playlist: Playlist) {
        library.remove(track, from: playlist.id)
    }

    // MARK: - Import

    func applyImport(_ outcome: ImportOutcome) {
        if !outcome.tracks.isEmpty {
            library.append(outcome.tracks)

            // Importing while a playlist is open means "bring these into this
            // playlist" — otherwise the user has to add them one by one right
            // after importing.
            if case .playlist(let id) = activeScope {
                for track in outcome.tracks {
                    library.add(track, to: id)
                }
            }
        }

        // Importing never starts playback: the user picks what to hear.
        if outcome.cancelled {
            Diagnostics.log("导入已取消：新增 \(outcome.tracks.count) 首")
        }
        if outcome.skippedDuplicates > 0 {
            Diagnostics.log("导入完成：新增 \(outcome.tracks.count) 首，跳过重复 \(outcome.skippedDuplicates) 首")
        }
    }

    // MARK: - Lyrics

    func presentLyrics() {
        isShowingLyrics = true
    }

    func lyricsTrack(for track: Track) -> LyricsTrack {
        LyricsTrack(
            id: track.id.uuidString,
            title: track.title,
            artist: track.artist,
            album: track.album,
            duration: track.duration,
            fileURL: LibraryLocation.mediaURL(for: track.fileName)
        )
    }

    func lyricsCacheKey(for track: Track) -> String {
        "\(track.id.uuidString)|\(track.title)|\(track.artist)|\(Int(track.duration.rounded()))"
    }

    func requestImportLyrics(for track: Track) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = LyricsImportStore.allowedContentTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.title = String(localized: "lyrics.import.title")
        panel.prompt = String(localized: "lyrics.import.confirm")
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let lyricsTrack = self.lyricsTrack(for: track)
                    let key = self.lyricsCacheKey(for: track)
                    try await self.lyrics.importLyrics(
                        from: url,
                        for: lyricsTrack,
                        key: key
                    )
                    Diagnostics.log("导入歌词《\(track.title)》")
                } catch {
                    self.presentError(error.localizedDescription, context: "lyrics")
                }
            }
        }
    }

    func importPastedLyrics(_ text: String, for track: Track) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lyricPasteTarget = nil
            presentError(LyricsImportError.empty.localizedDescription, context: "lyrics")
            return
        }
        let fileExtension = trimmed.hasPrefix("<") ? "ttml" : "lrc"
        do {
            try lyrics.importLyrics(
                text: text,
                fileExtension: fileExtension,
                for: lyricsTrack(for: track),
                key: lyricsCacheKey(for: track)
            )
            Diagnostics.log("粘贴歌词《\(track.title)》")
        } catch {
            presentError(error.localizedDescription, context: "lyrics")
        }
        lyricPasteTarget = nil
    }

    func removeImportedLyrics(for track: Track) {
        LyricsImportStore.remove(for: track.id.uuidString)
        lyrics.invalidate(key: lyricsCacheKey(for: track))
        Diagnostics.log("移除用户导入歌词《\(track.title)》")
    }

    // MARK: - Errors

    func presentError(_ message: String, context: String = "app") {
        Diagnostics.error(message, context: context)
        errorMessage = message
        isShowingError = true
    }
}

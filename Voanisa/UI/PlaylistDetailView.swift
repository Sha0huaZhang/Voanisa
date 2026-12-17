import SwiftUI

struct PlaylistDetailView: View {
    @ObservedObject var model: AppModel
    let playlist: Playlist

    @ObservedObject private var library: LibraryController
    @ObservedObject private var player: PlaybackEngine

    @State private var isRenaming = false
    @State private var renameName = ""
    @State private var isPickingSongs = false

    // Dragging state, mirroring the song list: the row itself follows the
    // pointer as a floating card, and the list scrolls when it nears an edge.
    @State private var draggingID: UUID?
    /// Pointer distance from the dragged row's top, fixed when the drag starts.
    @State private var dragGrabOffsetY: CGFloat?
    /// The pointer's last global position, in a class so a move does not
    /// re-evaluate the list.
    @State private var dragPointer = DragPointer()
    @State private var rowFrames = RowFrames()
    @State private var dropTargetPlaylist: UUID?
    @State private var scroller = ListAutoScroller()
    /// The row under the pointer, tracked once for the whole list so only one
    /// hover band can be lit.
    @State private var hoveredID: UUID?

    var playlistHitTest: (CGPoint) -> UUID? = { _ in nil }
    var onDropOnPlaylist: (Track, UUID) -> Void = { _, _ in }
    var onDropTargetChange: (UUID?) -> Void = { _ in }
    var onDragPreview: (SongDragPreview?) -> Void = { _ in }

    init(
        model: AppModel,
        playlist: Playlist,
        playlistHitTest: @escaping (CGPoint) -> UUID? = { _ in nil },
        onDropOnPlaylist: @escaping (Track, UUID) -> Void = { _, _ in },
        onDropTargetChange: @escaping (UUID?) -> Void = { _ in },
        onDragPreview: @escaping (SongDragPreview?) -> Void = { _ in }
    ) {
        self.model = model
        self.playlist = playlist
        self.playlistHitTest = playlistHitTest
        self.onDropOnPlaylist = onDropOnPlaylist
        self.onDropTargetChange = onDropTargetChange
        self.onDragPreview = onDragPreview
        _library = ObservedObject(wrappedValue: model.library)
        _player = ObservedObject(wrappedValue: model.player)
    }

    private var currentPlaylist: Playlist? {
        library.playlist(id: playlist.id)
    }

    /// 歌单本身的顺序：封面与数量用它，不受随机播放影响
    private var baseTracks: [Track] {
        currentPlaylist.map { library.tracks(in: $0) } ?? []
    }

    /// 实际显示的歌曲：随机播放时按随机表重排（播放顺序也是这张表）
    private var tracks: [Track] {
        if model.playbackMode == .shuffle, model.activeScope == .playlist(playlist.id) {
            return model.activeTracks
        }
        return baseTracks
    }

    /// 随机播放期间显示的是随机表，拖动会与表冲突，因此禁用
    private var isReorderingDisabled: Bool {
        model.playbackMode == .shuffle
    }

    var body: some View {
        Group {
            if let currentPlaylist {
                content(for: currentPlaylist)
            } else {
                Text("playlist.missing")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func content(for playlist: Playlist) -> some View {
        playlistBody(for: playlist)
    }

    private func playlistBody(for playlist: Playlist) -> some View {
        VStack(spacing: 0) {
            header(playlist)
            RowDivider()

            if tracks.isEmpty {
                emptyState
            } else {
                GeometryReader { container in
                    ZStack(alignment: .topLeading) {
                        // Same lazy scroll view as the song list: a List lays out
                        // every row at once, which made dragging freeze.
                        ScrollView {
                            LazyVStack(spacing: 0) {
                            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                                SongRowView(
                                    song: track,
                                    isPlaying: track.id == player.currentTrackID && player.isPlaying,
                                    isDragging: draggingID == track.id,
                                    isHovered: hoveredID == track.id,
                                    isReorderEnabled: !isReorderingDisabled,
                                    showsSeparator: true,
                                    onSelect: { model.selectedTrackID = track.id },
                                    onPlay: { model.play(track) },
                                    onEdit: { model.requestMetadataEdit(track) },
                                    onRename: { model.requestRename(track) },
                                    onChangeCover: { model.requestCoverChange(track) },
                                    onShowInFinder: { library.showInFinder(track) },
                                    onRemove: { model.requestDelete(track) },
                                    playlists: library.playlists,
                                    onTogglePlaylist: { model.toggle(track, in: $0) },
                                    onRemoveFromPlaylist: {
                                        model.remove(track, from: playlist)
                                    },
                                    onHoverChanged: { hovering in
                                        if hovering {
                                            hoveredID = track.id
                                        } else if hoveredID == track.id {
                                            hoveredID = nil
                                        }
                                    },
                                    onDragChanged: { pointer, start, artwork in
                                        if draggingID != track.id {
                                            draggingID = track.id
                                            dragGrabOffsetY = SongReorder.grabOffset(
                                                pointerStartY: start.y,
                                                rowMinY: rowFrames.values[track.id]?.minY ?? start.y
                                            )
                                            scroller.beginDrag {
                                                finishDragAtLastPointer(of: track)
                                            }
                                        }
                                        dragPointer.value = pointer
                                        onDragPreview(
                                            dragPreview(for: track, artwork: artwork, pointer: pointer)
                                        )

                                        let target = playlistHitTest(pointer)
                                        if target != dropTargetPlaylist {
                                            dropTargetPlaylist = target
                                            onDropTargetChange(target)
                                            Diagnostics.log("拖动：命中歌单 \(String(describing: target)) 指针 \(pointer)")
                                        }

                                        // Over the sidebar nothing should auto-scroll
                                        // the list the row came from.
                                        if target == nil {
                                            scroller.update(
                                                pointerY: pointer.y,
                                                visible: container.frame(in: .global)
                                            )
                                        }
                                    },
                                    onDragEnded: { pointer, start in
                                        scroller.endDrag()

                                        if let playlistID = playlistHitTest(pointer) {
                                            onDropOnPlaylist(track, playlistID)
                                            clearDragState()
                                            return
                                        }

                                        finishDrag(of: track, pointer: pointer)
                                    }
                                )
                                .id(track.id)
                                .background(ScrollViewFinder { scrollView in
                                    scroller.attach(scrollView)
                                })
                            }
                            }
                            .padding(.vertical, 2)
                        }
                        .onPreferenceChange(RowFrameKey.self) { rowFrames.values = $0 }
                        .onDeleteCommand { model.deleteSelectedTrack() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .alert("playlist.rename", isPresented: $isRenaming) {
            TextField("sidebar.playlistName", text: $renameName)
                .onChange(of: renameName) { _, newValue in
                    if newValue.count > LibraryLimits.playlistName {
                        renameName = String(newValue.prefix(LibraryLimits.playlistName))
                    }
                }
            Button("common.cancel", role: .cancel) {}
            Button("common.rename") {
                model.renamePlaylist(playlist, to: renameName)
            }
        }
        .sheet(isPresented: $isPickingSongs) {
            addSongsSheet(for: playlist)
        }
    }

    /// Picks songs from the library and appends the ones that are not in this
    /// playlist yet. Songs already here start ticked, so the sheet doubles as a
    /// "what is in here" view without removing anything.
    private func addSongsSheet(for playlist: Playlist) -> some View {
        SelectionSheet(
            title: "playlist.addSongs",
            rows: library.tracks.map { track in
                SelectionRow(
                    id: track.id,
                    title: track.title,
                    subtitle: track.displayArtist,
                    coverFileName: track.coverFileName,
                    systemImage: "music.note"
                )
            },
            initialSelection: Set(tracks.map(\.id)),
            confirmTitle: "playlist.addSongs",
            countFormat: String(localized: "picker.selectedSongs"),
            onConfirm: { _, ids in
                isPickingSongs = false
                let existing = Set(tracks.map(\.id))
                for id in ids where !existing.contains(id) {
                    if let track = library.track(id: id) {
                        library.add(track, to: playlist.id)
                    }
                }
            },
            onCancel: { isPickingSongs = false }
        )
    }

    private func header(_ playlist: Playlist) -> some View {
        HStack(spacing: 14) {
            PlaylistHeaderArtwork(coverFileName: baseTracks.first?.coverFileName)

            VStack(alignment: .leading, spacing: 3) {
                Text(playlist.name)
                    .font(.title2)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(
                    String(
                        format: String(localized: "playlist.songCount"),
                        tracks.count
                    )
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            Spacer()

            // macOS 26+ floats the transport buttons on a glass capsule, as
            // Elysia's player bar does; older systems keep them plain.
            GlassControlCluster {
                transportControls
            }
            .disabled(tracks.isEmpty)

            Button {
                isPickingSongs = true
            } label: {
                HStack(spacing: 6) {
                    Text("playlist.addSongs")
                    Text(verbatim: "⇧⌘A")
                        .foregroundColor(Color.blue.opacity(0.55))
                }
                .foregroundColor(.blue)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.blue, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .keyboardShortcut("a", modifiers: [.command, .shift])

            Button {
                model.requestPlaylistDelete(playlist)
            } label: {
                HStack(spacing: 6) {
                    Text("sidebar.deletePlaylist.short")
                    Text(verbatim: "⌘D")
                        .foregroundColor(Color.red.opacity(0.55))
                }
                .foregroundColor(.red)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.red, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .keyboardShortcut("d", modifiers: .command)

            Menu {
                Button("playlist.rename") {
                    renameName = playlist.name
                    isRenaming = true
                }
                Button("sidebar.deletePlaylist.short", role: .destructive) {
                    model.requestPlaylistDelete(playlist)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(20)
    }

    /// Same four buttons as the player bar: previous, play/pause, next, repeat.
    /// Next/previous already follow whatever list is on screen, so inside a
    /// playlist they step through that playlist.
    private var transportControls: some View {
        HStack(spacing: 20) {
            Button(action: { model.playOffset(-1) }) {
                Image(systemName: "backward.fill")
            }
            .buttonStyle(.plain)
            .help("player.previous")

            Button(action: model.togglePlayPause) {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.plain)
            .help("player.playPause")

            Button(action: { model.playOffset(1) }) {
                Image(systemName: "forward.fill")
            }
            .buttonStyle(.plain)
            .help("player.next")

            Button(action: model.cyclePlaybackMode) {
                Image(systemName: model.playbackMode.icon)
                    .foregroundColor(model.playbackMode == .sequential ? .primary : .red)
            }
            .buttonStyle(.plain)
            .help(model.playbackMode.helpKey)
        }
        .font(.title3)
    }

    /// Builds the floating-row description with the blue drop line.
    private func dragPreview(
        for track: Track,
        artwork: NSImage?,
        pointer: CGPoint
    ) -> SongDragPreview {
        let centreY = pointer.y - (dragGrabOffsetY ?? 0)
        let rows = visibleRows()
        let target = SongReorder.dropTarget(draggedCentreY: centreY, rows: rows)
        let lineFrame = rows.first?.frame ?? rowFrames.values[track.id]
        return SongDragPreview(
            songID: track.id,
            artwork: artwork,
            pointer: pointer,
            dropLineY: target?.lineY,
            dropLineX: lineFrame?.minX ?? 0,
            dropLineWidth: lineFrame?.width ?? 0
        )
    }

    private func visibleRows() -> [(index: Int, frame: CGRect)] {
        tracks.enumerated().compactMap { index, item in
            guard let frame = rowFrames.values[item.id] else { return nil }
            return (index, frame)
        }
    }

    /// Closes a drag the gesture never ended, using the last pointer position.
    private func finishDragAtLastPointer(of track: Track) {
        guard draggingID == track.id else { return }
        let pointer = dragPointer.value
        if let playlistID = playlistHitTest(pointer) {
            onDropOnPlaylist(track, playlistID)
            clearDragState()
            return
        }
        finishDrag(of: track, pointer: pointer)
    }

    private func clearDragState() {
        draggingID = nil
        dragGrabOffsetY = nil
        onDragPreview(nil)
        if dropTargetPlaylist != nil {
            dropTargetPlaylist = nil
            onDropTargetChange(nil)
        }
    }

    private func finishDrag(of track: Track, pointer: CGPoint) {
        defer { clearDragState() }

        let centreY = pointer.y - (dragGrabOffsetY ?? 0)
        guard let slot = SongReorder.slot(draggedCentreY: centreY, rows: visibleRows()) else {
            return
        }
        let reordered = SongReorder.moving(track.id, toSlot: slot, in: tracks)
        guard reordered != tracks else { return }
        withAnimation(.easeInOut(duration: 0.15)) {
            library.reorder(reordered, in: playlist.id)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "music.note.list")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("playlist.empty.title")
                .foregroundStyle(.secondary)
            Text("playlist.empty.hint")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

/// The playlist's own artwork: its first song's cover, as Elysia does.
///
/// Falling back to the list icon while the cover loads (or when the playlist is
/// empty) keeps the header from resizing as songs come and go.
private struct PlaylistHeaderArtwork: View {
    let coverFileName: String?

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note.list")
                    .font(.system(size: 30))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.gray.opacity(0.15))
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .task(id: coverFileName) {
            guard let coverFileName else {
                image = nil
                return
            }
            image = await Task.detached(priority: .utility) {
                Artwork.image(for: coverFileName)
            }.value
        }
    }
}

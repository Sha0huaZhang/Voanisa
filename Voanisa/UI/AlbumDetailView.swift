import AppKit
import SwiftUI

/// One album, read like a record: cover, name, transport, and its songs in disc
/// and track order.
struct AlbumDetailView: View {
    @ObservedObject var model: AppModel
    let album: Album

    @ObservedObject private var library: LibraryController
    @ObservedObject private var player: PlaybackEngine

    @State private var isPickingSongs = false
    @State private var hoveredID: UUID?
    @State private var isRenaming = false
    @State private var renameName = ""

    init(model: AppModel, album: Album) {
        self.model = model
        self.album = album
        _library = ObservedObject(wrappedValue: model.library)
        _player = ObservedObject(wrappedValue: model.player)
    }

    private var currentAlbum: Album? {
        library.album(id: album.id)
    }

    private var tracks: [Track] {
        currentAlbum.map { library.tracks(in: $0) } ?? []
    }

    var body: some View {
        Group {
            if let currentAlbum {
                content(for: currentAlbum)
            } else {
                Text("albums.missing")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func content(for album: Album) -> some View {
        VStack(spacing: 0) {
            header(album)
            RowDivider()

            if tracks.isEmpty {
                emptyState
            } else {
                songList
            }
        }
        .sheet(isPresented: $isPickingSongs) {
            pickSongsSheet(for: album)
        }
        .alert("albums.rename", isPresented: $isRenaming) {
            TextField("albums.name", text: $renameName)
                .onChange(of: renameName) { _, newValue in
                    if newValue.count > LibraryLimits.albumName {
                        renameName = String(newValue.prefix(LibraryLimits.albumName))
                    }
                }
            Button("common.cancel", role: .cancel) {}
            Button("common.rename") {
                library.renameAlbum(album, to: renameName)
            }
        }
    }

    private var songList: some View {
        List {
            ForEach(tracks) { track in
                SongRowView(
                    song: track,
                    isPlaying: track.id == player.currentTrackID && player.isPlaying,
                    isDragging: false,
                    isHovered: hoveredID == track.id,
                    isReorderEnabled: false,
                    showsSeparator: true,
                    onSelect: { model.selectedTrackID = track.id },
                    onPlay: { model.play(track) },
                    onEdit: { model.requestMetadataEdit(track) },
                    onRename: { model.requestRename(track) },
                    onChangeCover: { model.requestCoverChange(track) },
                    onImportLyrics: { model.requestImportLyrics(for: track) },
                    onPasteLyrics: { model.lyricPasteTarget = track },
                    onRemoveLyrics: { model.removeImportedLyrics(for: track) },
                    onShowInFinder: { library.showInFinder(track) },
                    onRemove: { model.requestDelete(track) },
                    playlists: library.playlists,
                    onTogglePlaylist: { model.toggle(track, in: $0) },
                    onRemoveFromPlaylist: { model.remove(track, from: album) },
                    onHoverChanged: { hovering in
                        if hovering {
                            hoveredID = track.id
                        } else if hoveredID == track.id {
                            hoveredID = nil
                        }
                    },
                    removeFromListTitle: "albums.removeSong",
                    onDragChanged: { _, _, _ in },
                    onDragEnded: { _, _ in }
                )
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .glassPageList()
        .onDeleteCommand { model.deleteSelectedTrack() }
    }

    private func header(_ album: Album) -> some View {
        HStack(spacing: 14) {
            Button {
                model.openedAlbumID = nil
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                    Text("albums.back")
                    Text(verbatim: "⌘[")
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
            .keyboardShortcut("[", modifiers: .command)

            Button {
                chooseCover(for: album)
            } label: {
                coverView(for: album)
            }
            .buttonStyle(.plain)
            .help("albums.changeCover")

            VStack(alignment: .leading, spacing: 3) {
                Text(album.name)
                    .font(.title2)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(String(format: String(localized: "albums.songCount"), tracks.count))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            GlassControlCluster {
                transportControls
            }
            .disabled(tracks.isEmpty)

            Button {
                isPickingSongs = true
            } label: {
                HStack(spacing: 6) {
                    Text("albums.addSongs")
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

            Menu {
                Button("albums.rename") {
                    renameName = album.name
                    isRenaming = true
                }
                Button("albums.changeCover") {
                    chooseCover(for: album)
                }
                if album.coverFileName != nil {
                    Button("albums.removeCover") {
                        model.setAlbumCover(album, jpeg: nil)
                    }
                }
                Divider()
                Button("albums.delete", role: .destructive) {
                    model.requestAlbumDelete(album)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(20)
    }

    /// The picked cover, else the first song's cover, else the placeholder.
    @ViewBuilder
    private func coverView(for album: Album) -> some View {
        if let fileName = album.coverFileName {
            AlbumArtworkView(fileName: fileName, side: 56, cornerRadius: 8)
        } else if let first = tracks.first?.coverFileName {
            AlbumCoverFromTrack(coverFileName: first)
        } else {
            AlbumArtworkView(fileName: nil, side: 56, cornerRadius: 8)
        }
    }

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

    private func chooseCover(for album: Album) {
        CoverPicker.present { image in
            guard let jpeg = CoverRenderer.centeredSquareCoverJPEG(from: image) else {
                model.presentError(String(localized: "error.cover"), context: "album.cover")
                return
            }
            model.setAlbumCover(album, jpeg: jpeg)
        } onError: { message in
            model.presentError(message, context: "album.cover")
        }
    }

    /// Picks the album's songs from the library. Songs already in it start
    /// ticked, so the sheet doubles as "what is in this album".
    private func pickSongsSheet(for album: Album) -> some View {
        SelectionSheet(
            title: "albums.pickSongs",
            rows: library.tracks.map { track in
                SelectionRow(
                    id: track.id,
                    title: track.title,
                    subtitle: track.displayArtist,
                    coverFileName: track.coverFileName,
                    systemImage: "music.note"
                )
            },
            initialSelection: Set(album.trackIDs),
            confirmTitle: "common.done",
            countFormat: String(localized: "picker.selectedSongs"),
            onConfirm: { _, ids in
                isPickingSongs = false
                model.setAlbumTracks(album, trackIDs: Array(ids))
            },
            onCancel: { isPickingSongs = false }
        )
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.stack")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("albums.emptySongs.title")
                .foregroundStyle(.secondary)
            Text("albums.emptySongs.hint")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

/// Shows a song's rendered cover at album size, for an album that has no cover
/// of its own yet.
private struct AlbumCoverFromTrack: View {
    let coverFileName: String

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(nsImage: DefaultArtwork.image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .task(id: coverFileName) {
            image = await Task.detached(priority: .utility) {
                Artwork.image(for: coverFileName)
            }.value
        }
    }
}

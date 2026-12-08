import AppKit
import SwiftUI

/// The album cover: the picture the user picked, else the first song's cover,
/// else the gray music-note placeholder.
struct AlbumArtworkView: View {
    let fileName: String?
    /// Where the chosen album cover lives; songs fall back to the rendered
    /// track covers.
    let side: CGFloat
    let cornerRadius: CGFloat

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "square.stack")
                    .font(.system(size: side * 0.4))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.gray.opacity(0.15))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .task(id: fileName) {
            guard let fileName else {
                image = nil
                return
            }
            image = await Task.detached(priority: .utility) { () -> NSImage? in
                let url = LibraryLocation.albumCoverURL(for: fileName)
                guard let data = try? Data(contentsOf: url) else { return nil }
                return NSImage(data: data)
            }.value
        }
    }
}

/// The albums page: every user-created album, with its cover and song count.
struct AlbumListView: View {
    @ObservedObject var library: LibraryController
    /// Opens an album (double-click, or Return).
    let onOpen: (Album) -> Void
    let onRename: (Album) -> Void
    let onDelete: (Album) -> Void
    let onCreate: () -> Void

    @State private var highlighted: UUID?

    private var albums: [Album] { library.albums }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            RowDivider()

            if albums.isEmpty {
                emptyState
            } else {
                list
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Text("albums.title")
                .font(.title3)
                .fontWeight(.semibold)

            Text("\(albums.count)")
                .font(.callout)
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                onCreate()
            } label: {
                HStack(spacing: 6) {
                    Text("albums.new")
                    Text(verbatim: "⇧⌘N")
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
            .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background {
            // Doubles as the shortcut host: the button above is only visible
            // here, so the shortcut is always live while this page is shown.
            EmptyView()
        }
    }

    private var list: some View {
        List(selection: $highlighted) {
            ForEach(albums) { album in
                AlbumRow(
                    album: album,
                    songCount: library.tracks(in: album).count,
                    onOpen: {
                        highlighted = album.id
                        onOpen(album)
                    },
                    onSelect: { highlighted = album.id }
                )
                .tag(album.id)
                .listRowInsets(EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10))
                .listRowSeparator(.hidden)
                .contextMenu {
                    Button("albums.rename") { onRename(album) }
                    Button("albums.changeCover") { changeCover(for: album) }
                    Divider()
                    Button("albums.delete", role: .destructive) { onDelete(album) }
                }
            }
        }
        .listStyle(.plain)
        .glassPageList()
    }

    private func changeCover(for album: Album) {
        CoverPicker.present { image in
            guard let jpeg = CoverRenderer.centeredSquareCoverJPEG(from: image) else {
                library.onError?(String(localized: "error.cover"))
                return
            }
            library.setAlbumCover(album, jpeg: jpeg)
        } onError: { message in
            library.onError?(message)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.stack")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("albums.empty.title")
                .foregroundStyle(.secondary)
            Text("albums.empty.hint")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("albums.new") { onCreate() }
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

private struct AlbumRow: View {
    let album: Album
    let songCount: Int
    let onOpen: () -> Void
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            AlbumArtworkView(fileName: album.coverFileName, side: 44, cornerRadius: 6)

            VStack(alignment: .leading, spacing: 2) {
                Text(album.name)
                    .font(.body)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(
                    String(format: String(localized: "albums.songCount"), songCount)
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .background {
            HoverGlassBackground(
                isActive: isHovered,
                shape: RoundedRectangle(cornerRadius: 6)
            )
        }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture(count: 2, perform: onOpen)
        .onTapGesture(perform: onSelect)
    }
}

import AppKit
import SwiftUI

struct SongListView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var player: PlaybackEngine
    @ObservedObject private var library: LibraryController

    @State private var draggingID: UUID?
    /// Pointer distance from the dragged row's top, fixed when the drag starts.
    /// The row itself may scroll out of view, so this cannot be re-read later.
    @State private var dragGrabOffsetY: CGFloat?
    /// Reference type on purpose: rows report their frames as they scroll,
    /// and those updates must not re-render the whole list.
    @State private var rowFrames = RowFrames()
    /// Drives the automatic scrolling while a row is dragged near an edge.
    @State private var scroller = ListAutoScroller()
    /// The pointer's last global position during a drag. A class, so updating it
    /// on every mouse move does not re-evaluate the list.
    @State private var dragPointer = DragPointer()
    /// Sidebar playlist currently under the pointer.
    @State private var dropTargetPlaylist: UUID?
    /// The row the pointer is over. Tracked once for the whole list: with a flag
    /// per row, sweeping the pointer quickly can leave two rows thinking they
    /// are hovered and light two bands at once.
    @State private var hoveredID: UUID?

    /// 列表显示的歌曲：始终按列表原来的顺序（随机播放不改界面），搜索再筛一遍。
    private var songs: [Track] {
        SongSearch.filter(model.baseTracks, query: library.searchText)
    }
    private var isSearching: Bool { SongSearch.isActive(library.searchText) }

    /// Returns the playlist whose sidebar row is under `point`, if any. Supplied
    /// by `ContentView`, which owns the sidebar row frames.
    var playlistHitTest: (CGPoint) -> UUID? = { _ in nil }
    /// Called when a row is dropped on a playlist row instead of inside the list.
    var onDropOnPlaylist: (Track, UUID) -> Void = { _, _ in }
    /// Reports which sidebar playlist the pointer is over, so the sidebar can
    /// highlight it while the row is dragged.
    var onDropTargetChange: (UUID?) -> Void = { _ in }
    /// Reports the floating drag preview so the window can draw it above every
    /// column instead of clipping it to the list.
    var onDragPreview: (SongDragPreview?) -> Void = { _ in }

    init(
        model: AppModel,
        playlistHitTest: @escaping (CGPoint) -> UUID? = { _ in nil },
        onDropOnPlaylist: @escaping (Track, UUID) -> Void = { _, _ in },
        onDropTargetChange: @escaping (UUID?) -> Void = { _ in },
        onDragPreview: @escaping (SongDragPreview?) -> Void = { _ in }
    ) {
        self.model = model
        self.playlistHitTest = playlistHitTest
        self.onDropOnPlaylist = onDropOnPlaylist
        self.onDropTargetChange = onDropTargetChange
        self.onDragPreview = onDragPreview
        _player = ObservedObject(wrappedValue: model.player)
        _library = ObservedObject(wrappedValue: model.library)
    }

    var body: some View {
        Group {
            if library.tracks.isEmpty {
                emptyState(
                    systemImage: "music.note.list",
                    title: "songs.empty.title",
                    hint: "songs.empty.hint"
                )
            } else if songs.isEmpty, isSearching {
                emptyState(
                    systemImage: "magnifyingglass",
                    title: "songs.noMatch.title",
                    hint: "songs.noMatch.hint"
                )
            } else {
                songList
            }
        }
    }

    private var songList: some View {
        VStack(spacing: 0) {
            deleteBar

            GeometryReader { container in
                // ScrollView + LazyVStack rather than List: on macOS a List lays
                // out every row at once, so re-rendering it while a row was
                // dragged froze the app on a library of a few thousand songs.
                // LazyVStack only creates the rows on screen, which is what
                // keeps the drag smooth.
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                            SongRowView(
                                song: song,
                                isPlaying: song.id == player.currentTrackID && player.isPlaying,
                                isDragging: draggingID == song.id,
                                isHovered: hoveredID == song.id,
                                isReorderEnabled: !isSearching,
                                showsSeparator: true,
                                onSelect: { model.selectedTrackID = song.id },
                                onPlay: { model.play(song) },
                                onEdit: { model.requestMetadataEdit(song) },
                                onRename: { model.requestRename(song) },
                                onChangeCover: { model.requestCoverChange(song) },
                                onImportLyrics: { model.requestImportLyrics(for: song) },
                                onPasteLyrics: { model.lyricPasteTarget = song },
                                onRemoveLyrics: { model.removeImportedLyrics(for: song) },
                                onShowInFinder: { library.showInFinder(song) },
                                onRemove: { model.requestDelete(song) },
                                playlists: library.playlists,
                                onTogglePlaylist: { model.toggle(song, in: $0) },
                                onRemoveFromPlaylist: nil,
                                onHoverChanged: { hovering in
                                    if hovering {
                                        hoveredID = song.id
                                    } else if hoveredID == song.id {
                                        hoveredID = nil
                                    }
                                },
                                onDragChanged: { pointer, start, artwork in
                                    if draggingID != song.id {
                                        draggingID = song.id
                                        dragGrabOffsetY = SongReorder.grabOffset(
                                            pointerStartY: start.y,
                                            rowMinY: rowFrames.values[song.id]?.minY ?? start.y
                                        )
                                        // If the row scrolls out of view the
                                        // gesture stops reporting; this closes
                                        // the drag on the real mouse-up.
                                        scroller.beginDrag {
                                            finishDragAtLastPointer(of: song)
                                        }
                                    }
                                    dragPointer.value = pointer
                                    // The floating row lives outside this view's
                                    // state: writing the pointer here would
                                    // re-evaluate the whole list on every mouse
                                    // move, which froze the app on large lists.
                                    onDragPreview(
                                        dragPreview(for: song, artwork: artwork, pointer: pointer)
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

                                    // Dropped on a sidebar playlist: add it there
                                    // instead of reordering the visible list.
                                    if let playlistID = playlistHitTest(pointer) {
                                        onDropOnPlaylist(song, playlistID)
                                        clearDragState()
                                        return
                                    }

                                    finishDrag(of: song, pointer: pointer)
                                }
                            )
                            .id(song.id)
                            // Rows live inside the scroll view, so this is where
                            // the scroller can find it.
                            .background(ScrollViewFinder { scrollView in
                                scroller.attach(scrollView)
                            })
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onPreferenceChange(RowFrameKey.self) { rowFrames.values = $0 }
                .onDeleteCommand { model.deleteSelectedTrack() }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// Visible counterpart to the row context menu and the Delete key. Elysia can
    /// live without one because it only reads the Apple Music library, while
    /// Voanisa owns the files and has to make removing them findable.
    ///
    /// It stays red on purpose: a disabled button is dimmed to grey, which looks
    /// like a broken feature. Without a selected row it opens the picker instead.
    private var deleteBar: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)

            Button(action: model.requestDeleteFromToolbar) {
                HStack(spacing: 6) {
                    Text("common.deleteSong")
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
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    /// Builds the floating-row description, including the blue drop line under
    /// the gap the row would land in.
    private func dragPreview(
        for song: Track,
        artwork: NSImage?,
        pointer: CGPoint
    ) -> SongDragPreview {
        let centreY = pointer.y - (dragGrabOffsetY ?? 0)
        let rows = visibleRows()
        let target = SongReorder.dropTarget(draggedCentreY: centreY, rows: rows)

        let lineFrame = rows.first?.frame ?? rowFrames.values[song.id]
        return SongDragPreview(
            songID: song.id,
            artwork: artwork,
            pointer: pointer,
            dropLineY: target?.lineY,
            dropLineX: lineFrame?.minX ?? 0,
            dropLineWidth: lineFrame?.width ?? 0
        )
    }

    /// The rows with a known on-screen frame, in list order.
    private func visibleRows() -> [(index: Int, frame: CGRect)] {
        songs.enumerated().compactMap { index, track in
            guard let frame = rowFrames.values[track.id] else { return nil }
            return (index, frame)
        }
    }

    /// Closes a drag when the gesture itself never reported an end, using the
    /// last pointer position it saw.
    private func finishDragAtLastPointer(of song: Track) {
        guard draggingID == song.id else { return }
        let pointer = dragPointer.value
        if let playlistID = playlistHitTest(pointer) {
            onDropOnPlaylist(song, playlistID)
            clearDragState()
            return
        }
        finishDrag(of: song, pointer: pointer)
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

    private func finishDrag(of song: Track, pointer: CGPoint) {
        defer { clearDragState() }

        let centreY = pointer.y - (dragGrabOffsetY ?? 0)
        guard let slot = SongReorder.slot(draggedCentreY: centreY, rows: visibleRows()) else {
            return
        }
        let reordered = SongReorder.moving(song.id, toSlot: slot, in: songs)
        guard reordered != songs else { return }
        withAnimation(.easeInOut(duration: 0.15)) {
            library.reorder(reordered)
        }
    }

    private func emptyState(systemImage: String, title: LocalizedStringKey, hint: LocalizedStringKey) -> some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(title).foregroundStyle(.secondary)
            Text(hint)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

/// Row positions, kept in a reference type on purpose: rows report their frames
/// continuously while the list scrolls, and storing them in `@State` re-rendered
/// the whole list on every step.
final class RowFrames {
    var values: [UUID: CGRect] = [:]
}

struct RowFrameKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Scrolls the song list while a row is dragged into the top or bottom edge.
///
/// `DragGesture` only reports mouse movement, so holding a row against the edge
/// would otherwise never reach songs further away — the user had to drop, scroll
/// and drag again. A timer nudges the list's clip view instead.
final class ListAutoScroller {
    /// Height of the hot zone at each end, in points.
    private let edgeZone: CGFloat = 56
    /// Points per second at the very edge, scaled by how deep the pointer is.
    private let maxSpeed: CGFloat = 900

    private weak var scrollView: NSScrollView?
    private var timer: Timer?
    private var speed: CGFloat = 0

    func attach(_ scrollView: NSScrollView?) {
        self.scrollView = scrollView
    }

    /// `pointerY` and `visible` are in the global coordinate space.
    func update(pointerY: CGFloat, visible: CGRect) {
        guard visible.height > edgeZone * 2 else {
            stop()
            return
        }

        let topDepth = (visible.minY + edgeZone - pointerY) / edgeZone
        let bottomDepth = (pointerY - (visible.maxY - edgeZone)) / edgeZone

        if topDepth > 0 {
            speed = -maxSpeed * min(1, topDepth)
        } else if bottomDepth > 0 {
            speed = maxSpeed * min(1, bottomDepth)
        } else {
            stop()
            return
        }

        startIfNeeded()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        speed = 0
    }

    private func startIfNeeded() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.step()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func step() {
        guard let scrollView, speed != 0 else {
            stop()
            return
        }

        let clip = scrollView.contentView
        let documentHeight = scrollView.documentView?.frame.height ?? 0
        let maxOrigin = max(0, documentHeight - clip.bounds.height)
        var origin = clip.bounds.origin
        origin.y = min(max(0, origin.y + speed / 60), maxOrigin)

        // Already at the end: stop ticking instead of spinning on nothing.
        guard origin.y != clip.bounds.origin.y else {
            stop()
            return
        }
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
    }

    // MARK: Drag lifetime
    //
    // The row that owns the `DragGesture` is removed by the lazy list once it
    // scrolls out of view, so neither `onChanged` nor `onEnded` fires any more —
    // the timer kept scrolling forever and the floating card never went away.
    // A local mouse-up monitor always sees the release, so the drag can be
    // closed even after the row is gone.

    private var mouseUpMonitor: Any?
    private var onForceStop: (() -> Void)?

    /// Called once when a drag starts. `onForceStop` closes the drag if the
    /// gesture never reports its own end.
    func beginDrag(onForceStop: @escaping () -> Void) {
        self.onForceStop = onForceStop
        installMouseUpMonitor()
    }

    /// Called on the normal end path, so the monitor does not fire a second time.
    func endDrag() {
        onForceStop = nil
        removeMouseUpMonitor()
        stop()
    }

    private func installMouseUpMonitor() {
        guard mouseUpMonitor == nil else { return }
        mouseUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            guard let self, self.onForceStop != nil else { return event }
            let handler = self.onForceStop
            self.onForceStop = nil
            self.removeMouseUpMonitor()
            self.stop()
            handler?()
            return event
        }
    }

    private func removeMouseUpMonitor() {
        if let monitor = mouseUpMonitor {
            NSEvent.removeMonitor(monitor)
            mouseUpMonitor = nil
        }
    }
}

/// Reports the `NSScrollView` a SwiftUI view ended up inside.
///
/// Resolved once per row, when the row's backing view is created. `updateNSView`
/// used to dispatch again on every update, so a list re-rendering mid-drag piled
/// thousands of main-queue blocks per second and froze the app.
struct ScrollViewFinder: NSViewRepresentable {
    let onResolve: (NSScrollView?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        resolve(view, attempts: 0)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    /// The row can be created before it is in the scroll view, so retry a few
    /// times; the retries stop as soon as the scroll view is found.
    private func resolve(_ view: NSView, attempts: Int) {
        DispatchQueue.main.async {
            if let scrollView = view.enclosingScrollView {
                onResolve(scrollView)
            } else if attempts < 5 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    resolve(view, attempts: attempts + 1)
                }
            }
        }
    }
}

struct SongDragCard: View {
    let song: Track
    let artwork: NSImage?

    var body: some View {
        HStack(spacing: 12) {
            artworkView(size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.body)
                    .fontWeight(.semibold)
                Text(song.displayArtist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        // Floats above the list: glass on macOS 26+, the same material before.
        .glassSurface(in: RoundedRectangle(cornerRadius: 6), fallback: .regularMaterial)
        .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
    }

    @ViewBuilder
    private func artworkView(size: CGFloat) -> some View {
        Group {
            if let artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(nsImage: DefaultArtwork.image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

private struct ReorderDragModifier: ViewModifier {
    let enabled: Bool
    let onChanged: (CGPoint, CGPoint) -> Void
    let onEnded: (CGPoint, CGPoint) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.simultaneousGesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .onChanged { onChanged($0.location, $0.startLocation) }
                    .onEnded { onEnded($0.location, $0.startLocation) }
            )
        } else {
            content
        }
    }
}

struct SongRowView: View {
    let song: Track
    let isPlaying: Bool
    let isDragging: Bool
    /// Whether the pointer is on this row, decided once by the list.
    let isHovered: Bool
    let isReorderEnabled: Bool
    /// Draws the soft hairline under the row; the playlist uses it, the song
    /// library keeps its borderless look.
    var showsSeparator: Bool = false
    var onSelect: () -> Void = {}
    let onPlay: () -> Void
    let onEdit: () -> Void
    let onRename: () -> Void
    let onChangeCover: () -> Void
    var onImportLyrics: () -> Void = {}
    var onPasteLyrics: () -> Void = {}
    var onRemoveLyrics: () -> Void = {}
    let onShowInFinder: () -> Void
    let onRemove: (() -> Void)?
    let playlists: [Playlist]
    let onTogglePlaylist: (Playlist) -> Void
    let onRemoveFromPlaylist: (() -> Void)?
    var onHoverChanged: (Bool) -> Void = { _ in }
    /// Menu title for taking the song out of the open list; a playlist and an
    /// album say it differently.
    var removeFromListTitle: LocalizedStringKey = "playlist.removeTrack"
    let onDragChanged: (CGPoint, CGPoint, NSImage?) -> Void
    let onDragEnded: (CGPoint, CGPoint) -> Void

    @State private var artworkImage: NSImage?
    @State private var hoverClearTask: DispatchWorkItem?

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let artworkImage {
                    Image(nsImage: artworkImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(nsImage: DefaultArtwork.image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(isPlaying ? Color.red : Color.clear, lineWidth: 2)
            )
            .task(id: song.coverFileName) {
                await loadArtwork()
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.body)
                    .fontWeight(isPlaying ? .bold : .regular)
                    .foregroundColor(isPlaying ? .red : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(song.displayArtist)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            if isHovered, !isDragging {
                Button(action: onPlay) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
            }
        }
        .padding(.vertical, 4)
        // The content frame drives the drag card, so it is recorded before the
        // horizontal padding that lets the highlight span the whole row.
        .background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: RowFrameKey.self,
                    value: [song.id: geo.frame(in: .global)]
                )
            }
        )
        .padding(.horizontal, 12)
        .contentShape(Rectangle())
        .background {
            HoverGlassBackground(
                isActive: isHovered && !isDragging,
                shape: RoundedRectangle(cornerRadius: 6)
            )
        }
        .overlay(alignment: .bottom) {
            if showsSeparator {
                RowDivider()
            }
        }
        .opacity(isDragging ? 0.25 : 1)
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .onHover { hovering in
            hoverClearTask?.cancel()
            if hovering {
                onHoverChanged(true)
            } else {
                // Keep the row state steady while the pointer crosses into the
                // context menu or its submenu; otherwise re-rendering the row
                // closes the menu before “Paste Lyrics” can be clicked.
                let task = DispatchWorkItem { onHoverChanged(false) }
                hoverClearTask = task
                DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: task)
            }
        }
        .onDisappear { hoverClearTask?.cancel() }
        .onTapGesture(count: 2) {
            onPlay()
        }
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button("common.play", action: onPlay)

            Menu("lyrics.menu.add") {
                Button("lyrics.menu.import", action: onImportLyrics)
                Button("lyrics.menu.paste", action: onPasteLyrics)
                if LyricsImportStore.hasImport(for: song.id.uuidString) {
                    Divider()
                    Button("lyrics.removeImport", role: .destructive, action: onRemoveLyrics)
                }
            }

            Button("common.rename", action: onRename)
            Button("common.editMetadata", action: onEdit)
            Button("common.changeCover", action: onChangeCover)

            if !playlists.isEmpty {
                Menu("common.addToPlaylist") {
                    // Toggles keep the menu open while the user ticks more than
                    // one playlist; each tick adds or removes this song.
                    ForEach(playlists) { playlist in
                        Toggle(
                            playlist.name,
                            isOn: Binding(
                                get: { playlist.trackIDs.contains(song.id) },
                                set: { _ in onTogglePlaylist(playlist) }
                            )
                        )
                    }
                }
            }

            Button("common.showInFinder", action: onShowInFinder)

            if let onRemoveFromPlaylist {
                Divider()
                Button(removeFromListTitle, role: .destructive, action: onRemoveFromPlaylist)
            }

            if let onRemove {
                Divider()
                Button("common.remove", role: .destructive, action: onRemove)
            }
        }
        .modifier(
            ReorderDragModifier(
                enabled: isReorderEnabled,
                onChanged: { onDragChanged($0, $1, artworkImage) },
                onEnded: onDragEnded
            )
        )
    }

    private func loadArtwork() async {
        let coverName = song.coverFileName
        artworkImage = await Task.detached(priority: .utility) {
            Artwork.image(for: coverName)
        }.value
    }
}

enum SongReorder {
    /// Moves `draggedID` into `slot`, where slots are the gaps between songs:
    /// slot 0 sits above the first song and slot `songs.count` below the last.
    static func moving(_ draggedID: UUID, toSlot slot: Int, in songs: [Track]) -> [Track] {
        guard let from = songs.firstIndex(where: { $0.id == draggedID }) else { return songs }

        var result = songs
        let dragged = result.remove(at: from)
        let clamped = max(0, min(slot, songs.count))
        let adjusted = clamped > from ? clamped - 1 : clamped
        result.insert(dragged, at: max(0, min(adjusted, result.count)))
        return result
    }

    static func slot(forDraggedCentreY y: CGFloat, rowCentres: [CGFloat]) -> Int {
        rowCentres.filter { $0 < y }.count
    }

    /// The gap to drop into, read from the rows actually on screen.
    ///
    /// Auto-scrolling during a drag moves every row, so a slot computed from a
    /// fixed translation drifts and the dragged row itself may have scrolled out
    /// of view. Comparing the card's centre with the visible row centres instead
    /// gives the gap under the pointer no matter how far the list scrolled.
    ///
    /// `rows` are the visible songs as `(index, frame)`, ascending by index.
    /// Returns the slot and the y of the divider to highlight there, so the
    /// caller can both drop correctly and show where the row will land.
    static func dropTarget(
        draggedCentreY: CGFloat,
        rows: [(index: Int, frame: CGRect)]
    ) -> (slot: Int, lineY: CGFloat)? {
        guard let first = rows.first, let last = rows.last else { return nil }
        if draggedCentreY <= first.frame.midY {
            return (first.index, first.frame.minY)
        }
        if draggedCentreY >= last.frame.midY {
            return (last.index + 1, last.frame.maxY)
        }
        if let next = rows.first(where: { $0.frame.midY > draggedCentreY }) {
            return (next.index, next.frame.minY)
        }
        return (last.index + 1, last.frame.maxY)
    }

    /// Slot only, for callers that do not draw the drop indicator.
    static func slot(
        draggedCentreY: CGFloat,
        rows: [(index: Int, frame: CGRect)]
    ) -> Int? {
        dropTarget(draggedCentreY: draggedCentreY, rows: rows)?.slot
    }

    static func grabOffset(pointerStartY: CGFloat, rowMinY: CGFloat) -> CGFloat {
        pointerStartY - rowMinY
    }

    static func dragCardTop(pointerY: CGFloat, grabOffsetY: CGFloat, containerMinY: CGFloat) -> CGFloat {
        pointerY - grabOffsetY - containerMinY
    }
}


/// The pointer's last global position during a drag, kept in a class so a mouse
/// move does not re-evaluate the list.
final class DragPointer {
    var value: CGPoint = .zero
}

/// What the floating row looks like while it is being dragged. Drawn by
/// `ContentView` so it can travel over the sidebar too.
struct SongDragPreview {
    let songID: UUID
    let artwork: NSImage?
    let pointer: CGPoint
    /// Where the dragged row will land: the divider to highlight, in global
    /// coordinates, or `nil` when there is nothing to show.
    var dropLineY: CGFloat?
    var dropLineX: CGFloat = 0
    var dropLineWidth: CGFloat = 0
}

/// Owns the floating drag row.
///
/// The pointer moves on every drag event. Keeping that in `@State` on the list
/// re-evaluated the whole list body on each move, and on a few thousand songs
/// that froze the app. This object is observed by the overlay alone, so only the
/// small floating card redraws while a row is dragged.
@MainActor
final class SongDragPreviewStore: ObservableObject {
    @Published var preview: SongDragPreview?
}

/// The floating row that follows the pointer while a song is dragged.
///
/// It observes only the preview store, so the pointer moving never re-renders
/// the list or the window behind it.
struct SongDragPreviewOverlay: View {
    @ObservedObject var store: SongDragPreviewStore
    @ObservedObject var library: LibraryController
    let playlistHitTest: (CGPoint) -> UUID?

    var body: some View {
        if let preview = store.preview,
           let track = library.track(id: preview.songID) {
            GeometryReader { proxy in
                let root = proxy.frame(in: .global)
                let overPlaylist = playlistHitTest(preview.pointer) != nil

                if let lineY = preview.dropLineY, !overPlaylist {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: preview.dropLineWidth, height: 3)
                        .position(
                            x: preview.dropLineX - root.minX + preview.dropLineWidth / 2,
                            y: lineY - root.minY
                        )
                }

                SongDragCard(song: track, artwork: preview.artwork)
                    .frame(width: 300, height: 48, alignment: .leading)
                    .scaleEffect(overPlaylist ? 0.62 : 1)
                    .opacity(overPlaylist ? 0.85 : 1)
                    .position(
                        x: preview.pointer.x - root.minX,
                        y: preview.pointer.y - root.minY
                    )
                    .animation(.easeOut(duration: 0.12), value: overPlaylist)
            }
            .allowsHitTesting(false)
        }
    }
}

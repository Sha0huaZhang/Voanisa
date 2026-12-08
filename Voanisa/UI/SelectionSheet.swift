import AppKit
import SwiftUI

/// One selectable line in a `SelectionSheet`.
struct SelectionRow: Identifiable {
    let id: UUID
    let title: String
    let subtitle: String
    let coverFileName: String?
    let systemImage: String
}

/// Shared picker sheet, modelled on Elysia's "new playlist" window: a title, an
/// optional name field, a search box, rows with a radio dot, and a footer that
/// shows how many lines are selected next to cancel/confirm.
///
/// The confirm button is deliberately never `.disabled`: SwiftUI dims a
/// disabled button's colour, which reads as "the feature is broken". Pressing it
/// without a selection instead turns on the hint above it.
struct SelectionSheet: View {
    let title: LocalizedStringKey
    let rows: [SelectionRow]
    /// Shows a name field when set, e.g. when creating a playlist or an album.
    var namePlaceholder: LocalizedStringKey?
    /// Label in front of the name field.
    var nameLabel: LocalizedStringKey = "sidebar.playlistName"
    /// Duplicate-name hint shown under the field.
    var duplicateMessage: LocalizedStringKey = "sidebar.duplicatePlaylist"
    /// Empty-name hint shown under the field.
    var requiredMessage: LocalizedStringKey = "sidebar.nameRequired"
    /// Maximum number of characters the name may hold.
    var nameLimit: Int = LibraryLimits.playlistName
    var nameExists: (String) -> Bool = { _ in false }
    var initialSelection: Set<UUID> = []
    var allowsMultiple = true
    /// Create flows may start empty; delete flows must name their target.
    var requiresSelection = true
    let confirmTitle: LocalizedStringKey
    var confirmTint: Color = .blue
    /// Localized format with one `%d`, e.g. "已选 %d 首".
    var countFormat: String?
    var emptyHint: LocalizedStringKey?
    let onConfirm: (String, [UUID]) -> Void
    let onCancel: () -> Void

    @State private var name = ""
    @State private var query = ""
    @State private var selected: Set<UUID> = []
    @State private var didAttempt = false
    /// The row a range starts from: the last row clicked without Shift. A
    /// Shift-click selects from here through the clicked row, Apple Music style.
    @State private var anchorID: UUID?
    /// Where each row sits on screen, used to map a drag to row indices.
    @State private var rowFrames: [UUID: CGRect] = [:]
    /// The selection as it was when the drag started: every update recomputes the
    /// range from this, so dragging back shrinks it again.
    @State private var selectionBeforeDrag: Set<UUID>?
    /// The row the drag started on, fixed for the whole gesture.
    @State private var dragAnchorIndex: Int?

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isDuplicate: Bool {
        !trimmedName.isEmpty && nameExists(trimmedName)
    }

    private var needsName: Bool {
        didAttempt && namePlaceholder != nil && trimmedName.isEmpty
    }

    private var visibleRows: [SelectionRow] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return rows }
        return rows.filter { row in
            row.title.localizedCaseInsensitiveContains(trimmed)
                || row.subtitle.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .frame(width: 520, height: 560)
        .onAppear { selected = initialSelection }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)

            if let namePlaceholder {
                HStack(spacing: 8) {
                    Text(nameLabel)
                        .foregroundColor(.secondary)
                    TextField(namePlaceholder, text: $name)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: name) { _, newValue in
                            if newValue.count > nameLimit {
                                name = String(newValue.prefix(nameLimit))
                            }
                        }
                }

                if isDuplicate {
                    Text(duplicateMessage)
                        .font(.caption)
                        .foregroundColor(.red)
                } else if needsName {
                    Text(requiredMessage)
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }

            searchField
        }
        .padding(16)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            TextField("search.placeholder", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .onExitCommand { query = "" }

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("search.clear")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
    }

    // MARK: Rows

    @ViewBuilder
    private var content: some View {
        if rows.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "music.note.list")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("songs.empty.title").foregroundStyle(.secondary)
                Text("songs.empty.hint")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if visibleRows.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("songs.noMatch.title").foregroundStyle(.secondary)
                Text("songs.noMatch.hint")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(visibleRows) { row in
                SelectionPickRow(
                    row: row,
                    isSelected: selected.contains(row.id),
                    onToggle: { extend in handleTap(row.id, extend: extend) },
                    onDragAcross: { startY, currentY in
                        extendSelection(startY: startY, currentY: currentY)
                    },
                    onDragEnded: endRangeSelection
                )
            }
            .listStyle(.plain)
            .onPreferenceChange(SelectionRowFramesKey.self) { rowFrames = $0 }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            if let countFormat {
                Text(String(format: countFormat, selected.count))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if selected.isEmpty, let emptyHint, didAttempt, requiresSelection {
                Text(emptyHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(action: onCancel) {
                HStack(spacing: 4) {
                    Text("common.cancel")
                        .foregroundColor(.primary)
                    Text(verbatim: "Esc")
                        .foregroundColor(.secondary)
                    Text(verbatim: "或")
                        .foregroundColor(.secondary)
                    Text(verbatim: "⌘.")
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.primary.opacity(0.45), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)

            Button(action: confirm) {
                Text(confirmTitle)
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(selected.isEmpty ? confirmTint.opacity(0.35) : confirmTint)
                    )
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(16)
        // Esc and ⌘. are equivalent on macOS, but one button can only carry one
        // shortcut, so a zero-impact button holds the second one.
        .background(
            Button(action: onCancel) { EmptyView() }
                .keyboardShortcut(".", modifiers: .command)
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        )
    }

    // MARK: Actions

    private func toggle(_ id: UUID) {
        if allowsMultiple {
            if selected.contains(id) {
                selected.remove(id)
            } else {
                selected.insert(id)
            }
        } else {
            selected = [id]
        }
    }

    /// Handles a row click. A plain click toggles the row and starts a new
    /// range anchor; a Shift-click selects every visible row between the anchor
    /// and the clicked row, the way Apple Music selects a range.
    private func handleTap(_ id: UUID, extend: Bool) {
        if extend,
           allowsMultiple,
           let anchorID,
           let range = visibleRange(from: anchorID, to: id) {
            selected = Set(range)
            return
        }
        toggle(id)
        anchorID = id
    }

    /// The rows lying between two visible rows, inclusive. Filters the same
    /// `visibleRows` the list shows, so a search narrows the range with it.
    private func visibleRange(from start: UUID, to end: UUID) -> [UUID]? {
        RowRangeSelect.between(start, end, in: visibleRows.map(\.id))
    }

    /// Selects every row between the drag's starting row and the pointer.
    ///
    /// Each update recomputes the range from the selection captured when the drag
    /// began, instead of adding to the current one, so dragging back narrows the
    /// range rather than piling rows up.
    private func extendSelection(startY: CGFloat, currentY: CGFloat) {
        guard allowsMultiple else { return }

        let frames = visibleRows.map { rowFrames[$0.id] }
        guard let current = RowRangeSelect.index(atY: currentY, frames: frames) else { return }

        if selectionBeforeDrag == nil {
            selectionBeforeDrag = selected
            dragAnchorIndex = RowRangeSelect.index(atY: startY, frames: frames)
        }
        guard let anchor = dragAnchorIndex else { return }

        var next = selectionBeforeDrag ?? []
        for index in RowRangeSelect.span(anchor, current) {
            next.insert(visibleRows[index].id)
        }
        if next != selected { selected = next }
    }

    private func endRangeSelection() {
        selectionBeforeDrag = nil
        dragAnchorIndex = nil
    }

    private func confirm() {
        didAttempt = true
        if namePlaceholder != nil, trimmedName.isEmpty || isDuplicate {
            return
        }
        guard !requiresSelection || !selected.isEmpty else { return }
        let order = rows.map(\.id).filter(selected.contains)
        onConfirm(trimmedName, order)
    }
}

/// A picker line: artwork, title over subtitle, and a radio dot that turns red
/// with the artwork frame and the title when selected.
private struct SelectionPickRow: View {
    let row: SelectionRow
    let isSelected: Bool
    /// Called on click; the Bool is true when Shift is held, so the sheet can
    /// extend the selection into a range.
    let onToggle: (Bool) -> Void
    /// Reports the drag's start and current Y (global coordinates).
    let onDragAcross: (CGFloat, CGFloat) -> Void
    let onDragEnded: () -> Void

    @State private var artworkImage: NSImage?

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let artworkImage {
                    Image(nsImage: artworkImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: row.systemImage)
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.gray.opacity(0.18))
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(isSelected ? Color.red : Color.clear, lineWidth: 2)
            )
            .task(id: row.coverFileName) {
                guard let cover = row.coverFileName else { return }
                let name = cover
                let image = await Task.detached(priority: .utility) {
                    Artwork.image(for: name)
                }.value
                artworkImage = image
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.body)
                    .fontWeight(isSelected ? .bold : .regular)
                    .foregroundColor(isSelected ? .red : .primary)
                    .lineLimit(1)
                Text(row.subtitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 13))
                .foregroundColor(isSelected ? .red : .secondary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: SelectionRowFramesKey.self,
                    value: [row.id: geo.frame(in: .global)]
                )
            }
        )
        .onTapGesture {
            onToggle(NSEvent.modifierFlags.contains(.shift))
        }
        // Coexists with the tap: only a move of 3pt or more counts as a drag,
        // so a plain click still toggles a single row.
        .simultaneousGesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .onChanged { value in
                    onDragAcross(value.startLocation.y, value.location.y)
                }
                .onEnded { _ in onDragEnded() }
        )
    }
}

/// Where each picker row sits on screen, for turning a drag into a range.
private struct SelectionRowFramesKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

import SwiftUI

/// Renames an album.
///
/// Albums are created from the shared song picker, so this dialog only asks for
/// a name; the cover can be set later from the album's menu.
struct AlbumEditorSheet: View {
    let initialName: String
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @State private var name: String
    @FocusState private var isFocused: Bool

    init(
        initialName: String,
        onSave: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.initialName = initialName
        self.onSave = onSave
        self.onCancel = onCancel
        _name = State(initialValue: initialName)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("albums.rename")
                .font(.headline)

            TextField("albums.name.placeholder", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit(save)
                .onChange(of: name) { _, newValue in
                    if newValue.count > LibraryLimits.albumName {
                        name = String(newValue.prefix(LibraryLimits.albumName))
                    }
                }

            Spacer(minLength: 0)

            HStack {
                Spacer()
                Button("common.cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("common.done", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedName.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380, height: 170)
        .onAppear { isFocused = true }
    }

    private func save() {
        guard !trimmedName.isEmpty else { return }
        onSave(trimmedName)
    }
}

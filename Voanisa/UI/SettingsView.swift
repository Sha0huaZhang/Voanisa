import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var library: LibraryController
    @AppStorage("appLanguage") private var appLanguageRawValue = AppLanguage.system.rawValue
    @State private var isConfirmingRestart = false
    @State private var isCheckingVersion = false
    @State private var versionOutcome: VersionCheck.Outcome?
    /// Set right after the upgrade command is copied; the button says "Copied".
    @State private var didCopyUpgradeCommand = false
    @State private var isShowingWMASetup = false
    @State private var ffmpegInstalled = FFmpegLocation.isInstalled

    var body: some View {
        Group {
            if #available(macOS 26.0, *) {
                glassLayout
            } else {
                formLayout
            }
        }
        .sheet(isPresented: $isShowingWMASetup, onDismiss: {
            ffmpegInstalled = FFmpegLocation.isInstalled
        }) {
            WMASetupSheet { isShowingWMASetup = false }
        }
        .alert("settings.language.restart.title", isPresented: $isConfirmingRestart) {
            Button("common.later", role: .cancel) {}
            Button("common.restart", action: relaunch)
                .keyboardShortcut(.defaultAction)
        } message: {
            Text("settings.language.restart.message")
        }
    }

    /// macOS 26+ puts each section on a glass card over the soft page grey.
    private var glassLayout: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                GlassCard(title: "settings.language") { languageContent }
                GlassCard(title: "settings.library") { libraryContent }
                GlassCard(title: "settings.wma") { wmaContent }
                GlassCard(title: "settings.version") { versionContent }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        // The scroll view's own background has to go, or the page grey never
        // reaches the glass and every card disappears into the white.
        .scrollContentBackground(.hidden)
        .background { GlassPageBackground() }
    }

    /// Older systems keep the grouped form, unchanged.
    private var formLayout: some View {
        Form {
            Section("settings.language") { languageContent }
            Section("settings.library") { libraryContent }
            Section("settings.wma") { wmaContent }
            Section("settings.version") { versionContent }
        }
        .formStyle(.grouped)
    }

    // MARK: - Section content, shared by both layouts

    @ViewBuilder
    private var languageContent: some View {
        Picker("settings.language", selection: $appLanguageRawValue) {
            ForEach(AppLanguage.allCases) { language in
                Text(language.title).tag(language.rawValue)
            }
        }
        .labelsHidden()
        .onChange(of: appLanguageRawValue) { _, newValue in
            (AppLanguage(rawValue: newValue) ?? .system).apply()
            isConfirmingRestart = true
        }
    }

    @ViewBuilder
    private var libraryContent: some View {
        ValueRow(title: "settings.songCount") { Text("\(library.tracks.count)") }

        Text("settings.library.hint")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

        Button("settings.library.export") {
            exportLibrary()
        }
        .disabled(library.tracks.isEmpty)

        Text("settings.library.export.hint")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var wmaContent: some View {
        Label {
            Text(
                ffmpegInstalled
                    ? LocalizedStringKey("settings.wma.enabled")
                    : LocalizedStringKey("settings.wma.disabled")
            )
        } icon: {
            if ffmpegInstalled {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.red)
            }
        }
        .font(.callout)

        Text("settings.wma.hint")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

        HStack(spacing: 8) {
            Button("settings.wma.setup") {
                isShowingWMASetup = true
            }

            if ffmpegInstalled {
                Button("settings.wma.remove", role: .destructive) {
                    FFmpegLocation.removeCopy()
                    Diagnostics.log("WMA 支持：已删除 ffmpeg 副本")
                    ffmpegInstalled = FFmpegLocation.isInstalled
                }
            }
        }

        Text("settings.wma.license")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var versionContent: some View {
        ValueRow(title: "settings.version.current") { Text(AppVersion.current).textSelection(.enabled) }
        ValueRow(title: "settings.version.source") { Text(installSourceKey) }

        HStack(spacing: 8) {
            Button("settings.version.check", action: checkForUpdates)
                .disabled(isCheckingVersion)

            if isCheckingVersion {
                ProgressView()
                    .controlSize(.small)
                Text("settings.version.checking")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }

        versionStatus
    }

    @ViewBuilder
    private var versionStatus: some View {
        switch versionOutcome {
        case .upToDate:
            Label("settings.version.upToDate", systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(.secondary)

        case .updateAvailable(let latest):
            VStack(alignment: .leading, spacing: 8) {
                Label {
                    Text(verbatim: VersionCheck.availableMessage(latest: latest))
                } icon: {
                    Image(systemName: "arrow.down.circle.fill")
                }
                .font(.callout)
                .fontWeight(.semibold)

                if HomebrewCask.isInstalled {
                    // Installed by Homebrew Cask: update through brew instead of
                    // asking the user to drag a new DMG over brew's copy.
                    Text("settings.version.guide.cask")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Text(verbatim: HomebrewCask.upgradeCommand)
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Color(nsColor: .controlBackgroundColor),
                                in: RoundedRectangle(cornerRadius: 6)
                            )

                        Button(didCopyUpgradeCommand ? "settings.version.copied" : "settings.version.copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(HomebrewCask.upgradeCommand, forType: .string)
                            didCopyUpgradeCommand = true
                        }
                    }
                } else {
                    Text("settings.version.guide")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Button("settings.version.download") {
                        NSWorkspace.shared.open(UpdateChecker.downloadPage)
                    }
                }
            }

        case .failed:
            Text("settings.version.failed")
                .font(.callout)
                .foregroundColor(.red)
                .fixedSize(horizontal: false, vertical: true)

        case nil:
            EmptyView()
        }
    }

    /// How this copy was installed — Homebrew Cask or a hand-dragged DMG
    private var installSourceKey: LocalizedStringKey {
        HomebrewCask.isInstalled ? "settings.version.source.cask" : "settings.version.source.dmg"
    }

    private func checkForUpdates() {
        isCheckingVersion = true
        versionOutcome = nil
        didCopyUpgradeCommand = false
        Task {
            let tag = try? await UpdateChecker.latestTag()
            await MainActor.run {
                versionOutcome = VersionCheck.outcome(
                    current: AppVersion.current,
                    latestTag: tag
                )
                isCheckingVersion = false
            }
        }
    }

    private func exportLibrary() {
        let panel = NSSavePanel()
        panel.title = String(localized: "settings.library.export")
        panel.nameFieldStringValue = "library.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }
        library.exportLibrary(to: url)
    }

    /// Launches a fresh instance and quits this one so the new AppleLanguages
    /// value is read from scratch.
    private func relaunch() {
        let url = Bundle.main.bundleURL
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
    }
}

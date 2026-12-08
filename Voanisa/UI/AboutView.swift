import AppKit
import SwiftUI

struct AboutView: View {
    private static let websiteURL = URL(string: "https://voanisa.macwave.org")!
    private static let githubURL = URL(string: "https://github.com/Sha0huaZhang/Voanisa")!
    private static let licenseURL = URL(string: "https://github.com/Sha0huaZhang/Voanisa/blob/main/LICENSE")!

    var body: some View {
        Group {
            if #available(macOS 26.0, *) {
                glassLayout
            } else {
                formLayout
            }
        }
    }

    /// macOS 26+ puts the page on a glass card over the soft page grey.
    private var glassLayout: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                GlassCard(title: "settings.about") { aboutContent }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        // The scroll view's own background has to go, or the page grey never
        // reaches the glass and the card disappears into the white.
        .scrollContentBackground(.hidden)
        .background { GlassPageBackground() }
    }

    /// Older systems keep the grouped form, unchanged.
    private var formLayout: some View {
        Form {
            Section("settings.about") { aboutContent }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var aboutContent: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 4) {
                Text("Voanisa")
                    .font(.title3)
                    .fontWeight(.semibold)
                Text("settings.about.tagline")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }

        Text("settings.about.description")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

        ValueRow(title: "settings.version") {
            Text(AppVersion.display)
                .textSelection(.enabled)
        }
        ValueRow(title: "settings.about.rustCore") {
            Text(RustCore.version)
                .textSelection(.enabled)
        }

        HStack(spacing: 14) {
            Link("settings.about.website", destination: Self.websiteURL)
            Link("settings.about.github", destination: Self.githubURL)
            Link("settings.about.license", destination: Self.licenseURL)
            Button("settings.about.openLog") {
                NSWorkspace.shared.open(Diagnostics.fileURL)
            }
        }

        Text("settings.about.copyright")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

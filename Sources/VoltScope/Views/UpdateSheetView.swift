import ChargerCore
import SwiftUI

struct UpdateSheetView: View {
    @Bindable var updateService: UpdateService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            Divider()

            content

            Divider()

            footer
        }
        .padding(20)
        .frame(width: 480)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: headerIcon)
                .font(.system(size: 32))
                .foregroundStyle(headerColor)
                .symbolRenderingMode(.hierarchical)

            VStack(alignment: .leading, spacing: 2) {
                Text(headerTitle)
                    .font(.headline)
                Text("Installed version: v\(updateService.currentVersion.description)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }

    private var headerIcon: String {
        switch updateService.state {
        case .checking: return "arrow.triangle.2.circlepath.circle.fill"
        case .updateAvailable: return "arrow.down.circle.fill"
        case .upToDate: return "checkmark.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        case .idle: return "bolt.circle.fill"
        }
    }

    private var headerColor: Color {
        switch updateService.state {
        case .checking: return .accentColor
        case .updateAvailable: return .green
        case .upToDate: return .green
        case .error: return .orange
        case .idle: return .accentColor
        }
    }

    private var headerTitle: String {
        switch updateService.state {
        case .checking: return "Checking for Updates…"
        case let .updateAvailable(release): return "VoltScope v\(release.version.description) Is Available"
        case .upToDate: return "You're Up to Date"
        case .error: return "Update Check Failed"
        case .idle: return "Software Update"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch updateService.state {
        case .checking:
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("Contacting GitHub Releases (AngusAY/VoltScope)…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12)

        case let .upToDate(latest):
            VStack(alignment: .leading, spacing: 6) {
                Text("VoltScope v\(updateService.currentVersion.description) is currently the newest version available (latest release: v\(latest.description)).")
                    .font(.callout)
                if let checked = updateService.lastCheckedAt {
                    Text("Last checked \(checked.formatted(date: .abbreviated, time: .shortened)).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)

        case let .updateAvailable(release):
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("v\(updateService.currentVersion.description)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Image(systemName: "arrow.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("v\(release.version.description)")
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(.green)

                    if let size = release.assetSizeBytes, size > 0 {
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }

                if let assetName = release.assetName {
                    Text("Package: \(assetName)")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }

                ScrollView {
                    Text(release.releaseNotes)
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(height: 150)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color(nsColor: .separatorColor), lineWidth: 0.75)
                )
            }

        case let .error(message):
            VStack(alignment: .leading, spacing: 8) {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("You can also check the GitHub Releases page directly in your browser.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 6)

        case .idle:
            Text("Click Check Again to query GitHub Releases for a newer version of VoltScope.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private var footer: some View {
        switch updateService.state {
        case let .updateAvailable(release):
            HStack(spacing: 8) {
                Button("Skip This Version") {
                    updateService.skipVersion(release)
                    dismiss()
                }
                Spacer()
                Button("View on GitHub") {
                    updateService.openReleasePage(release)
                }
                Button("Later") {
                    dismiss()
                }
                Button("Download Update") {
                    updateService.openDownload(release)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }

        case .error:
            HStack(spacing: 8) {
                Button("Open Releases Page") {
                    updateService.openReleasesOverview()
                }
                Spacer()
                Button("Retry") {
                    updateService.checkForUpdates(userInitiated: true)
                }
                Button("Close") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }

        case .checking:
            HStack {
                Spacer()
                Button("Close") {
                    dismiss()
                }
            }

        case .upToDate, .idle:
            HStack(spacing: 8) {
                Button("Check Again") {
                    updateService.checkForUpdates(userInitiated: true)
                }
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

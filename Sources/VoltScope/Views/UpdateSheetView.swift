import ChargerCore
import SwiftUI

/// Legacy fallback sheet retained for source compatibility; packaged builds use Sparkle's native updater UI.
struct UpdateSheetView: View {
    @Bindable var updateService: UpdateService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("VoltScope Updates")
                .font(.headline)
            Text("Installed version: v\(updateService.currentVersion.description)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack {
                Button("Open Releases Page") {
                    updateService.openReleasesOverview()
                }
                Spacer()
                Button("Check for Updates…") {
                    updateService.checkForUpdates()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!updateService.canCheckForUpdates)
                Button("Close") { dismiss() }
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

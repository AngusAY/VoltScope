import AppKit
import ChargerCore
import Foundation
import Observation
import Sparkle

@MainActor
@Observable
final class UpdateService {
    private let updaterController: SPUStandardUpdaterController?
    private var canCheckObservation: NSKeyValueObservation?
    private var lastCheckObservation: NSKeyValueObservation?

    let currentVersion: SemanticVersion
    let isSparkleAvailable: Bool

    var canCheckForUpdates: Bool = false
    var lastCheckedAt: Date?

    var autoCheckEnabled: Bool {
        didSet {
            updaterController?.updater.automaticallyChecksForUpdates = autoCheckEnabled
        }
    }

    init(currentVersion: SemanticVersion = AppVersion.current) {
        self.currentVersion = currentVersion

        let hasFeedURL = (Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String)?.isEmpty == false
        let isBundledApp = Bundle.main.bundleURL.pathExtension == "app"

        if isBundledApp && hasFeedURL {
            let controller = SPUStandardUpdaterController(
                startingUpdater: true,
                updaterDelegate: nil,
                userDriverDelegate: nil
            )
            self.updaterController = controller
            self.isSparkleAvailable = true
            self.canCheckForUpdates = controller.updater.canCheckForUpdates
            self.autoCheckEnabled = controller.updater.automaticallyChecksForUpdates
            self.lastCheckedAt = controller.updater.lastUpdateCheckDate

            self.canCheckObservation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self, let updater = self.updaterController?.updater else { return }
                    self.canCheckForUpdates = updater.canCheckForUpdates
                    self.lastCheckedAt = updater.lastUpdateCheckDate
                }
            }
            self.lastCheckObservation = controller.updater.observe(\.lastUpdateCheckDate, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self, let updater = self.updaterController?.updater else { return }
                    self.lastCheckedAt = updater.lastUpdateCheckDate
                }
            }
        } else {
            self.updaterController = nil
            self.isSparkleAvailable = false
            self.canCheckForUpdates = true
            self.autoCheckEnabled = false
            self.lastCheckedAt = nil
        }
    }

    func performLaunchAutoCheckIfNeeded() {
        // Sparkle schedules automatic background checks natively when automaticallyChecksForUpdates is enabled.
    }

    func checkForUpdates() {
        if let updaterController {
            NSApp.activate(ignoringOtherApps: true)
            updaterController.checkForUpdates(nil)
            lastCheckedAt = updaterController.updater.lastUpdateCheckDate
        } else {
            openReleasesOverview()
        }
    }

    func openReleasesOverview() {
        NSWorkspace.shared.open(UpdateChecker.repositoryURL.appendingPathComponent("releases"))
    }
}

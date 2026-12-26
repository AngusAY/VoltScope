import AppKit
import ChargerCore
import Foundation
import Observation

@MainActor
@Observable
final class UpdateService {
    enum State: Equatable {
        case idle
        case checking
        case upToDate(latest: SemanticVersion)
        case updateAvailable(UpdateReleaseInfo)
        case error(String)
    }

    private enum DefaultsKey {
        static let autoCheckEnabled = "autoCheckForUpdates"
        static let lastCheckedAt = "lastUpdateCheckDate"
        static let skippedVersion = "skippedUpdateVersion"
    }

    private let checker: UpdateChecker
    private let defaults: UserDefaults
    private var hasRunLaunchCheck = false

    let currentVersion: SemanticVersion
    var state: State = .idle
    var isPresentingUpdateSheet: Bool = false

    var autoCheckEnabled: Bool {
        didSet {
            defaults.set(autoCheckEnabled, forKey: DefaultsKey.autoCheckEnabled)
        }
    }

    var lastCheckedAt: Date? {
        didSet {
            defaults.set(lastCheckedAt, forKey: DefaultsKey.lastCheckedAt)
        }
    }

    var skippedVersion: String? {
        didSet {
            defaults.set(skippedVersion, forKey: DefaultsKey.skippedVersion)
        }
    }

    init(
        checker: UpdateChecker = UpdateChecker(),
        defaults: UserDefaults = .standard,
        currentVersion: SemanticVersion = AppVersion.current
    ) {
        self.checker = checker
        self.defaults = defaults
        self.currentVersion = currentVersion
        self.autoCheckEnabled = defaults.bool(forKey: DefaultsKey.autoCheckEnabled)
        self.lastCheckedAt = defaults.object(forKey: DefaultsKey.lastCheckedAt) as? Date
        self.skippedVersion = defaults.string(forKey: DefaultsKey.skippedVersion)
    }

    var availableRelease: UpdateReleaseInfo? {
        if case let .updateAvailable(release) = state {
            return release
        }
        return nil
    }

    var isChecking: Bool {
        if case .checking = state { return true }
        return false
    }

    func performLaunchAutoCheckIfNeeded() {
        guard !hasRunLaunchCheck else { return }
        hasRunLaunchCheck = true
        guard autoCheckEnabled else { return }

        if let last = lastCheckedAt, Date().timeIntervalSince(last) < 86_400 {
            return
        }
        checkForUpdates(userInitiated: false)
    }

    func checkForUpdates(userInitiated: Bool) {
        guard !isChecking else { return }
        state = .checking
        if userInitiated {
            isPresentingUpdateSheet = true
        }

        Task { [weak self] in
            guard let self else { return }
            let outcome = await self.checker.checkLatestRelease(currentVersion: self.currentVersion)
            self.lastCheckedAt = Date()

            switch outcome {
            case let .upToDate(_, latest):
                self.state = .upToDate(latest: latest)
            case let .updateAvailable(_, release):
                self.state = .updateAvailable(release)
                let isSkipped = (self.skippedVersion == release.version.description)
                if userInitiated || !isSkipped {
                    self.isPresentingUpdateSheet = true
                }
            case let .failed(message):
                self.state = .error(message)
            }
        }
    }

    func skipVersion(_ release: UpdateReleaseInfo) {
        skippedVersion = release.version.description
        isPresentingUpdateSheet = false
    }

    func clearSkippedVersion() {
        skippedVersion = nil
    }

    func openDownload(_ release: UpdateReleaseInfo) {
        NSWorkspace.shared.open(release.downloadURL)
    }

    func openReleasePage(_ release: UpdateReleaseInfo) {
        NSWorkspace.shared.open(release.releasePageURL)
    }

    func openReleasesOverview() {
        NSWorkspace.shared.open(UpdateChecker.repositoryURL.appendingPathComponent("releases"))
    }
}

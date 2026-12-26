import Foundation
import Testing
@testable import ChargerCore

@Suite("Update Checker & SemVer Tests")
struct UpdateCheckerTests {
    @Test("Parses valid semantic version strings including v-prefix and metadata")
    func parsesValidSemVer() {
        #expect(SemanticVersion("1.0.0") == SemanticVersion(major: 1, minor: 0, patch: 0))
        #expect(SemanticVersion("v1.2.3") == SemanticVersion(major: 1, minor: 2, patch: 3))
        #expect(SemanticVersion("V2.4") == SemanticVersion(major: 2, minor: 4, patch: 0))
        #expect(SemanticVersion("1.2.3-beta.1") == SemanticVersion(major: 1, minor: 2, patch: 3, prerelease: "beta.1"))
        #expect(SemanticVersion("v1.2.3+build.42") == SemanticVersion(major: 1, minor: 2, patch: 3))
        #expect(SemanticVersion("") == nil)
        #expect(SemanticVersion("not-a-version") == nil)
        #expect(SemanticVersion("1.2.3-") == nil)
    }

    @Test("Orders semantic versions correctly including prereleases")
    func comparesSemVer() {
        let v100Beta1 = SemanticVersion("1.0.0-beta.1")!
        let v100Beta2 = SemanticVersion("1.0.0-beta.2")!
        let v100 = SemanticVersion("1.0.0")!
        let v101 = SemanticVersion("1.0.1")!
        let v110 = SemanticVersion("1.1.0")!
        let v200 = SemanticVersion("2.0.0")!

        #expect(v100Beta1 < v100Beta2)
        #expect(v100Beta2 < v100)
        #expect(v100 < v101)
        #expect(v101 < v110)
        #expect(v110 < v200)
        #expect(!(v100 < v100))
    }

    @Test("Prioritizes universal DMG over ZIP and falls back cleanly")
    func selectsPreferredAsset() {
        let zipAsset = GitHubReleaseAsset(
            name: "VoltScope-1.1.0-universal.zip",
            browserDownloadURL: URL(string: "https://example.com/VoltScope-1.1.0-universal.zip")!,
            size: 12_000_000
        )
        let armDmg = GitHubReleaseAsset(
            name: "VoltScope-1.1.0-arm64.dmg",
            browserDownloadURL: URL(string: "https://example.com/VoltScope-1.1.0-arm64.dmg")!,
            size: 13_000_000
        )
        let universalDmg = GitHubReleaseAsset(
            name: "VoltScope-1.1.0-universal.dmg",
            browserDownloadURL: URL(string: "https://example.com/VoltScope-1.1.0-universal.dmg")!,
            size: 15_000_000
        )
        let checksums = GitHubReleaseAsset(
            name: "SHA256SUMS.txt",
            browserDownloadURL: URL(string: "https://example.com/SHA256SUMS.txt")!,
            size: 256
        )

        #expect(UpdateChecker.selectBestAsset(from: [checksums, zipAsset, armDmg, universalDmg]) == universalDmg)
        #expect(UpdateChecker.selectBestAsset(from: [checksums, zipAsset]) == zipAsset)
        #expect(UpdateChecker.selectBestAsset(from: [checksums]) == nil)
    }

    @Test("Detects available update from GitHub release JSON")
    func detectsAvailableUpdate() {
        let json = """
        {
          "tag_name": "v1.2.0",
          "name": "VoltScope 1.2.0",
          "body": "Added EPR 240W chart improvements.",
          "html_url": "https://github.com/AngusAY/VoltScope/releases/tag/v1.2.0",
          "published_at": "2026-12-28T10:00:00Z",
          "draft": false,
          "prerelease": false,
          "assets": [
            {
              "name": "VoltScope-1.2.0-universal.dmg",
              "browser_download_url": "https://github.com/AngusAY/VoltScope/releases/download/v1.2.0/VoltScope-1.2.0-universal.dmg",
              "size": 14500000
            }
          ]
        }
        """.data(using: .utf8)!

        let outcome = UpdateChecker.evaluate(
            currentVersion: SemanticVersion(major: 1, minor: 0, patch: 0),
            releaseJSON: json
        )

        guard case let .updateAvailable(current, release) = outcome else {
            Issue.record("Expected .updateAvailable, got \(outcome)")
            return
        }
        #expect(current == SemanticVersion(major: 1, minor: 0, patch: 0))
        #expect(release.version == SemanticVersion(major: 1, minor: 2, patch: 0))
        #expect(release.assetName == "VoltScope-1.2.0-universal.dmg")
        #expect(release.downloadURL.absoluteString.hasSuffix(".dmg"))
        #expect(release.releaseNotes == "Added EPR 240W chart improvements.")
    }

    @Test("Reports up-to-date when installed version equals or exceeds latest release")
    func reportsUpToDate() {
        let json = """
        {
          "tag_name": "v1.0.0",
          "name": "VoltScope 1.0.0",
          "body": "Initial release",
          "html_url": "https://github.com/AngusAY/VoltScope/releases/tag/v1.0.0",
          "draft": false,
          "assets": []
        }
        """.data(using: .utf8)!

        let equalOutcome = UpdateChecker.evaluate(
            currentVersion: SemanticVersion(major: 1, minor: 0, patch: 0),
            releaseJSON: json
        )
        #expect(equalOutcome == .upToDate(
            current: SemanticVersion(major: 1, minor: 0, patch: 0),
            latest: SemanticVersion(major: 1, minor: 0, patch: 0)
        ))

        let aheadOutcome = UpdateChecker.evaluate(
            currentVersion: SemanticVersion(major: 1, minor: 1, patch: 0),
            releaseJSON: json
        )
        #expect(aheadOutcome == .upToDate(
            current: SemanticVersion(major: 1, minor: 1, patch: 0),
            latest: SemanticVersion(major: 1, minor: 0, patch: 0)
        ))
    }

    @Test("Handles malformed JSON gracefully")
    func handlesMalformedJSON() {
        let outcome = UpdateChecker.evaluate(
            currentVersion: SemanticVersion(major: 1, minor: 0, patch: 0),
            releaseJSON: Data("not json".utf8)
        )
        guard case .failed = outcome else {
            Issue.record("Expected .failed, got \(outcome)")
            return
        }
    }
}

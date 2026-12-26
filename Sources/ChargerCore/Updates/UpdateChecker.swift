import Foundation

public struct GitHubReleaseAsset: Codable, Sendable, Equatable {
    public let name: String
    public let browserDownloadURL: URL
    public let size: Int

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
    }

    public init(name: String, browserDownloadURL: URL, size: Int) {
        self.name = name
        self.browserDownloadURL = browserDownloadURL
        self.size = size
    }
}

public struct UpdateReleaseInfo: Sendable, Equatable {
    public let version: SemanticVersion
    public let tagName: String
    public let title: String
    public let releaseNotes: String
    public let publishedAt: Date?
    public let releasePageURL: URL
    public let downloadURL: URL
    public let assetName: String?
    public let assetSizeBytes: Int?

    public init(
        version: SemanticVersion,
        tagName: String,
        title: String,
        releaseNotes: String,
        publishedAt: Date?,
        releasePageURL: URL,
        downloadURL: URL,
        assetName: String?,
        assetSizeBytes: Int?
    ) {
        self.version = version
        self.tagName = tagName
        self.title = title
        self.releaseNotes = releaseNotes
        self.publishedAt = publishedAt
        self.releasePageURL = releasePageURL
        self.downloadURL = downloadURL
        self.assetName = assetName
        self.assetSizeBytes = assetSizeBytes
    }
}

public enum UpdateCheckOutcome: Sendable, Equatable {
    case upToDate(current: SemanticVersion, latest: SemanticVersion)
    case updateAvailable(current: SemanticVersion, release: UpdateReleaseInfo)
    case failed(message: String)
}

private struct GitHubReleasePayload: Codable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: URL
    let publishedAt: String?
    let draft: Bool?
    let prerelease: Bool?
    let assets: [GitHubReleaseAsset]?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case publishedAt = "published_at"
        case draft
        case prerelease
        case assets
    }
}

public struct UpdateChecker: Sendable {
    public static let defaultRepository = "AngusAY/VoltScope"
    public static let websiteURL = URL(string: "https://voltscope.angusay.org")!
    public static let repositoryURL = URL(string: "https://github.com/AngusAY/VoltScope")!

    public let repository: String

    public init(repository: String = UpdateChecker.defaultRepository) {
        self.repository = repository
    }

    public var latestReleaseEndpoint: URL {
        URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    }

    /// Pure evaluation of a GitHub Releases `/releases/latest` JSON payload against a current version.
    public static func evaluate(currentVersion: SemanticVersion, releaseJSON data: Data) -> UpdateCheckOutcome {
        let decoder = JSONDecoder()
        let payload: GitHubReleasePayload
        do {
            payload = try decoder.decode(GitHubReleasePayload.self, from: data)
        } catch {
            return .failed(message: "Could not parse release metadata from GitHub.")
        }

        if payload.draft == true {
            return .upToDate(current: currentVersion, latest: currentVersion)
        }

        guard let latestVersion = SemanticVersion(payload.tagName) else {
            return .failed(message: "Unrecognized release version tag: \(payload.tagName)")
        }

        if latestVersion <= currentVersion {
            return .upToDate(current: currentVersion, latest: latestVersion)
        }

        let preferredAsset = selectBestAsset(from: payload.assets ?? [])
        let publishedDate: Date? = payload.publishedAt.flatMap { iso in
            let fmt = ISO8601DateFormatter()
            return fmt.date(from: iso)
        }

        let cleanedNotes = (payload.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (payload.name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? "VoltScope \(payload.tagName)"

        let release = UpdateReleaseInfo(
            version: latestVersion,
            tagName: payload.tagName,
            title: title,
            releaseNotes: cleanedNotes.isEmpty ? "No release notes provided." : cleanedNotes,
            publishedAt: publishedDate,
            releasePageURL: payload.htmlURL,
            downloadURL: preferredAsset?.browserDownloadURL ?? payload.htmlURL,
            assetName: preferredAsset?.name,
            assetSizeBytes: preferredAsset?.size
        )

        return .updateAvailable(current: currentVersion, release: release)
    }

    /// Prioritizes macOS `.dmg` (preferring universal builds), then `.zip`, otherwise nil (fallback to release page).
    public static func selectBestAsset(from assets: [GitHubReleaseAsset]) -> GitHubReleaseAsset? {
        let dmgAssets = assets.filter { $0.name.lowercased().hasSuffix(".dmg") }
        if let universalDmg = dmgAssets.first(where: { $0.name.lowercased().contains("universal") }) {
            return universalDmg
        }
        if let firstDmg = dmgAssets.first {
            return firstDmg
        }

        let zipAssets = assets.filter { $0.name.lowercased().hasSuffix(".zip") }
        if let universalZip = zipAssets.first(where: { $0.name.lowercased().contains("universal") }) {
            return universalZip
        }
        return zipAssets.first
    }

    /// Queries GitHub Releases API for the latest published release.
    public func checkLatestRelease(
        currentVersion: SemanticVersion = AppVersion.current,
        session: URLSession = .shared
    ) async -> UpdateCheckOutcome {
        var request = URLRequest(url: latestReleaseEndpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("VoltScope/\(currentVersion.description)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failed(message: "Unexpected response while checking for updates.")
            }

            switch http.statusCode {
            case 200:
                return Self.evaluate(currentVersion: currentVersion, releaseJSON: data)
            case 404:
                return .upToDate(current: currentVersion, latest: currentVersion)
            case 403, 429:
                return .failed(message: "GitHub API rate limit reached. Try again later or check GitHub Releases directly.")
            default:
                return .failed(message: "GitHub returned HTTP \(http.statusCode) while checking for updates.")
            }
        } catch let urlError as URLError where urlError.code == .notConnectedToInternet {
            return .failed(message: "No internet connection.")
        } catch let urlError as URLError where urlError.code == .timedOut {
            return .failed(message: "Update check timed out.")
        } catch {
            return .failed(message: "Update check failed: \(error.localizedDescription)")
        }
    }
}

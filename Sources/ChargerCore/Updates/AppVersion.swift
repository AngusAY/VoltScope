import Foundation

/// Semantic version parser and comparator (e.g. "1.0.0", "v1.2.3", "1.2.3-beta.1").
public struct SemanticVersion: Sendable, Hashable, Comparable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: String?

    public init(major: Int, minor: Int, patch: Int, prerelease: String? = nil) {
        self.major = max(0, major)
        self.minor = max(0, minor)
        self.patch = max(0, patch)
        self.prerelease = prerelease?.isEmpty == true ? nil : prerelease
    }

    public init?(_ raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        guard !trimmed.isEmpty else { return nil }

        // Strip build metadata (+...)
        let withoutBuild = trimmed.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? trimmed

        // Split prerelease (-...)
        let parts = withoutBuild.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let corePart = String(parts[0])
        let prereleasePart: String? = parts.count > 1 ? String(parts[1]) : nil

        let numbers = corePart.split(separator: ".")
        guard (2...3).contains(numbers.count) else { return nil }
        guard let maj = Int(numbers[0]), let min = Int(numbers[1]), maj >= 0, min >= 0 else { return nil }
        let pat: Int
        if numbers.count == 3 {
            guard let p = Int(numbers[2]), p >= 0 else { return nil }
            pat = p
        } else {
            pat = 0
        }

        if let pre = prereleasePart, pre.isEmpty {
            return nil
        }

        self.major = maj
        self.minor = min
        self.patch = pat
        self.prerelease = prereleasePart
    }

    public var description: String {
        if let prerelease {
            return "\(major).\(minor).\(patch)-\(prerelease)"
        }
        return "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil):
            return false
        case (_?, nil):
            // Prerelease has lower precedence than the corresponding stable release.
            return true
        case (nil, _?):
            return false
        case let (lPre?, rPre?):
            let lIds = lPre.split(separator: ".")
            let rIds = rPre.split(separator: ".")
            let count = min(lIds.count, rIds.count)
            for i in 0..<count {
                let lStr = String(lIds[i])
                let rStr = String(rIds[i])
                if lStr == rStr { continue }
                if let lInt = Int(lStr), let rInt = Int(rStr) {
                    return lInt < rInt
                }
                if Int(lStr) != nil { return true }
                if Int(rStr) != nil { return false }
                return lStr < rStr
            }
            return lIds.count < rIds.count
        }
    }
}

public enum AppVersion {
    public static let fallbackVersionString = "1.0.0"

    public static var currentString: String {
        if let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           !short.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return short
        }
        return fallbackVersionString
    }

    public static var current: SemanticVersion {
        SemanticVersion(currentString) ?? SemanticVersion(major: 1, minor: 0, patch: 0)
    }
}

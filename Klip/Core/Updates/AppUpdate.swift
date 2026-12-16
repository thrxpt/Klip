import Foundation

nonisolated struct AppVersion: Sendable, Hashable, Comparable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: [String]

    init(major: Int, minor: Int, patch: Int = 0, prerelease: [String] = []) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    init?(_ raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        guard !trimmed.isEmpty else { return nil }

        let withoutBuild = trimmed.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? trimmed
        let parts = withoutBuild.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let corePart = String(parts[0])
        let coreSegments = corePart.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(coreSegments.count) else { return nil }

        var numbers: [Int] = []
        numbers.reserveCapacity(3)
        for seg in coreSegments {
            guard !seg.isEmpty, seg.allSatisfy(\.isASCII), seg.allSatisfy(\.isNumber), let value = Int(seg) else {
                return nil
            }
            numbers.append(value)
        }

        let prereleaseSegments: [String]
        if parts.count == 2 {
            let preRaw = String(parts[1])
            let splitPre = preRaw.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard !splitPre.isEmpty, splitPre.allSatisfy({ !$0.isEmpty }) else { return nil }
            prereleaseSegments = splitPre
        } else {
            prereleaseSegments = []
        }

        self.major = numbers[0]
        self.minor = numbers[1]
        self.patch = numbers.count == 3 ? numbers[2] : 0
        self.prerelease = prereleaseSegments
    }

    var description: String {
        let base = "\(major).\(minor).\(patch)"
        if prerelease.isEmpty {
            return base
        }
        return "\(base)-\(prerelease.joined(separator: "."))"
    }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        switch (lhs.prerelease.isEmpty, rhs.prerelease.isEmpty) {
        case (true, true):
            return false
        case (true, false):
            return false
        case (false, true):
            return true
        case (false, false):
            let count = min(lhs.prerelease.count, rhs.prerelease.count)
            for idx in 0..<count {
                let a = lhs.prerelease[idx]
                let b = rhs.prerelease[idx]
                if a == b { continue }
                switch (Int(a), Int(b)) {
                case let (ai?, bi?):
                    return ai < bi
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                case (.none, .none):
                    return a < b
                }
            }
            return lhs.prerelease.count < rhs.prerelease.count
        }
    }
}

nonisolated struct AvailableUpdate: Sendable, Equatable {
    let displayVersion: String
    let buildVersion: String
    let infoURL: URL?
    let publishedAt: Date?

    var normalizedVersion: AppVersion? {
        AppVersion(displayVersion)
    }

    var displayTag: String {
        if let normalized = normalizedVersion {
            return "v\(normalized.description)"
        }
        let trimmed = displayVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? buildVersion.trimmingCharacters(in: .whitespacesAndNewlines) : trimmed
        if base.hasPrefix("v") || base.hasPrefix("V") {
            return base
        }
        return "v\(base)"
    }
}

nonisolated enum UpdateStatus: Sendable, Equatable {
    case idle
    case checking
    case upToDate(current: String, checkedAt: Date)
    case updateAvailable(AvailableUpdate, checkedAt: Date)
    case notConfigured
    case failed(String)
}

nonisolated enum SparkleConfigurationError: Error, LocalizedError, Sendable, Equatable {
    case missingFeedURL
    case insecureFeedURL(String)
    case missingPublicEDKey
    case invalidPublicEDKey

    var errorDescription: String? {
        switch self {
        case .missingFeedURL:
            return "SUFeedURL is missing from Info.plist."
        case .insecureFeedURL(let raw):
            return "SUFeedURL '\(raw)' must be a valid HTTPS URL."
        case .missingPublicEDKey:
            return "SUPublicEDKey is missing from Info.plist."
        case .invalidPublicEDKey:
            return "SUPublicEDKey must be a valid base64-encoded 32-byte Ed25519 public key."
        }
    }
}

nonisolated struct SparkleConfiguration: Sendable, Equatable {
    let feedURL: URL
    let publicEDKey: String

    static func validate(infoDictionary: [String: Any]) -> Result<SparkleConfiguration, SparkleConfigurationError> {
        let rawFeed = (infoDictionary["SUFeedURL"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !rawFeed.isEmpty else {
            return .failure(.missingFeedURL)
        }
        guard let url = URL(string: rawFeed),
              url.scheme?.lowercased() == "https",
              let host = url.host,
              !host.isEmpty else {
            return .failure(.insecureFeedURL(rawFeed))
        }

        let rawKey = (infoDictionary["SUPublicEDKey"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !rawKey.isEmpty else {
            return .failure(.missingPublicEDKey)
        }
        guard let keyData = Data(base64Encoded: rawKey), keyData.count == 32 else {
            return .failure(.invalidPublicEDKey)
        }

        return .success(SparkleConfiguration(feedURL: url, publicEDKey: rawKey))
    }
}

nonisolated enum UpdateCheckKind: Sendable, Equatable {
    case userInitiated
    case background
}

nonisolated enum UpdateCycleError: Sendable, Equatable {
    case noUpdate
    case canceled
    case failed(String)

    static func classify(domain: String, code: Int, description: String) -> UpdateCycleError {
        if domain == "SUSparkleErrorDomain" {
            switch code {
            case 1001:
                return .noUpdate
            case 4007:
                return .canceled
            default:
                break
            }
        }
        return .failed(description)
    }
}

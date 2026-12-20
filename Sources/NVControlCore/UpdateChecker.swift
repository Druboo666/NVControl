import Foundation

public struct AppVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int = 0, patch: Int = 0) {
        self.major = max(0, major)
        self.minor = max(0, minor)
        self.patch = max(0, patch)
    }

    public init?(parsing raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        // Strip prerelease or build metadata (e.g. 1.3.0-beta.1 or 1.3.0+4)
        if let cutIdx = trimmed.firstIndex(where: { $0 == "-" || $0 == "+" }) {
            trimmed = String(trimmed[..<cutIdx])
        }
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        var nums: [Int] = []
        for p in parts {
            guard !p.isEmpty, p.utf8.allSatisfy({ (48...57).contains($0) }), let v = Int(p) else { return nil }
            nums.append(v)
        }
        self.major = nums[0]
        self.minor = nums.count > 1 ? nums[1] : 0
        self.patch = nums.count > 2 ? nums[2] : 0
    }

    public var description: String {
        "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

public struct ReleaseInfo: Sendable, Equatable {
    public let tagName: String
    public let version: AppVersion
    public let title: String
    public let notes: String
    public let htmlURL: URL
    public let dmgDownloadURL: URL?
    public let zipDownloadURL: URL?
    public let zipDigest: String?
    public let publishedAt: String?

    public var preferredDownloadURL: URL {
        dmgDownloadURL ?? zipDownloadURL ?? htmlURL
    }

    public init(
        tagName: String,
        version: AppVersion,
        title: String,
        notes: String,
        htmlURL: URL,
        dmgDownloadURL: URL?,
        zipDownloadURL: URL?,
        publishedAt: String?,
        zipDigest: String? = nil
    ) {
        self.tagName = tagName
        self.version = version
        self.title = title
        self.notes = notes
        self.htmlURL = htmlURL
        self.dmgDownloadURL = dmgDownloadURL
        self.zipDownloadURL = zipDownloadURL
        self.publishedAt = publishedAt
        self.zipDigest = zipDigest
    }
}

public enum UpdateCheckResult: Sendable, Equatable {
    case upToDate(current: AppVersion, latest: AppVersion)
    case updateAvailable(current: AppVersion, release: ReleaseInfo)
    case failed(String)
}

public enum UpdateCheckerError: Error, LocalizedError, Sendable {
    case invalidPayload
    case invalidVersion(String)
    case httpStatus(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidPayload:
            return "Invalid release response from GitHub."
        case let .invalidVersion(tag):
            return "Unrecognized release version tag: \(tag)"
        case let .httpStatus(code):
            return "GitHub API returned HTTP \(code)."
        }
    }
}

public enum UpdateChecker {
    public static let defaultRepo = "GeekAudio/NVControl"
    public static let fallbackVersionString = "2.1.12"

    public static func currentBundleVersion(bundle: Bundle = .main) -> AppVersion {
        if let short = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           let parsed = AppVersion(parsing: short) {
            return parsed
        }
        return AppVersion(parsing: fallbackVersionString) ?? AppVersion(major: 2, minor: 1)
    }

    private struct GitHubAssetPayload: Decodable {
        let name: String
        let browser_download_url: String
        let digest: String?
    }

    private struct GitHubReleasePayload: Decodable {
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: String
        let published_at: String?
        let draft: Bool?
        let prerelease: Bool?
        let assets: [GitHubAssetPayload]?
    }

    public static func parseGitHubReleaseJSON(_ data: Data) throws -> ReleaseInfo {
        let decoder = JSONDecoder()
        let payload: GitHubReleasePayload
        do {
            payload = try decoder.decode(GitHubReleasePayload.self, from: data)
        } catch {
            throw UpdateCheckerError.invalidPayload
        }

        guard payload.draft != true, payload.prerelease != true,
              payload.tag_name.wholeMatch(of: /[vV]?[0-9]+(?:\.[0-9]+){0,2}/) != nil,
              let version = AppVersion(parsing: payload.tag_name) else {
            throw UpdateCheckerError.invalidVersion(payload.tag_name)
        }
        guard let htmlURL = URL(string: payload.html_url),
              let scheme = htmlURL.scheme?.lowercased(),
              scheme == "https" else {
            throw UpdateCheckerError.invalidPayload
        }

        var dmgURL: URL? = nil
        var zipURL: URL? = nil
        var zipDigest: String?
        let expected = "NVControl-\(payload.tag_name)-macos-x86_64.zip"
        for asset in payload.assets ?? [] {
            let lower = asset.name.lowercased()
            guard let url = URL(string: asset.browser_download_url),
                  url.scheme?.lowercased() == "https" else {
                continue
            }
            if lower.hasSuffix(".dmg"), dmgURL == nil {
                dmgURL = url
            } else if lower.hasSuffix(".zip"), zipURL == nil || asset.name == expected {
                zipURL = url
                zipDigest = asset.digest
            }
        }

        return ReleaseInfo(
            tagName: payload.tag_name,
            version: version,
            title: (payload.name?.isEmpty == false ? payload.name! : payload.tag_name),
            notes: payload.body ?? "",
            htmlURL: htmlURL,
            dmgDownloadURL: dmgURL,
            zipDownloadURL: zipURL,
            publishedAt: payload.published_at,
            zipDigest: zipDigest
        )
    }

    public static func checkLatestRelease(
        repo: String = defaultRepo,
        currentVersion: AppVersion? = nil,
        timeoutSeconds: TimeInterval = 6.0
    ) async -> UpdateCheckResult {
        let current = currentVersion ?? currentBundleVersion()
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else {
            return .failed("Invalid repository URL.")
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutSeconds)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("NVControl/\(current.description)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return .failed(UpdateCheckerError.httpStatus(http.statusCode).localizedDescription)
            }
            let release = try parseGitHubReleaseJSON(data)
            if release.version > current {
                return .updateAvailable(current: current, release: release)
            } else {
                return .upToDate(current: current, latest: release.version)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

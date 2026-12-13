import CryptoKit
import Darwin
import Foundation
import Security

public enum AppUpdateError: Error, Equatable {
    case unavailable, readOnly, download, integrity, invalidApp, restart
    case recoveryNeeded(URL)
}

/// GitHub supplies the digest through the release API, independently of the ZIP download.
/// The project's current ad hoc signature verifies bundle integrity, not publisher identity.
public enum AppUpdater {
    static let identifier = "io.github.geekaudio.NVControl"
    static let executable = "Contents/MacOS/NVControl"

    struct Package {
        let url: URL
        let sha256: String
        let version: AppVersion

        init(_ release: ReleaseInfo, current: AppVersion) throws {
            let tag = release.tagName
            let base = "https://github.com/\(UpdateChecker.defaultRepo)/releases"
            guard release.version > current,
                  tag.wholeMatch(of: /v[0-9]+(?:\.[0-9]+){0,2}/) != nil,
                  AppVersion(parsing: tag) == release.version,
                  release.htmlURL.absoluteString == "\(base)/tag/\(tag)",
                  let url = release.zipDownloadURL,
                  url.absoluteString == "\(base)/download/\(tag)/NVControl-\(tag)-macos-x86_64.zip",
                  let digest = release.zipDigest,
                  digest.wholeMatch(of: /sha256:[a-fA-F0-9]{64}/) != nil else {
                throw AppUpdateError.unavailable
            }
            self.url = url
            version = release.version
            sha256 = String(digest.dropFirst(7)).lowercased()
        }

        func verify(_ archive: URL) throws {
            let handle = try FileHandle(forReadingFrom: archive)
            defer { try? handle.close() }
            var hasher = SHA256()
            while let chunk = try handle.read(upToCount: 256 * 1024), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
            guard hasher.finalize().map({ String(format: "%02x", $0) }).joined() == sha256 else {
                throw AppUpdateError.integrity
            }
        }
    }

    public static func install(_ release: ReleaseInfo, restart: @MainActor @Sendable () async throws -> Void) async throws {
        let current = UpdateChecker.currentBundleVersion()
        let package = try Package(release, current: current)
        let destination = Bundle.main.bundleURL
        guard Bundle.main.bundleIdentifier == identifier, destination.pathExtension == "app",
              Bundle.main.executableURL?.path == destination.appendingPathComponent(executable).path,
              FileManager.default.isWritableFile(atPath: destination.deletingLastPathComponent().path) else {
            throw AppUpdateError.readOnly
        }

        var request = URLRequest(url: package.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("NVControl/\(current.description)", forHTTPHeaderField: "User-Agent")
        let (archive, response) = try await URLSession.shared.download(for: request)
        defer { try? FileManager.default.removeItem(at: archive) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https", let host = http.url?.host,
              ["github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(host) else {
            throw AppUpdateError.download
        }
        try await installArchive(archive, package: package,
                                 destination: destination, current: current, restart: restart)
    }

    static func installArchive(_ archive: URL, package: Package,
                               destination: URL, current: AppVersion,
                               restart: @MainActor @Sendable () async throws -> Void) async throws {
        guard package.version > current else { throw AppUpdateError.unavailable }
        try package.verify(archive)
        let fm = FileManager.default
        // Private, unique directory on the app's volume so the two bundles can be exchanged atomically.
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                              appropriateFor: destination, create: true)
        var preserveBackup = false
        defer { if !preserveBackup { try? fm.removeItem(at: work) } }
        let candidate = work.appendingPathComponent("NVControl.app", isDirectory: true)
        let extraction = await SystemAccess.runProcess(
            executable: "/usr/bin/ditto", arguments: ["-x", "-k", archive.path, work.path], timeoutSeconds: 45
        )
        guard extraction.exitCode == 0 else { throw AppUpdateError.integrity }
        try validateBundle(candidate, version: package.version)
        try validateBundle(destination, version: current)
        let team = try signingTeam(destination)
        let replacementTeam = try signingTeam(candidate)
        if let team, replacementTeam != team { throw AppUpdateError.invalidApp }
        try Task.checkCancellation()
        try exchange(destination, candidate)
        do {
            try await restart()
        } catch {
            do {
                try exchange(destination, candidate)
            } catch {
                preserveBackup = true
                throw AppUpdateError.recoveryNeeded(candidate)
            }
            throw AppUpdateError.restart
        }
    }

    static func validateBundle(_ app: URL, version: AppVersion) throws {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        let binary = app.appendingPathComponent(executable)
        for url in [app, app.appendingPathComponent("Contents"), binary.deletingLastPathComponent(), binary, plist] {
            guard try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
                throw AppUpdateError.invalidApp
            }
        }
        guard FileManager.default.isExecutableFile(atPath: binary.path),
              try binary.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
              let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == identifier,
              info["CFBundlePackageType"] as? String == "APPL",
              info["CFBundleExecutable"] as? String == "NVControl",
              let raw = info["CFBundleShortVersionString"] as? String,
              raw.wholeMatch(of: /[0-9]+(?:\.[0-9]+){0,2}/) != nil,
              AppVersion(parsing: raw) == version else { throw AppUpdateError.invalidApp }
    }

    private static func signingTeam(_ url: URL) throws -> String? {
        var code: SecStaticCode?
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode | kSecCSCheckAllArchitectures)
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let properties = info as? [String: Any],
              properties[kSecCodeInfoIdentifier as String] as? String == identifier else {
            throw AppUpdateError.invalidApp
        }
        return properties[kSecCodeInfoTeamIdentifier as String] as? String
    }

    private static func exchange(_ first: URL, _ second: URL) throws {
        let status = first.withUnsafeFileSystemRepresentation { a in
            second.withUnsafeFileSystemRepresentation { b -> Int32 in
                guard let a, let b else { return -1 }
                return renamex_np(a, b, UInt32(RENAME_SWAP))
            }
        }
        guard status == 0 else { throw AppUpdateError.readOnly }
    }
}

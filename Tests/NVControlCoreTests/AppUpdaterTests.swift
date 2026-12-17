import CryptoKit
import XCTest
@testable import NVControlCore

final class AppUpdaterTests: XCTestCase {
    private static let root = "https://github.com/GeekAudio/NVControl/releases"
    private static let old = AppVersion(major: 2)
    private static let new = AppVersion(major: 2, minor: 1)

    private func release(tag: String = "v2.1", repo: String = root,
                         hash: String = String(repeating: "a", count: 64),
                         prerelease: Bool = false) throws -> ReleaseInfo {
        let name = "NVControl-\(tag)-macos-x86_64.zip"
        let json = """
        {"tag_name":"\(tag)", "prerelease":\(prerelease), "html_url":"\(repo)/tag/\(tag)",
         "assets":[{"name":"extra.zip","browser_download_url":"https://example.com/extra.zip"},
                   {"name":"\(name)", "browser_download_url":"\(repo)/download/\(tag)/\(name)",
                    "digest":"sha256:\(hash)"}]}
        """
        return try UpdateChecker.parseGitHubReleaseJSON(Data(json.utf8))
    }

    func testRequireNewerStableOfficialBuildWithHash() throws {
        let info = try release()
        XCTAssertEqual(try AppUpdater.Package(info, current: Self.old).url, info.zipDownloadURL)
        XCTAssertThrowsError(try AppUpdater.Package(info, current: Self.new))
        XCTAssertThrowsError(try AppUpdater.Package(release(tag: "v1.8"), current: Self.old))
        XCTAssertThrowsError(try AppUpdater.Package(release(repo: "https://github.com/xnpty/NVControl/releases"), current: Self.old))
        XCTAssertThrowsError(try AppUpdater.Package(release(hash: ""), current: Self.old))
        XCTAssertThrowsError(try AppUpdater.Package(release(hash: String(repeating: "g", count: 64)), current: Self.old))
        XCTAssertThrowsError(try release(prerelease: true))
        for tag in ["v2..1", "2.1.", ".2", "2.1-beta", "v+9", "v2/1"] {
            XCTAssertThrowsError(try release(tag: tag))
        }
    }

    func testBadDigestStopsBeforeExtraction() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("damaged".utf8).write(to: url)
        let package = try AppUpdater.Package(release(), current: Self.old)
        XCTAssertThrowsError(try package.verify(url)) { XCTAssertEqual($0 as? AppUpdateError, .integrity) }
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func makeBundle(in directory: URL, version: String, identifier: String = "io.github.geekaudio.NVControl") throws -> URL {
        let app = directory.appendingPathComponent("NVControl.app", isDirectory: true)
        let binary = app.appendingPathComponent("Contents/MacOS/NVControl")
        try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: binary)
        let info = ["CFBundleIdentifier": identifier, "CFBundleExecutable": "NVControl",
                    "CFBundleShortVersionString": version, "CFBundlePackageType": "APPL"]
        try PropertyListEncoder().encode(info).write(to: app.appendingPathComponent("Contents/Info.plist"))
        try run("/usr/bin/codesign", ["--force", "--sign", "-", "--timestamp=none", app.path])
        return app
    }

    private func run(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    func testLocalInstallerCopiesCleanBundleAndPreservesQuarantine() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let installed = try makeBundle(in: root, version: "2.0")
        let source = try makeBundle(in: root.appendingPathComponent("user's copy"), version: "2.1")
        let finderInfo = "0000000000000000200000000000000000000000000000000000000000000000"
        try run("/usr/bin/xattr", ["-wx", "com.apple.FinderInfo", finderInfo, source.path])
        try run("/usr/bin/xattr", ["-w", "com.apple.quarantine", "0081;66666666;NVControlTest;", source.path])
        let script = SystemAccess.bundleInstallScript(source: source, destination: installed)
        let result = await SystemAccess.runProcess(executable: "/bin/bash", arguments: ["-c", script])
        XCTAssertEqual(result.exitCode, 0, result.stderr)
        try AppUpdater.validateBundle(installed, version: Self.new)
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", installed.path])
        let attributes = await SystemAccess.runProcess(executable: "/usr/bin/xattr", arguments: [installed.path])
        XCTAssertTrue(attributes.stdout.contains("com.apple.quarantine"))
        XCTAssertFalse(attributes.stdout.contains("com.apple.FinderInfo"))
        let sourceAttrs = await SystemAccess.runProcess(executable: "/usr/bin/xattr", arguments: [source.path])
        XCTAssertTrue(sourceAttrs.stdout.contains("com.apple.FinderInfo"))
    }

    func testLocalInstallerRejectsWrongIdentityBeforeReplacingCurrentApp() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let installed = try makeBundle(in: root, version: "2.0")
        let wrong = try makeBundle(in: root.appendingPathComponent("source"), version: "2.1", identifier: "test.other")
        let script = SystemAccess.bundleInstallScript(source: wrong, destination: installed)
        let result = await SystemAccess.runProcess(executable: "/bin/bash", arguments: ["-c", script])
        XCTAssertNotEqual(result.exitCode, 0)
        XCTAssertNotEqual(result.exitCode, 77)
        try AppUpdater.validateBundle(installed, version: Self.old)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix(".nvcontrol.") })
    }

    func testWrongBundleAndVersionRejected() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let wrong = try makeBundle(in: root, version: "2.1", identifier: "io.github.xnpty.NVControl")
        XCTAssertThrowsError(try AppUpdater.validateBundle(wrong, version: Self.new))
        let unchanged = try makeBundle(in: root.appendingPathComponent("older"), version: "2.0")
        XCTAssertThrowsError(try AppUpdater.validateBundle(unchanged, version: Self.new))
    }

    func testAlteredExecutableCannotReplaceAppEvenWithCorrectArchiveHash() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let installed = try makeBundle(in: root, version: "2.0")
        let next = try makeBundle(in: root.appendingPathComponent("source"), version: "2.1")
        let file = try FileHandle(forWritingTo: next.appendingPathComponent(AppUpdater.executable))
        try file.seek(toOffset: 8192)
        try file.write(contentsOf: Data(repeating: 0x41, count: 512))
        try file.close()
        let archive = root.appendingPathComponent("test.zip")
        try run("/usr/bin/ditto", ["-c", "-k", "--keepParent", next.path, archive.path])
        let hash = SHA256.hash(data: try Data(contentsOf: archive)).map { String(format: "%02x", $0) }.joined()
        let package = try AppUpdater.Package(release(hash: hash), current: Self.old)
        do {
            try await AppUpdater.installArchive(archive, package: package, destination: installed, current: Self.old) {
                XCTFail("A modified executable must not launch.")
            }
            XCTFail("Expected invalid signature.")
        } catch {
            XCTAssertEqual(error as? AppUpdateError, .invalidApp)
        }
        try AppUpdater.validateBundle(installed, version: Self.old)
    }

    func testAtomicActivationAndRollback() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let installed = try makeBundle(in: root, version: "2.0")
        let next = try makeBundle(in: root.appendingPathComponent("source"), version: "2.1")
        let archive = root.appendingPathComponent("test.zip")
        try run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", next.path, archive.path])
        let hash = SHA256.hash(data: try Data(contentsOf: archive)).map { String(format: "%02x", $0) }.joined()
        let package = try AppUpdater.Package(release(hash: hash), current: Self.old)
        do {
            try await AppUpdater.installArchive(archive, package: package, destination: installed, current: Self.old) {
                XCTAssertNoThrow(try AppUpdater.validateBundle(installed, version: AppUpdaterTests.new))
                throw AppUpdateError.restart
            }
            XCTFail("Restart failure should restore the previous bundle.")
        } catch {
            XCTAssertEqual(error as? AppUpdateError, .restart, "\(error)")
        }
        try AppUpdater.validateBundle(installed, version: Self.old)
        try await AppUpdater.installArchive(archive, package: package, destination: installed, current: Self.old) {
            try AppUpdater.validateBundle(installed, version: AppUpdaterTests.new)
        }
        try AppUpdater.validateBundle(installed, version: Self.new)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".app") }, ["NVControl.app"])
    }
}

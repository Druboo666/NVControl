import XCTest
@testable import NVControlCore

final class DriverSettingsTests: XCTestCase {
    private let key = "NVMTL_GAME_GPU_PRIORITY"
    private let id = "game-priority"

    private func snapshot(_ text: String?, boot: String? = "") -> DriverSettings {
        DriverSettings(conf: text, bootArgs: boot, keys: [key, "nvfbhdr"], gpu: GpuHardwareInfo())
    }

    func testFreshInstallAndDifferentMachinesUseTheirOwnFiles() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func detect(_ machine: String) -> DriverSettings {
            DriverSettings.inspect(gpu: GpuHardwareInfo(), bootArgs: "", root: root.appendingPathComponent(machine).path)
        }
        func install(_ machine: String, version: String, setting: String, value: String) throws {
            let base = root.appendingPathComponent(machine)
            let files = [
                SystemAccess.versionPath: version + "\n",
                DriverCatalog.confPath: "\(setting)=\(value)\n",
                "/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver": setting + "\0"
            ]
            for (path, contents) in files {
                let url = base.appendingPathComponent(path)
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try contents.write(to: url, atomically: true, encoding: .utf8)
            }
        }
        let missing = detect("A")
        XCTAssertFalse(missing.metalInstalled)
        XCTAssertTrue(missing.supportedIDs.isEmpty)
        try install("A", version: "3.4", setting: key, value: "0")
        XCTAssertTrue(missing.installationChanged())
        let a = detect("A")
        XCTAssertTrue(a.metalInstalled)
        XCTAssertFalse(a.installationChanged())
        XCTAssertEqual(a.version, "3.4")
        XCTAssertEqual(a.configured[id], "0")
        XCTAssertEqual(a.supportedIDs, [id])
        try install("B", version: "3.3", setting: "NVMTL_NVENCVT", value: "1")
        let b = detect("B")
        XCTAssertEqual(b.version, "3.3")
        XCTAssertEqual(b.configured["nvencvt"], "1")
        XCTAssertNil(b.configured[id])
        XCTAssertEqual(b.supportedIDs, ["nvencvt"])
        try fm.removeItem(at: root.appendingPathComponent("A"))
        XCTAssertTrue(a.installationChanged())
        XCTAssertFalse(detect("A").metalInstalled)
        XCTAssertFalse(b.installationChanged())
    }

    func testOverridesRoundTripWithoutChangingShippedValue() throws {
        let original = "\(key)=1\nOTHER=keep\n"
        let current = snapshot(original)
        XCTAssertNil(current.overrides[id])
        XCTAssertEqual(current.configured[id], "1")
        let off = try ConfigEngine.buildPlan(desiredValues: [id: "0"], currentConfText: original, currentBootArgs: "")
        let saved = try XCTUnwrap(off.newConfText)
        let changed = snapshot(saved)
        XCTAssertTrue(changed.verifies(off))
        XCTAssertFalse(current.verifies(off))
        XCTAssertEqual(changed.configured[id], "0")
        XCTAssertEqual(changed.inherited[id], "1")
        let reset = try ConfigEngine.buildPlan(desiredValues: [id: nil], currentConfText: saved, currentBootArgs: "")
        let restored = snapshot(reset.newConfText)
        XCTAssertTrue(restored.verifies(reset))
        XCTAssertNil(restored.overrides[id])
        XCTAssertEqual(restored.configured[id], "1")
        XCTAssertTrue(try XCTUnwrap(restored.conf).contains("OTHER=keep"))
    }

    func testFinalAssignmentWinsAndShadowedWritesFailVerification() throws {
        let original = "\(DriverCatalog.blockStart)\n \(key) = 1\n\(DriverCatalog.blockEnd)\n\(key)=1\n"
        let plan = try ConfigEngine.buildPlan(desiredValues: [id: "0"], currentConfText: original, currentBootArgs: "")
        let readback = snapshot(plan.newConfText)
        XCTAssertEqual(readback.overrides[id], "0")
        XCTAssertEqual(readback.configured[id], "1")
        XCTAssertFalse(readback.verifies(plan))
    }

    func testUnreadableAndChangedSourcesBlockWrites() throws {
        let conf = snapshot("")
        let plan = try ConfigEngine.buildPlan(desiredValues: [id: "1"], currentConfText: "", currentBootArgs: "")
        XCTAssertTrue(conf.stillMatches(snapshot("", boot: nil), for: plan))
        XCTAssertFalse(conf.stillMatches(snapshot(nil), for: plan))
        XCTAssertFalse(conf.stillMatches(snapshot("OTHER=changed"), for: plan))
        XCTAssertFalse(snapshot(nil).permits(plan))
        let boot = try ConfigEngine.buildPlan(desiredValues: ["hdr": "1"], currentConfText: "", currentBootArgs: "")
        XCTAssertFalse(snapshot("", boot: nil).permits(boot))
        XCTAssertFalse(conf.stillMatches(snapshot("", boot: "other=1"), for: boot))
        XCTAssertTrue(snapshot(nil, boot: "nvfbhdr=1").verifies(boot))
    }

    func testKeysMustMatchCompleteDriverOptions() {
        let bytes = Data("XNVMTL_FPS_LIMIT\0NVMTL_DLSS_FG\0nvfbhdr=1\0NVMTL_GAME_GPU_PRIORITY\0".utf8)
        let keys = DriverSettings.recognizedKeys(in: bytes, candidates: ["NVMTL_FPS_LIMIT", "NVMTL_DLSS", "nvfbhdr", key])
        XCTAssertEqual(keys, ["nvfbhdr", key])
        XCTAssertFalse(snapshot("").supportedIDs.contains("fps-limit"))
    }

    func testFeatureRequiresDriverAndHardware() {
        var gpu = GpuHardwareInfo()
        gpu.metalDetected = true
        gpu.architecture = .ada
        gpu.dlssInstalled = true
        func canUseFrameGen() -> Bool {
            DriverSettings(conf: "", bootArgs: nil, keys: ["NVMTL_DLSS_FG"], gpu: gpu).supportedIDs.contains("dlss-fg")
        }
        XCTAssertFalse(canUseFrameGen())
        gpu.dlssHasFrameGen = true
        XCTAssertTrue(canUseFrameGen())
        gpu.architecture = .turing
        XCTAssertFalse(canUseFrameGen())
    }

    func testUnrelatedDriverValuesPassThroughUnchanged() throws {
        let text = "\(DriverCatalog.blockStart)\nNVMTL_NVENCVT=CustomPlayer\n\(DriverCatalog.blockEnd)"
        let plan = try ConfigEngine.buildPlan(desiredValues: ["nvencvt": "CustomPlayer", id: "0"],
                                              currentConfText: text, currentBootArgs: "")
        XCTAssertEqual(plan.changes.map(\.id), [id])
        XCTAssertTrue(try XCTUnwrap(plan.newConfText).contains("NVMTL_NVENCVT=CustomPlayer"))
    }
}

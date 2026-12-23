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

    func testBoostRefusesMaskedAssignmentsBeforeSaving() throws {
        let boost = "NVRM_610_BOOST"
        let block = "\(DriverCatalog.blockStart)\n\(boost)=0\n\(DriverCatalog.blockEnd)\n"
        func inspect(_ text: String) -> DriverSettings {
            DriverSettings(conf: text, bootArgs: "", keys: [boost, key], gpu: GpuHardwareInfo())
        }
        let masked = block + "  \(boost) = apps\n"
        let driver = inspect(masked)
        XCTAssertEqual(driver.configured["gpu-boost"], "apps")
        XCTAssertFalse(driver.supportedIDs.contains("gpu-boost"))
        XCTAssertTrue(driver.supportedIDs.contains(id))
        let plan = try ConfigEngine.buildPlan(desiredValues: ["gpu-boost": "hold"], currentConfText: masked, currentBootArgs: "")
        XCTAssertFalse(driver.permits(plan))
        XCTAssertFalse(driver.stillMatches(driver, for: plan))
        XCTAssertTrue(inspect("\(boost)=apps\n" + block + "# \(boost)=0\n").supportedIDs.contains("gpu-boost"))
        XCTAssertTrue(inspect("").supportedIDs.contains("gpu-boost"))
        XCTAssertFalse(inspect(block + block).supportedIDs.contains("gpu-boost"))
        XCTAssertFalse(inspect(DriverCatalog.blockStart).supportedIDs.contains("gpu-boost"))
    }

    func testDynamicEncodeBoostRequiresMatchingMetalCapabilityAndGPU() throws {
        let id = "nvenc-dynamic-boost"
        let key = DriverSettings.dynamicEncodeKey
        let marker = DriverSettings.dynamicEncodeMarker
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        var ampere = GpuHardwareInfo()
        ampere.architecture = .ampere
        ampere.name = "NVIDIA GeForce RTX 3080 (NVMTL over NVIDIA GeForce RTX 3080 (NVK GA102-A))"
        ampere.nvrmRegistryID = 101
        func write(_ path: String, _ text: String, to base: URL) throws {
            let url = base.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        func inspect(metal: [String], nvk: [String] = [], companion: [String]? = nil, config: String, gpu: GpuHardwareInfo) throws -> DriverSettings {
            let base = root.appendingPathComponent(UUID().uuidString)
            try write(DriverSettings.metal, metal.joined(separator: "\0") + "\0", to: base)
            try write(DriverSettings.nvk, nvk.joined(separator: "\0") + "\0", to: base)
            if let companion {
                try write(DriverSettings.dynamicEncodeCompanion, companion.joined(separator: "\0") + "\0", to: base)
            }
            try write(DriverCatalog.confPath, config, to: base)
            return DriverSettings.inspect(gpu: gpu, bootArgs: "", root: base.path)
        }
        let original = "NVRM_610_BOOST=0\n"
        let plan = try ConfigEngine.buildPlan(desiredValues: [id: "1"], currentConfText: original, currentBootArgs: "")
        let old = try inspect(metal: [], config: original + "\(key)=1\n", gpu: ampere)
        XCTAssertFalse(old.supportedIDs.contains(id))
        XCTAssertFalse(old.permits(plan))
        XCTAssertFalse(try inspect(metal: [key], config: original, gpu: ampere).supportedIDs.contains(id))
        XCTAssertFalse(try inspect(metal: [], nvk: [key, marker], config: original, gpu: ampere).supportedIDs.contains(id))
        XCTAssertFalse(try inspect(metal: [key, marker], companion: [marker], config: original, gpu: GpuHardwareInfo()).supportedIDs.contains(id))
        var otherAmpere = ampere
        otherAmpere.name = "NVIDIA GeForce RTX 3070 (NVK GA104-A)"
        XCTAssertFalse(try inspect(metal: [key, marker], companion: [marker], config: original, gpu: otherAmpere).supportedIDs.contains(id))
        var ada = ampere
        ada.architecture = .ada
        XCTAssertFalse(try inspect(metal: [key, marker], companion: [marker], config: original, gpu: ada).supportedIDs.contains(id))
        XCTAssertFalse(try inspect(metal: [key, marker], config: original, gpu: ampere).supportedIDs.contains(id))
        XCTAssertFalse(try inspect(metal: [key, marker], companion: [key], config: original, gpu: ampere).supportedIDs.contains(id))
        let enabled = try inspect(metal: [key, marker], companion: [marker], config: original, gpu: ampere)
        XCTAssertTrue(enabled.supportedIDs.contains(id))
        XCTAssertTrue(enabled.permits(plan))
        var turing = ampere
        turing.architecture = .turing
        turing.name = "NVIDIA GeForce RTX 2080 (NVMTL over NVIDIA GeForce RTX 2080 (NVK TU104-A))"
        let tu104 = DriverSettings.dynamicEncodeTU104
        XCTAssertFalse(try inspect(metal: [key, marker], companion: [marker], config: original, gpu: turing).supportedIDs.contains(id))
        XCTAssertFalse(try inspect(metal: [key, marker, tu104], config: original, gpu: turing).supportedIDs.contains(id))
        XCTAssertTrue(try inspect(metal: [key, marker, tu104], companion: [marker], config: original, gpu: turing).permits(plan))
        turing.name = "NVIDIA GeForce RTX 2070 (NVK TU106-A)"
        XCTAssertFalse(try inspect(metal: [key, marker, tu104], companion: [marker], config: original, gpu: turing).supportedIDs.contains(id))
        let applied = try XCTUnwrap(plan.newConfText)
        XCTAssertEqual(ConfigEngine.confGetAny(from: applied, key: "NVRM_610_BOOST"), "0")
        XCTAssertTrue(try inspect(metal: [key, marker], companion: [marker], config: applied, gpu: ampere).verifies(plan))
        XCTAssertFalse(try inspect(metal: [key, marker], companion: [marker], config: applied + "\(key)=0\n", gpu: ampere).permits(plan))
        for graphics in ["hold", "1", ""] {
            let config = graphics.isEmpty ? "" : "NVRM_610_BOOST=\(graphics)\n"
            let caps = [key, marker, "NVRM_610_BOOST"]
            let driver = try inspect(metal: caps, companion: [marker], config: config, gpu: ampere)
            let unsafe = try ConfigEngine.buildPlan(desiredValues: [id: "1"], currentConfText: config, currentBootArgs: "")
            XCTAssertFalse(driver.permits(unsafe))
            let safe = try ConfigEngine.buildPlan(desiredValues: [id: "1", "gpu-boost": "0"], currentConfText: config, currentBootArgs: "")
            XCTAssertTrue(driver.permits(safe))
        }
    }

    func testGPUBoostRequiresEvidenceFromDriverBinary() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let boost = "NVRM_610_BOOST"
        let modern = ["NVRM_610_%s", "BOOST", "WindowServer", "nvrm: PERF_BOOST %s\n",
                      "nvrm: PERF_BOOST flags 0x%x INFINITE rc 0x%x\n",
                      "nvrm: PERF_BOOST lease refused (rc 0x%x), not asking again\n"]
        func write(_ path: String, _ data: String, at base: URL) throws {
            let file = base.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(data.utf8).write(to: file)
        }
        func probe(_ metal: [String]?, _ nvk: [String]?, _ config: String?) throws -> DriverSettings {
            let base = root.appendingPathComponent(UUID().uuidString)
            if let metal { try write(DriverSettings.metal, metal.joined(separator: "\0") + "\0", at: base) }
            if let nvk { try write(DriverSettings.nvk, nvk.joined(separator: "\0") + "\0", at: base) }
            if let config { try write(DriverCatalog.confPath, config, at: base) }
            return DriverSettings.inspect(gpu: GpuHardwareInfo(), bootArgs: "", root: base.path)
        }
        let id = "gpu-boost"
        let config = "\(boost)=apps\n"
        let supported = try probe([], modern, config)
        XCTAssertTrue(supported.supportedIDs.contains(id))
        XCTAssertEqual(supported.configured[id], "apps")
        XCTAssertTrue(try probe([], [boost], config).supportedIDs.contains(id))
        XCTAssertTrue(try probe([boost], nil, config).supportedIDs.contains(id))
        let configOnly = try probe([], nil, config)
        XCTAssertFalse(configOnly.supportedIDs.contains(id))
        XCTAssertEqual(configOnly.configured[id], "apps")
        XCTAssertFalse(try probe([], Array(modern.prefix(2)), config).supportedIDs.contains(id))
        XCTAssertFalse(try probe(modern, [], config).supportedIDs.contains(id))
        XCTAssertFalse(try probe(nil, modern, config).supportedIDs.contains(id))
        XCTAssertFalse(try probe([], modern, nil).supportedIDs.contains(id))
        XCTAssertFalse(try probe([], modern.map { "prefix:" + $0 }, config).supportedIDs.contains(id))
        XCTAssertFalse(try probe([], modern.map { $0.trimmingCharacters(in: .newlines) }, config).supportedIDs.contains(id))
        for marker in modern {
            let unconfirmed = modern.map { $0 == marker ? $0 + "=impostor" : $0 }
            XCTAssertFalse(try probe([], unconfirmed, config).supportedIDs.contains(id), marker)
        }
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

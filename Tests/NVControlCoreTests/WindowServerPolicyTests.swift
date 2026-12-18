import XCTest
@testable import NVControlCore

final class WindowServerPolicyTests: XCTestCase {
    private let start = DriverCatalog.blockStart
    private let end = DriverCatalog.blockEnd
    private let fence = NVKFenceDiagnostics.key
    private let batch = VTDPolicy.readyBatch.rawValue
    private let peer = VTDPolicy.peer.rawValue
    private let sweep = VTDPolicy.sweep.rawValue

    private var gpu: GpuHardwareInfo {
        var device = GpuHardwareInfo()
        device.nvrmRegistryID = 42
        return device
    }

    private func settings(_ conf: String?, matched: Bool = true, desktop: Set<String> = DriverCatalog.desktopTroubleshootingKeys) -> DriverSettings {
        DriverSettings(conf: conf, bootArgs: nil,
                       keys: Set(VTDPolicy.allCases.map(\.rawValue) + ["dual-pool-ring", "applevtd", DriverSettings.reservedTail]).union(desktop),
                       gpu: matched ? gpu : GpuHardwareInfo(), metalInstalled: true,
                       nvkFenceSupported: true, nvkAppleVTD: true)
    }

    private func plan(_ values: [String: String?], _ text: String) throws -> ApplyPlan {
        try ConfigEngine.buildPlan(desiredValues: values, currentConfText: text, currentBootArgs: "-v")
    }

    func testAllPolicyModesUseTheReviewedUserBlockOnly() throws {
        let initial = "# vendor\n\(start)\nNVMTL_CUSTOM=untouched\n\(end)\n"
        let policies = DriverCatalog.windowServer
        XCTAssertEqual(policies.count, 11)
        XCTAssertEqual(Set(policies.map(\.id)), Set(VTDPolicy.allCases.map(\.rawValue) + [fence, DriverSettings.reservedTail]).union(DriverCatalog.desktopTroubleshootingKeys))
        for descriptor in policies {
            let id = descriptor.id
            XCTAssertEqual(DriverCatalog.byId[id], descriptor)
            XCTAssertEqual(descriptor.storage, .confUserBlock)
            XCTAssertEqual(descriptor.effect, .relogin)
            let modes = DriverCatalog.desktopTroubleshootingKeys.contains(id) ? ["0", "WindowServer"] :
                id == sweep ? ["0", "1"] : id == fence ? ["0", "applevtd", "WindowServer"] : ["0", "applevtd"]
            for mode in modes {
                let staged = try plan([id: mode], initial)
                XCTAssertTrue(settings(initial).permits(staged), id)
                XCTAssertEqual(staged.changes.map(\.newValue), [mode])
                XCTAssertTrue(staged.needsRelogin)
                XCTAssertFalse(staged.needsReboot)
                XCTAssertNil(staged.newBootArgs)
                let written = try XCTUnwrap(staged.newConfText)
                XCTAssertTrue(written.contains("\(id)=\(mode)\n\(end)"))
                XCTAssertTrue(settings(written).verifies(staged))
                XCTAssertTrue(try plan([id: mode], written).isEmpty)
                let reset = try plan([id: nil], written)
                XCTAssertEqual(reset.newConfText, initial)
                XCTAssertTrue(settings(initial).verifies(reset))
            }
            XCTAssertThrowsError(try plan([id: "applevtd\nNVMTL_UNKNOWN=1"], initial))
            XCTAssertThrowsError(try plan([id: id == sweep ? "applevtd" : "1"], initial))
        }
    }

    func testStutterControlsStayIndependentOfAppleVTDAndPreserveDriverDefaults() throws {
        let ready = DriverCatalog.readySubmitKey
        let single = DriverCatalog.singleSurfaceKey
        let stock = "\(ready)=WindowServer\n\(single)=WindowServer\n\(sweep)=1\n\(start)\nNVMTL_CUSTOM=keep\n\(end)\n"
        XCTAssertEqual(DriverCatalog.stutterControls.map(\.id), [ready, single, sweep])
        let driver = settings(stock)
        XCTAssertTrue(Set([ready, single, sweep]).isDisjoint(with: driver.groupIDs))
        XCTAssertFalse(settings(stock, desktop: [single]).supportedIDs.contains(ready))
        XCTAssertFalse(settings(stock + "\(ready)=WindowServer\n").supportedIDs.contains(ready))
        let automatic = driver.vtdOverrides(automatic: true)
        XCTAssertTrue(Set([ready, single, sweep]).isDisjoint(with: automatic.keys))
        for key in [ready, single, sweep] {
            let on = try XCTUnwrap(DriverCatalog.troubleshootingEnabledValue(for: key))
            XCTAssertEqual(on, key == sweep ? "1" : "WindowServer")
            let enabled = try plan([key: on], stock)
            XCTAssertEqual(enabled.changes.map(\.id), [key])
            XCTAssertEqual(settings(enabled.newConfText).overrides[key], on)
            XCTAssertTrue(enabled.needsRelogin)
            XCTAssertFalse(enabled.needsReboot)
            XCTAssertNil(enabled.newBootArgs)
            let off = try plan([key: "0"], stock)
            let changed = try XCTUnwrap(off.newConfText)
            XCTAssertEqual(off.changes.map(\.id), [key])
            let updated = settings(changed)
            XCTAssertEqual(updated.configured[key], "0")
            XCTAssertEqual(updated.inherited[key], driver.configured[key])
            for other in [ready, single, sweep] where other != key {
                XCTAssertEqual(updated.configured[other], driver.configured[other])
                XCTAssertNil(updated.overrides[other])
            }
            XCTAssertEqual(try plan([key: nil], changed).newConfText, stock)
            let empty = ConfigEngine.confSetUserBlock(in: stock, key: key, value: "")
            XCTAssertEqual(settings(empty).overrides[key], "")
            XCTAssertEqual(try plan([key: nil], empty).newConfText, stock)
        }
    }

    func testOffAndInheritedAreDifferentAndExistingOverridesSurviveUnrelatedEdits() throws {
        let source = "\(batch)=applevtd\n\(start)\n\(fence)=RendererX\nNVMTL_OTHER=keep\n\(end)\n"
        let saved = settings(source)
        XCTAssertNil(saved.overrides[batch])
        XCTAssertEqual(saved.configured[batch], "applevtd")
        var draft = saved.overrides.mapValues(Optional.some)
        draft[batch] = "0"
        let staged = try plan(draft, source)
        let next = try XCTUnwrap(staged.newConfText)
        XCTAssertEqual(staged.changes.map(\.id), [batch])
        XCTAssertTrue(next.contains("\(fence)=RendererX"))
        XCTAssertEqual(settings(next).configured[batch], "0")
        XCTAssertEqual(settings(next).inherited[batch], "applevtd")
        XCTAssertEqual(try plan([batch:nil], next).newConfText, source)
        XCTAssertFalse(saved.stillMatches(settings(source + "# external\n"), for: staged))
        XCTAssertFalse(saved.verifies(staged))
        XCTAssertTrue(try plan([batch:nil], source).isEmpty)
        let profile = try ConfigEngine.exportProfileJSON(values: draft, gpuName: "Test")
        let imported = try ConfigEngine.importProfileJSON(profile)
        XCTAssertFalse(imported.keys.contains(batch))
        XCTAssertFalse(imported.keys.contains(fence))
    }

    func testPreviewDependenciesAreIndependentOfRecordedActivity() throws {
        let conf = """
        \(start)
        NVMTL_WS_IDLE_SUBMIT=WindowServer
        NVMTL_WS_READY_SUBMIT=WindowServer
        NVMTL_WS_INLINE_SCHEDULED=WindowServer
        \(batch)=applevtd
        \(peer)=applevtd
        \(fence)=applevtd
        \(sweep)=1
        NVMTL_P010_MAPPING_PROFILE=pool-ring
        \(end)
        """
        let before = settings(conf)
        let peerSetting = try XCTUnwrap(DriverCatalog.byId[peer])
        XCTAssertNil(peerSetting.windowServerBlocker(in: conf))
        let update = try plan([batch:"0", "event-wait":"0"], conf)
        let draft = try XCTUnwrap(update.newConfText)
        XCTAssertEqual(peerSetting.windowServerBlocker(in: draft), batch)
        XCTAssertEqual(DriverCatalog.byId[sweep]?.windowServerBlocker(in: draft), "NVMTL_P010_MAPPING_PROFILE")
        XCTAssertEqual(DriverCatalog.byId[fence]?.windowServerBlocker(in: draft), "NVRM_EVENT_WAIT")
        XCTAssertEqual(before.configured[batch], "applevtd")
        XCTAssertEqual(settings(draft).configured[peer], "applevtd")
        let off = try plan([fence:"0"], conf)
        let diagnostics = VTDDiagnostics(service:.detected, evidence:VTDEvidence(), driver:settings(off.newConfText))
        XCTAssertEqual(diagnostics.fence.condition, .off)
    }

    func testManualGlobalLinearModesAreRecognizedAndPreserved() throws {
        let raw = "\(start)\nNVMTL_P010_ASYNC=1\nNVMTL_P010_LINEAR_VRAM=1\nNVMTL_SURFIN_LINEAR_VRAM=1\n\(end)\n"
        let driver = settings(raw)
        let state = VTDDiagnostics(service: .absent, evidence: VTDEvidence(), driver: driver)
        for key in [VTDPolicy.p010, .surface] {
            XCTAssertTrue(key.isGlobalOverride("1"))
            XCTAssertEqual(state.policies.first { $0.key == key }?.condition, .match)
        }
        XCTAssertFalse(VTDPolicy.sweep.isGlobalOverride("1"))
        var draft = driver.overrides.mapValues(Optional.some)
        draft[batch] = "applevtd"
        let edited = try plan(draft, raw)
        XCTAssertEqual(edited.changes.map(\.id), [batch])
        XCTAssertTrue(try XCTUnwrap(edited.newConfText).contains("NVMTL_P010_LINEAR_VRAM=1\nNVMTL_SURFIN_LINEAR_VRAM=1\n"))
    }

    func testP010PreviewAndDiagnosticsRequireExactAsyncOptIn() throws {
        let base = "NVMTL_P010_MAPPING_PROFILE=dual-pool-ring\n"
        let p010 = VTDPolicy.p010.rawValue
        let values = [p010: "applevtd", sweep: "1", VTDPolicy.surface.rawValue: "applevtd"]
        for line in ["", "NVMTL_P010_ASYNC=0", "NVMTL_P010_ASYNC=01", "NVMTL_P010_ASYNC= 1",
                     "NVMTL_P010_ASYNC=1\nNVMTL_P010_ASYNC=off"] {
            let source = base + line + "\n"
            let staged = try plan(values, source)
            let draft = try XCTUnwrap(staged.newConfText)
            XCTAssertTrue(draft.hasPrefix(source))
            let state = VTDDiagnostics(service: .detected, evidence: VTDEvidence(observed: [.p010]), driver: settings(draft))
            for key in [VTDPolicy.p010, .sweep] {
                let row = try XCTUnwrap(state.policies.first { $0.key == key })
                XCTAssertEqual(row.condition, .mismatch, line)
                XCTAssertEqual(row.blockedBy, "NVMTL_P010_ASYNC")
                XCTAssertEqual(DriverCatalog.byId[key.rawValue]?.windowServerBlocker(in: draft), row.blockedBy)
                XCTAssertTrue(state.reportLines.contains { $0.contains(key.rawValue) && $0.contains("blockedBy=NVMTL_P010_ASYNC") })
            }
            XCTAssertEqual(state.policies.first { $0.key == .surface }?.condition, .match)
            XCTAssertEqual(state.policies.first { $0.key == .p010 }?.activity, .queued)
            XCTAssertEqual(staged.changes.count, 3)
            XCTAssertNil(staged.newBootArgs)
        }
    }

    func testCPUUploadBlocksImportWithoutRewritingSettings() throws {
        let source = """
        NVMTL_P010_ASYNC=0
        NVMTL_P010_MAPPING_PROFILE=dual-pool-ring
        \(start)
        NVMTL_P010_ASYNC=1
        NVMTL_SURFIN_UPLOAD=cpu
        NVMTL_P010_LINEAR_VRAM=1
        NVMTL_SURFIN_LINEAR_VRAM=applevtd
        NVMTL_P010_ACTIVE_SWEEP=1
        \(end)
        """
        let state = VTDDiagnostics(service: .detected, evidence: VTDEvidence(), driver: settings(source))
        let cleared = source + "\nNVMTL_SURFIN_UPLOAD=gpu"
        for key in [VTDPolicy.p010, .surface, .sweep] {
            let row = try XCTUnwrap(state.policies.first { $0.key == key })
            XCTAssertEqual(row.condition, .mismatch)
            XCTAssertEqual(row.blockedBy, "NVMTL_SURFIN_UPLOAD")
            let descriptor = try XCTUnwrap(DriverCatalog.byId[key.rawValue])
            XCTAssertEqual(descriptor.windowServerBlocker(in: source), row.blockedBy)
            XCTAssertNil(descriptor.windowServerBlocker(in: cleared))
            XCTAssertNil(descriptor.windowServerBlocker(in: source + "\n\(key.rawValue)=0"))
        }
        XCTAssertTrue(try plan(settings(source).overrides.mapValues(Optional.some), source).isEmpty)
        XCTAssertNil(VTDPolicy.sweep.blocker(in: cleared + "\nNVMTL_NO_BUFREUSE=1"))
        XCTAssertEqual(VTDPolicy.p010.blocker(in: cleared + "\nNVMTL_NO_BUFREUSE=1"), "NVMTL_NO_BUFREUSE")
    }

    func testOnlyMatchingDriverComponentsWithReadableConfigurationPermitEdits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ path: String, _ text: String) throws {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        func read() -> DriverSettings { DriverSettings.inspect(gpu: gpu, bootArgs: nil, root: root.path) }
        try write(DriverCatalog.confPath, "")
        try write(DriverSettings.metal, "\(batch)\0applevtd\0\(fence)\0\(sweep)\0")
        try write(DriverSettings.nvk, "\(peer)\0\(fence)\0")
        XCTAssertEqual(read().supportedIDs, [batch])
        try write(DriverSettings.nvk, "\(peer)\0\(fence)\0applevtd\0")
        XCTAssertEqual(read().supportedIDs, [batch, fence])
        let ready = DriverCatalog.readySubmitKey
        let single = DriverCatalog.singleSurfaceKey
        try write(DriverSettings.nvk, "\(fence)\0applevtd\0\(single)\0")
        try write(DriverSettings.metal, "\(batch)\0applevtd\0\(ready)\0\(sweep)\0dual-pool-ring\0")
        XCTAssertEqual(read().supportedIDs, [batch, fence, ready, sweep])
        try write(DriverSettings.metal, "\(batch)\0applevtd\0\(ready)\0\(single)\0\(sweep)\0dual-pool-ring\0")
        XCTAssertEqual(read().supportedIDs, [batch, fence, ready, single, sweep])
        let change = try plan([batch:"0"], "")
        XCTAssertFalse(settings(nil).permits(change))
        XCTAssertFalse(settings("", matched:false).permits(change))
        XCTAssertFalse(settings("\(start)\n").permits(change))
        XCTAssertFalse(settings("\(start)\n\(end)\n\(batch)=applevtd\n").permits(change))
        XCTAssertFalse(settings("\(fence)=WindowServer\n").supportedIDs.contains(fence))
    }
}

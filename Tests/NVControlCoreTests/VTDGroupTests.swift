import XCTest
@testable import NVControlCore

final class VTDGroupTests: XCTestCase {
    private let block = DriverCatalog.blockStart
    private let end = DriverCatalog.blockEnd
    private let common = "NVMTL_P010_ASYNC=1\nNVMTL_P010_MAPPING_PROFILE=dual-pool-ring\nNVMTL_WS_IDLE_SUBMIT=WindowServer\nNVMTL_WS_READY_SUBMIT=WindowServer\nNVMTL_WS_INLINE_SCHEDULED=WindowServer\nNVMTL_P010_ACTIVE_SWEEP=1\n"
    private var gpu: GpuHardwareInfo {
        var g = GpuHardwareInfo()
        g.nvrmRegistryID = 31
        return g
    }
    private func driver(_ text: String?, automatic: Bool = true, fence: Bool = true) -> DriverSettings {
        var keys = Set(DriverCatalog.windowServer.map(\.key)).union(["dual-pool-ring","applevtd"])
        if automatic { keys.insert(DriverSettings.vtdAutoMarker) }
        return DriverSettings(conf: text, bootArgs: nil, keys: keys, gpu: gpu, metalInstalled: true,
                              nvkFenceSupported: fence, nvkAppleVTD: fence)
    }

    func testLegacyAndAutomaticDefaultsDoNotConfuseFileAndRuntime() throws {
        let d = driver(common)
        XCTAssertEqual(d.groupIDs.count,8)
        XCTAssertEqual(d.vtdMode(in: common),.automatic)
        XCTAssertEqual(driver(common,automatic:false).vtdMode(in:common),.driverDefault)
        XCTAssertEqual(driver(nil).vtdMode(in:common),.unavailable)
        XCTAssertTrue(try ConfigEngine.buildPlan(desiredValues:d.vtdOverrides(automatic:true),currentConfText:common,currentBootArgs:"").isEmpty)
        for service in [AppleVTDService.detected,.absent,.unreadable] {
            let diag = VTDDiagnostics(service:service,evidence:VTDEvidence(),driver:d)
            let state: VTDDiagnostics.Condition = service == .detected ? .match : service == .absent ? .mismatch : .unknown
            for p in diag.policies where p.key != .sweep {
                XCTAssertEqual(p.condition,state)
                XCTAssertNil(p.value)
                XCTAssertTrue(p.automatic)
                XCTAssertEqual(p.activity,.unknown)
            }
            XCTAssertTrue(diag.reservedTailAutomatic)
            XCTAssertTrue(diag.fence.automatic)
            XCTAssertEqual(diag.fence.condition,service == .detected ? .matched : service == .absent ? .serviceAbsent : .unknown)
            XCTAssertEqual(diag.policies.last?.condition,.match)
            XCTAssertFalse(diag.policies.last!.automatic)
        }
        let old = driver(common,automatic:false)
        let legacy = try ConfigEngine.buildPlan(desiredValues:old.vtdOverrides(automatic:true),currentConfText:common,currentBootArgs:"")
        XCTAssertEqual(legacy.changes.count,8)
        let explicit = try XCTUnwrap(legacy.newConfText)
        XCTAssertTrue(legacy.changes.allSatisfy { $0.newValue == "applevtd" })
        XCTAssertEqual(driver(explicit,automatic:false).vtdMode(in:explicit),.automatic)
        XCTAssertTrue(try ConfigEngine.buildPlan(desiredValues:driver(explicit).vtdOverrides(automatic:true),currentConfText:explicit,currentBootArgs:"").isEmpty)
    }

    func testManualOverridesAndGroupRestorationPreserveUnmanagedKeys() throws {
        let text = common + "NVMTL_WS_READY_BATCH=0\n\(block)\nNVMTL_P010_LINEAR_VRAM=1\nNVMTL_WS_PEER_SCHEDULED=\nNVRM_EVENT_FENCE_SLEEP=WindowServer\nNVMTL_WS_FIRST_USE=WindowServer\nCUSTOM=keep\n\(end)\n"
        let d = driver(text)
        XCTAssertEqual(d.vtdMode(in:text),.custom)
        XCTAssertEqual(d.windowServerValue(VTDPolicy.peer.rawValue,in:text),"")
        let auto = try ConfigEngine.buildPlan(desiredValues:d.vtdOverrides(automatic:true),currentConfText:text,currentBootArgs:"-v")
        let restored = try XCTUnwrap(auto.newConfText)
        XCTAssertTrue(auto.needsRelogin)
        XCTAssertNil(auto.newBootArgs)
        XCTAssertEqual(auto.changes.count,4)
        XCTAssertEqual(driver(restored).vtdMode(in:restored),.automatic)
        XCTAssertTrue(restored.contains("NVMTL_WS_READY_BATCH=0"))
        XCTAssertEqual(ConfigEngine.confGetAny(from:restored,key:"NVMTL_WS_READY_BATCH"),"applevtd")
        let disabled = try ConfigEngine.buildPlan(desiredValues:d.vtdOverrides(automatic:false),currentConfText:text,currentBootArgs:"")
        let off = try XCTUnwrap(disabled.newConfText)
        XCTAssertEqual(driver(off).vtdMode(in:off),.disabled)
        for s in [restored,off] {
            XCTAssertTrue(s.hasPrefix(common))
            XCTAssertTrue(s.contains("NVMTL_WS_FIRST_USE=WindowServer\nCUSTOM=keep"))
        }
        XCTAssertFalse(driver(text,fence:false).vtdOverrides(automatic:false).keys.contains(NVKFenceDiagnostics.key))
    }

    func testOnlyMetalMarkerAndMatchingNVKEnableAutomaticFence() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        func write(_ path:String,_ text:String) throws {
            let url=root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data(text.utf8).write(to:url)
        }
        func snapshot() -> DriverSettings { DriverSettings.inspect(gpu:gpu,bootArgs:nil,root:root.path) }
        try write(DriverCatalog.confPath,common)
        let keys="applevtd\0NVMTL_WS_READY_BATCH\0NVRM_EVENT_FENCE_SLEEP\0"
        try write(DriverSettings.metal,keys+"NVMTL_VTD_AUTO_V10\0")
        try write(DriverSettings.nvk,keys+"NVMTL_VTD_AUTO_V1\0")
        XCTAssertTrue(snapshot().automaticVTDKeys.isEmpty)
        try write(DriverSettings.metal,keys+"NVMTL_VTD_AUTO_V1 service=%{public}d\0")
        XCTAssertEqual(snapshot().automaticVTDKeys,["NVMTL_WS_READY_BATCH",NVKFenceDiagnostics.key])
        try write(DriverSettings.nvk,"NVRM_EVENT_FENCE_SLEEP\0")
        XCTAssertFalse(snapshot().automaticVTDKeys.contains(NVKFenceDiagnostics.key))
    }

    func testLaunchEvidenceRequiresMatchingProcessAndDisjointMasks() {
        let boot=UUID(), metal=UUID()
        let server=WindowServerSession(pid:42,started:Date(timeIntervalSince1970:1),nvkImage:nil)
        let msg="NVMTL_VTD_AUTO_V1 service=1 readable=1 configured=3 supplied=252"
        let json="""
        {"processID":42,"processImagePath":"/System/WindowServer","senderImageUUID":"\(metal)","bootUUID":"\(boot)","timestamp":"2026-12-18 01:02:03.000000+0800","eventMessage":"\(msg)"}
        """
        XCTAssertEqual(VTDLaunch.read([json],boot:boot,image:metal,server:server)?.supplied,252)
        XCTAssertNil(VTDLaunch.read([json],boot:UUID(),image:metal,server:server))
        XCTAssertNil(VTDLaunch.read([json],boot:boot,image:UUID(),server:server))
        XCTAssertNil(VTDLaunch(msg.replacingOccurrences(of:"supplied=252",with:"supplied=3")))
        XCTAssertNil(VTDLaunch(msg.replacingOccurrences(of:"service=1",with:"service=0")))
    }
}

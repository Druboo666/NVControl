import XCTest
@testable import NVControlCore

final class NVKFenceDiagnosticsTests: XCTestCase {
    private let boot = UUID()
    private let image = UUID()
    private let nvrm = UUID()
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let marker = "NVK binary fence event wait armed"
    private let reuse = "NVK adjacent binary fence event count reused"
    private let key = "NVRM_EVENT_FENCE_SLEEP"

    private var server: WindowServerSession { WindowServerSession(pid: 42, started: start, nvkImage: image) }

    private func settings(_ conf: String?, supported: Bool? = true) -> DriverSettings {
        DriverSettings(conf: conf, bootArgs: nil, keys: [], gpu: GpuHardwareInfo(), nvkFenceSupported: supported)
    }

    private func event(_ message: String? = nil, session: UUID? = nil, pid: Int32 = 42,
                       sender: UUID? = nil, process: String? = "/System/WindowServer",
                       timestamp: String = "2027-01-15 08:00:23.123456+0000") -> String {
        var record: [String: Any] = [
            "bootUUID": (session ?? boot).uuidString, "senderImageUUID": (sender ?? image).uuidString,
            "eventMessage": message ?? marker, "senderImagePath": "signed.dylib",
            "processID": pid, "timestamp": timestamp
        ]
        record["processImagePath"] = process
        return String(decoding: try! JSONSerialization.data(withJSONObject: record), as: UTF8.self)
    }

    func testConfigurationSelectsExactProcessOrAppleVTDAndHonorsWaitGate() {
        func condition(_ conf: String?, _ service: AppleVTDService = .detected) -> NVKFenceDiagnostics.Condition {
            NVKFenceDiagnostics(driver: settings(conf), service: service, activity: .noRecord).condition
        }
        XCTAssertEqual(condition(nil), .unknown)
        XCTAssertEqual(condition(""), .defaultOff)
        XCTAssertEqual(condition("\(key)="), .defaultOff)
        XCTAssertEqual(condition("\(key)=applevtd"), .matched)
        XCTAssertEqual(condition("\(key)=applevtd", .absent), .serviceAbsent)
        XCTAssertEqual(condition("\(key)=applevtd", .unreadable), .unknown)
        XCTAssertEqual(condition("\(key)=WindowServer", .absent), .matched)
        for other in ["windowserver", "WindowServerTest", "Window", "App", "WindowServer,App"] {
            XCTAssertEqual(condition("\(key)=\(other)"), .otherProcess, other)
        }
        for target in ["applevtd", "WindowServer"] {
            let base = "\(key)=\(target)\nNVRM_EVENT_WAIT=0"
            XCTAssertEqual(condition(base), .eventWaitDisabled)
            XCTAssertEqual(condition(base + "\nNVRM_EVENT_WAIT=1"), .matched)
        }
    }

    func testNVKBinaryAloneDeterminesSupportAndPresetsPreserveTheKey() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let metal = root.appendingPathComponent(DriverSettings.metal)
        let nvk = root.appendingPathComponent(DriverSettings.nvk)
        for url in [metal, nvk] {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        func inspect() -> DriverSettings {
            DriverSettings.inspect(gpu: GpuHardwareInfo(), bootArgs: nil, root: root.path)
        }
        try Data("\(key)\0applevtd\0".utf8).write(to: metal)
        XCTAssertNil(inspect().nvkFenceSupported)
        try Data("X\(key)\0\(key)_OTHER\0".utf8).write(to: nvk)
        XCTAssertEqual(inspect().nvkFenceSupported, false)
        try Data("NVRM_EVENT_WAIT\0\(key)\0".utf8).write(to: nvk)
        XCTAssertEqual(inspect().nvkFenceSupported, true)
        XCTAssertEqual(inspect().nvkReuseSupported, false)
        try Data("\(key)\0\(NVKFenceDiagnostics.reuseMarker)\0".utf8).write(to: metal)
        XCTAssertEqual(inspect().nvkReuseSupported, false)
        try Data("\(key)\0\(NVKFenceDiagnostics.reuseMarker)\0".utf8).write(to: nvk)
        XCTAssertEqual(inspect().nvkReuseSupported, true)
        XCTAssertFalse(DriverCatalog.all.contains { $0.key == key })
        let line = "\(key)=applevtd"
        var text = "\(DriverCatalog.blockStart)\n\(line)\n\(DriverCatalog.blockEnd)\n"
        for preset in DriverPresets.all(for: .ampere) {
            let plan = try ConfigEngine.buildPlan(desiredValues: preset.values, currentConfText: text, currentBootArgs: "")
            text = plan.newConfText ?? text
            XCTAssertEqual(text.split(separator: "\n").filter { $0 == line }.count, 1)
        }
    }

    func testStartupQueryRestrictsBothMarkersToCurrentWindowServerAndDMAToKernel() {
        let dma = "NVRM-xnu: DMA remap enabled (system 1 device 0)"
        for session in [server, nil] {
            let predicate = NSPredicate(format: VTDEvidenceReader.startupPredicate(server: session))
            func accepts(_ pid: Int32, _ message: String) -> Bool {
                predicate.evaluate(with: ["processID": pid, "eventMessage": message] as [String: Any])
            }
            XCTAssertTrue(accepts(0, dma))
            XCTAssertFalse(accepts(server.pid, dma))
            for message in [marker, reuse] {
                XCTAssertEqual(accepts(server.pid, message), session != nil)
                XCTAssertFalse(accepts(server.pid + 1, message))
                XCTAssertFalse(accepts(0, message))
            }
        }
    }

    func testCurrentBootProcessAndImageAreRequiredEvenWithCachedFilename() {
        func activity(_ lines: String) -> NVKFenceDiagnostics.Activity {
            server.activities(in: .init(driver: lines, recent: ""), boot: boot).wait
        }
        XCTAssertEqual(activity(event()), .called)
        XCTAssertEqual(activity(event(process: nil)), .called)
        XCTAssertEqual(activity(event(session: UUID())), .stale)
        XCTAssertEqual(activity(event(sender: UUID())), .stale)
        XCTAssertEqual(activity(event(pid: 41)), .stale)
        XCTAssertEqual(activity(event(timestamp: "2027-01-15 07:59:59.123456+0000")), .stale)
        XCTAssertEqual(activity(event(timestamp: "invalid")), .unverified)
        XCTAssertEqual(activity(event(pid: 77, process: "/tmp/OtherWindowServer")), .otherProcess)
        XCTAssertEqual(activity(event(marker + " extra")), .noRecord)
        XCTAssertEqual(activity(event("prefix " + marker)), .noRecord)
        XCTAssertEqual(activity(event().replacingOccurrences(of: "senderImageUUID", with: "missing")), .unverified)
        XCTAssertEqual(activity([event(pid: 41), event(), event(sender: UUID())].joined(separator: "\n")), .called)
        XCTAssertEqual(activity(""), .noRecord)
        XCTAssertEqual(server.activities(in: .init(driver: nil, recent: ""), boot: boot).wait, .unavailable)
        XCTAssertEqual(server.activities(in: .init(driver: "", recent: nil, serverLaunch: event()), boot: boot).wait, .called)
    }

    func testAdjacentCountReuseIsAnIndependentOneShotFromTheSameProcessAndImage() {
        let wait = event()
        let pair = server.activities(in: .init(driver: wait, recent: event(reuse)), boot: boot)
        XCTAssertEqual(pair.wait, .called)
        XCTAssertEqual(pair.reuse, .reused)
        let reuseOnly = server.activities(in: .init(driver: event(reuse), recent: ""), boot: boot)
        XCTAssertEqual(reuseOnly.wait, .noRecord)
        XCTAssertEqual(reuseOnly.reuse, .reused)
        for invalid in [event(reuse, sender: UUID()), event(reuse, pid: 41),
                        event(reuse, session: UUID()), event(reuse, timestamp: "2027-01-15 07:59:59.000000+0000")] {
            let records = server.activities(in: .init(driver: wait, recent: invalid), boot: boot)
            XCTAssertEqual(records.wait, .called)
            XCTAssertEqual(records.reuse, .stale)
        }
        XCTAssertEqual(server.activities(in: .init(driver: wait, recent: nil), boot: boot).reuse, .unavailable)
        XCTAssertEqual(server.activities(in: .init(driver: wait, recent: event(reuse + " extra")), boot: boot).reuse, .noRecord)
    }

    private actor Samples {
        var calls = 0
        func next(first: String) -> VTDEvidenceReader.Logs {
            calls += 1
            return .init(driver: calls == 1 ? first : "", recent: "")
        }
    }

    @MainActor
    func testOneShotEvidenceSurvivesRefreshButNotProcessImageOrBootChanges() async {
        let first = event() + "\n" + event(reuse)
        let samples = Samples()
        let reader = VTDEvidenceReader { await samples.next(first: first) }
        let kexts = [LoadedKextInfo(bundleId: "com.nullmoth.NVRM", version: "3", uuid: nvrm.uuidString)]
        let original = await reader.read(boot: boot, kexts: kexts, metal: nil, server: server)
        XCTAssertEqual(original.fence, .called)
        let cached = await reader.read(boot: boot, kexts: kexts, metal: nil, server: server)
        XCTAssertEqual(cached, original)
        let refreshed = await reader.read(boot: boot, kexts: kexts, metal: nil, server: server, force: true)
        XCTAssertEqual(refreshed.fence, .called)
        XCTAssertEqual(refreshed.fenceReuse, .reused)
        let restarted = WindowServerSession(pid: server.pid, started: start.addingTimeInterval(50), nvkImage: image)
        let next = await reader.read(boot: boot, kexts: kexts, metal: nil, server: restarted)
        XCTAssertEqual(next.fence, .noRecord)
        XCTAssertEqual(next.fenceReuse, .noRecord)
        let replaced = WindowServerSession(pid: restarted.pid, started: restarted.started, nvkImage: UUID())
        _ = await reader.read(boot: boot, kexts: kexts, metal: nil, server: replaced)
        _ = await reader.read(boot: UUID(), kexts: kexts, metal: nil, server: replaced)
        let count = await samples.calls
        XCTAssertEqual(count, 5)
        let missing = await reader.read(boot: boot, kexts: kexts, metal: nil)
        XCTAssertEqual(missing.fence, .unverified)
    }

    func testReportSeparatesCallFromConfigurationAndTwoMinuteSample() {
        let evidence = VTDEvidence(fence: .called, fenceReuse: .reused, recentReadable: true)
        let config = "\(key)=applevtd\nNVRM_EVENT_WAIT=0"
        let diagnostics = VTDDiagnostics(service: .detected, evidence: evidence, driver: settings(config))
        let report = SystemAccess.buildSanitizedDiagnosticsReport(
            gpu: GpuHardwareInfo(), smi: SmiSnapshot(), kernel: KernelTelemetry(),
            kexts: [], binaries: [], confText: config, bootArgs: "", vtd: diagnostics)
        XCTAssertTrue(report.contains("\(key)=applevtd | condition=eventWaitDisabled | blockedBy=NVRM_EVENT_WAIT | eventMethod=called"))
        XCTAssertTrue(report.contains("eventCountReuse=reused"))
        XCTAssertFalse(report.contains(reuse))
        XCTAssertFalse(report.contains("signed.dylib"))
        XCTAssertFalse(report.contains(marker))
        XCTAssertFalse(diagnostics.policies.contains { $0.key.rawValue == key })
        let unreadable = VTDDiagnostics(service: .absent, evidence: VTDEvidence(), driver: settings(nil))
        XCTAssertTrue(unreadable.reportLines.contains { $0.contains("\(key)=unreadable | condition=unknown") })
    }

    @MainActor
    func testReadyBatchExpiresWhileVerifiedFenceCallSurvivesRefresh() async {
        let metal = UUID()
        let call = event()
        let batch = event("NVMTL ready batch accepted=512 depth=2", sender: metal)
        let samples = Samples()
        let reader = VTDEvidenceReader {
            let history = await samples.next(first: call)
            return .init(driver: history.driver, recent: history.driver == call ? batch : "")
        }
        let kexts = [LoadedKextInfo(bundleId: "com.nullmoth.NVRM", version: "3", uuid: nvrm.uuidString)]
        let first = await reader.read(boot: boot, kexts: kexts, metal: metal, server: server)
        XCTAssertEqual(first.fence, .called)
        XCTAssertEqual(first.readyBatch?.depth, 2)
        let next = await reader.read(boot: boot, kexts: kexts, metal: metal, server: server, force: true)
        XCTAssertEqual(next.fence, .called)
        XCTAssertNil(next.readyBatch)
        XCTAssertFalse(next.observed.contains(.readyBatch))
    }
}

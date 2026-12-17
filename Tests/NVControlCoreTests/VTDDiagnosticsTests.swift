import XCTest
@testable import NVControlCore

final class VTDDiagnosticsTests: XCTestCase {
    private let boot = UUID()
    private let driver = UUID()
    private let plugin = UUID()
    private let enabled = "NVRM-xnu: DMA remap enabled (system 1 device 0)"
    private let identity = "NVRM-xnu: DMA remap identity (system 0 device 0)"
    private let followupConfig = """
    NVMTL_WS_FOLLOWUP_SUBMIT=applevtd
    NVMTL_WS_IDLE_SUBMIT=WindowServer
    NVMTL_WS_READY_SUBMIT=WindowServer
    """

    private func event(_ message: String, session: UUID? = nil, sender: UUID? = nil,
                       process: String = "/kernel", pid: Int = 0) -> String {
        """
        {"eventMessage":"\(message)","bootUUID":"\((session ?? boot).uuidString)","senderImageUUID":"\((sender ?? driver).uuidString)","processID":\(pid),"processImagePath":"\(process)"}
        """
    }

    private func parse(_ lines: String...) -> VTDEvidence {
        VTDEvidence.parse(lines.joined(separator: "\n"), boot: boot, nvrm: driver, metal: plugin, windowServerPID: 21)
    }

    private func loaded(_ uuid: UUID, tag: UInt32 = 151) -> LoadedKextInfo {
        LoadedKextInfo(bundleId: "com.nullmoth.NVRM", version: "3.4.1", uuid: uuid.uuidString, loadTag: tag)
    }

    func testSystemAndDeviceMapperEvidenceIsDriverScoped() {
        XCTAssertEqual(parse(event(enabled), event(enabled)).dma, .enabled(system: true, device: false))
        XCTAssertEqual(parse(event("NVRM-xnu: DMA remap enabled (system 0 device 1)")).dma,
                       .enabled(system: false, device: true))
        XCTAssertEqual(parse(event("NVRM-xnu: DMA remap enabled (system 1 device 1)")).dma,
                       .enabled(system: true, device: true))
        XCTAssertEqual(parse(event(identity)).dma, .identity)
        XCTAssertEqual(parse(event(enabled), event(identity)).dma, .conflicting)
        XCTAssertEqual(parse(event("NVRM-xnu: DMA remap enabled (system 0 device 0)")).dma, .unknown)
        XCTAssertEqual(parse(event("NVRM-xnu: DMA remap identity (system 1 device 0)")).dma, .unknown)
    }

    func testStaleRecordsAndUnattributedMessagesAreIgnored() {
        let ignored = [event(identity, session: UUID()), event(identity, sender: UUID()),
                       event(identity, process: "/app", pid: 43), enabled, "{}", "{bad"]
        let output = ignored.joined(separator: "\n")
        XCTAssertEqual(parse(output).dma, .unknown)
        XCTAssertEqual(parse(output, event(enabled)).dma, .enabled(system: true, device: false))
        let vtd = VTDDiagnostics(service: .detected, evidence: parse(output), driver: nil)
        let report = SystemAccess.buildSanitizedDiagnosticsReport(
            gpu: GpuHardwareInfo(), smi: SmiSnapshot(), kernel: KernelTelemetry(),
            kexts: [], binaries: [], confText: "", bootArgs: "dart=0", vtd: vtd)
        XCTAssertTrue(report.contains("AppleVTD service: detected"))
        XCTAssertTrue(report.contains("NVRM DMA remap (driver): unknown"))
        XCTAssertFalse(report.contains(boot.uuidString))
        XCTAssertFalse(report.contains("NVRM-xnu"))
    }

    func testServiceAndDriverEvidenceAreIndependent() {
        let state = VTDDiagnostics(service: .absent, evidence: parse(event(enabled)), driver: nil)
        XCTAssertEqual(state.service, .absent)
        XCTAssertEqual(state.dma, .enabled(system: true, device: false))
        let failed = VTDDiagnostics(service: .unreadable, evidence: parse(event(identity)), driver: nil)
        XCTAssertEqual(failed.service, .unreadable)
        XCTAssertEqual(failed.dma, .identity)
        XCTAssertFalse(failed.configReadable)
    }

    private actor Queries {
        var calls = 0
        func read(_ output: String?) -> String? {
            calls += 1
            return output
        }
    }

    @MainActor
    func testCacheCoalescesRequestsAndInvalidatesAfterBootOrReload() async {
        let queries = Queries()
        let lines = event(enabled)
        let reader = VTDEvidenceReader { .init(driver: await queries.read(lines), recent: nil) }
        let original = [loaded(driver)]
        let session = boot
        async let a = reader.read(boot: session, kexts: original, metal: nil)
        async let b = reader.read(boot: session, kexts: original, metal: nil)
        let (first, second) = await (a, b)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.dma, .enabled(system: true, device: false))
        let cached = await reader.read(boot: boot, kexts: original, metal: nil)
        XCTAssertEqual(cached, first)
        let count = await queries.calls
        XCTAssertEqual(count, 1)
        _ = await reader.read(boot: boot, kexts: [loaded(driver, tag: 200)], metal: nil)
        let replaced = await reader.read(boot: boot, kexts: [loaded(UUID())], metal: nil)
        let rebooted = await reader.read(boot: UUID(), kexts: original, metal: nil)
        XCTAssertEqual(replaced.dma, .unknown)
        XCTAssertEqual(rebooted.dma, .unknown)
        let after = await queries.calls
        XCTAssertEqual(after, 4)
    }

    @MainActor
    func testPermissionFailureAndMissingIdentifiers() async {
        let queries = Queries()
        let reader = VTDEvidenceReader { .init(driver: await queries.read(nil), recent: nil) }
        for drivers in [[], [loaded(driver), loaded(UUID())],
                        [LoadedKextInfo(bundleId: "com.nullmoth.NVRM", version: "?", uuid: "?")]] {
            let result = await reader.read(boot: boot, kexts: drivers, metal: nil)
            XCTAssertEqual(result.dma, .unknown)
        }
        let missing = await reader.read(boot: nil, kexts: [loaded(driver)], metal: nil)
        XCTAssertEqual(missing.dma, .unknown)
        let failure = await reader.read(boot: boot, kexts: [loaded(driver)], metal: nil)
        XCTAssertEqual(failure.dma, .unreadable)
        let count = await queries.calls
        XCTAssertEqual(count, 1)
    }

    @MainActor
    func testGPUSelectionInvalidatesEvidenceAndUnmatchedDevicesSkipQueries() async {
        let queries = Queries()
        let mapping = event(enabled)
        let reader = VTDEvidenceReader { .init(driver: await queries.read(mapping), recent: "") }
        let kexts = [loaded(driver)]
        let missing = await reader.read(kexts: kexts, gpu: GpuHardwareInfo())
        XCTAssertEqual(missing, VTDEvidence())
        let skipped = await queries.calls
        XCTAssertEqual(skipped, 0)
        for registryID: UInt64 in [1, 1, 2] {
            _ = await reader.read(boot: boot, kexts: kexts, metal: plugin, gpuRegistryID: registryID)
        }
        let count = await queries.calls
        XCTAssertEqual(count, 2)
    }

    @MainActor
    func testManualRefreshReplacesCachedWindow() async {
        let queries = Queries()
        let rows = [
            event("P010 linear VRAM queued=256 bytes=24883200", sender: plugin, process: "/System/WindowServer", pid: 400),
            event("NVMTL adjacent submit accepted=5120", sender: plugin, process: "/System/WindowServer", pid: 400)
        ].joined(separator: "\n")
        let mapping = event(enabled)
        let reader = VTDEvidenceReader {
            let count = await queries.calls
            return .init(driver: mapping, recent: await queries.read(count == 0 ? "" : rows))
        }
        let kexts = [loaded(driver)]
        let server = WindowServerSession(pid: 400, started: .distantPast, nvkImage: nil)
        let first = await reader.read(boot: boot, kexts: kexts, metal: plugin, server: server)
        let again = await reader.read(boot: boot, kexts: kexts, metal: plugin, server: server)
        XCTAssertEqual(first, again)
        XCTAssertTrue(first.observed.isEmpty)
        XCTAssertEqual(first.recentReadable, true)
        XCTAssertNotNil(first.sampledAt)
        let refreshed = await reader.read(boot: boot, kexts: kexts, metal: plugin, server: server, force: true)
        XCTAssertEqual(refreshed.observed, [.p010, .followup])
        XCTAssertEqual(refreshed.dma, .enabled(system: true, device: false))
        let count = await queries.calls
        XCTAssertEqual(count, 2)
    }

    @MainActor
    func testUnavailableStartupLogPreservesWindowServerEvidence() async {
        let row = event("surface-in linear VRAM completed=1 bytes=33177600",
                        sender: plugin, process: "/System/WindowServer", pid: 22)
        let reader = VTDEvidenceReader { .init(driver: nil, recent: row) }
        let server = WindowServerSession(pid: 22, started: .distantPast, nvkImage: nil)
        let evidence = await reader.read(boot: boot, kexts: [loaded(driver)], metal: plugin, server: server)
        XCTAssertEqual(evidence.dma, .unreadable)
        XCTAssertEqual(evidence.observed, [.surface])
        let installed = DriverSettings(conf: "", bootArgs: "", keys: Set(VTDPolicy.allCases.map(\.rawValue) + ["applevtd", "dual-pool-ring"]),
                                       gpu: GpuHardwareInfo())
        let state = VTDDiagnostics(service: .detected, evidence: evidence, driver: installed)
        XCTAssertEqual(state.policies.map(\.activity), [.noRecord, .completed, .noRecord, .noRecord, .noRecord, .noRecord, .unknown])
        let report = state.reportLines.joined(separator: "\n")
        XCTAssertTrue(report.contains("sample taken at"))
        XCTAssertTrue(report.contains("evidence=noRecord"))
        XCTAssertFalse(report.contains(plugin.uuidString))
    }

    @MainActor
    func testUnavailableRecentLogDoesNotHideBootState() async {
        let mapping = event(enabled)
        let reader = VTDEvidenceReader { .init(driver: mapping, recent: nil) }
        let evidence = await reader.read(boot: boot, kexts: [loaded(driver)], metal: plugin)
        XCTAssertEqual(evidence.dma, .enabled(system: true, device: false))
        XCTAssertNil(evidence.sampledAt)
        let currentDriver = DriverSettings(conf: "", bootArgs: "", keys: Set(VTDPolicy.allCases.map(\.rawValue) + ["applevtd", "dual-pool-ring"]),
                                           gpu: GpuHardwareInfo())
        let state = VTDDiagnostics(service: .detected, evidence: evidence, driver: currentDriver)
        XCTAssertTrue(state.policies.allSatisfy { $0.activity == .unavailable })
        let old = VTDDiagnostics(service: .detected, evidence: evidence, driver: nil)
        XCTAssertTrue(old.policies.allSatisfy { $0.activity == .unknown })
    }

    func testPoliciesRequirePluginSupportAndIndependentExecutionEvidence() {
        let keys = VTDPolicy.allCases.map(\.rawValue)
        let conf = keys.map { "\($0)=applevtd" }.joined(separator: "\n")
            + "\nNVMTL_WS_IDLE_SUBMIT=WindowServer\nNVMTL_WS_READY_SUBMIT=WindowServer\nNVMTL_WS_INLINE_SCHEDULED=WindowServer"
            + "\nNVMTL_P010_ACTIVE_SWEEP=1\nNVMTL_P010_MAPPING_PROFILE=dual-pool-ring\nNVMTL_P010_ASYNC=1"
        let driver = DriverSettings(conf: conf, bootArgs: "", keys: Set(keys + ["applevtd", "dual-pool-ring"]), gpu: GpuHardwareInfo())
        let old = DriverSettings(conf: conf, bootArgs: "", keys: Set(keys), gpu: GpuHardwareInfo())
        func ws(_ text: String, sender: UUID? = nil) -> String {
            event(text, sender: sender ?? plugin, process: "/Framework/WindowServer", pid: 21)
        }
        let evidence = parse(ws("NVMTL submit ahead delayed assistance ready"),
                             ws("P010 linear VRAM queued=1 bytes=24883200", sender: UUID()),
                             ws("surface-in linear VRAM completed=2 bytes=33177600"))
        let current = VTDDiagnostics(service: .detected, evidence: evidence, driver: driver)
        XCTAssertTrue(current.policies.allSatisfy { $0.supported == true && $0.condition == .match })
        XCTAssertEqual(current.policies.map(\.activity), [.unknown, .completed, .ready, .unknown, .unknown, .unknown, .unknown])
        let legacy = VTDDiagnostics(service: .detected, evidence: evidence, driver: old)
        XCTAssertTrue(legacy.policies.allSatisfy { $0.condition == .unknown && $0.activity == .unknown })
        let full = parse(ws("P010 linear VRAM queued=1 bytes=24883200"), ws("NVMTL submit ahead delayed passes=1"))
        let absent = VTDDiagnostics(service: .absent, evidence: full, driver: driver)
        XCTAssertTrue(absent.policies.allSatisfy { $0.condition == ($0.key == .sweep ? .match : .mismatch) })
        XCTAssertEqual(absent.policies.map(\.activity), [.queued, .unknown, .assisted, .unknown, .unknown, .unknown, .unknown])
    }

    func testFollowupMatchesOnlyEligibleWindowServerConfiguration() throws {
        func policy(_ text: String?, service: AppleVTDService = .detected) throws -> VTDDiagnostics.Policy {
            let settings = DriverSettings(conf: text, bootArgs: "", keys: ["applevtd", VTDPolicy.followup.rawValue],
                                          gpu: GpuHardwareInfo())
            let state = VTDDiagnostics(service: service, evidence: VTDEvidence(hasWindowServerPID: true, recentReadable: true), driver: settings)
            return try XCTUnwrap(state.policies.first { $0.key == .followup })
        }
        let eligible = try policy(followupConfig)
        XCTAssertEqual(eligible.condition, .match)
        XCTAssertNil(eligible.blockedBy)
        XCTAssertEqual(eligible.activity, .noRecord)
        XCTAssertEqual(try policy(nil).condition, .unknown)
        XCTAssertEqual(try policy("").condition, .notRequested)
        XCTAssertEqual(try policy(followupConfig + "\nNVMTL_WS_FOLLOWUP_SUBMIT=0").condition, .notRequested)
        XCTAssertEqual(try policy(followupConfig + "\nNVMTL_WS_FOLLOWUP_SUBMIT= applevtd").condition, .notRequested)
        XCTAssertEqual(try policy(followupConfig, service: .absent).condition, .mismatch)
        XCTAssertEqual(try policy(followupConfig, service: .unreadable).condition, .unknown)
        for (key, value) in [
            ("NVMTL_WS_IDLE_SUBMIT", "windowserver"), ("NVMTL_WS_READY_SUBMIT", "Finder"),
            ("NVMTL_WS_READY_SUBMIT", " WindowServer"),
            ("NVMTL_WS_WAIT_COMPLETION", "0"), ("NVMTL_WS_WAIT_COMPLETION", "trace-marks"),
            ("NVMTL_WS_WAIT_COMPLETION", ""), ("NVMTL_ASYNC_COMMIT", "0"),
            ("NVMTL_COMMIT_AHEAD", "0"), ("NVMTL_G79_OFF", "bar,sub"),
            ("NVMTL_G79_OFF", "all"), ("NVMTL_GSUB_INFLIGHT", "1")
        ] {
            let row = try policy(followupConfig + "\n\(key)=\(value)")
            XCTAssertEqual(row.condition, .mismatch, key)
            XCTAssertEqual(row.blockedBy, key)
        }
        for key in ["NVMTL_WS_IDLE_SUBMIT", "NVMTL_WS_READY_SUBMIT"] {
            let missing = followupConfig.replacingOccurrences(of: "\(key)=WindowServer", with: "")
            XCTAssertEqual(try policy(missing).blockedBy, key)
        }
        let restored = "NVMTL_WS_IDLE_SUBMIT=0\n" + followupConfig + "\nNVMTL_GSUB_INFLIGHT=2\nNVMTL_G79_OFF=bar"
        XCTAssertEqual(try policy(restored).condition, .match)
    }

    func testFollowupRequiresExactPositiveEventFromCurrentWindowServerPlugin() {
        let prefix = "NVMTL adjacent submit accepted="
        func ws(_ text: String) -> String {
            event(text, sender: plugin, process: "/System/WindowServer", pid: 21)
        }
        for n in ["1", "1024", "2048", "57", String(UInt64.max)] {
            XCTAssertEqual(parse(ws(prefix + n)).observed, [.followup])
        }
        for suffix in ["", "0", "-1", "+1", "1.0", " 1", "1 extra", "18446744073709551616"] {
            XCTAssertTrue(parse(ws(prefix + suffix)).observed.isEmpty, suffix)
        }
        let message = prefix + "1"
        let invalid = parse(ws("prefix " + message),
                            event(message, session: UUID(), sender: plugin, process: "/WindowServer", pid: 21),
                            event(message, sender: UUID(), process: "/WindowServer", pid: 21),
                            event(message, sender: plugin, process: "/OtherWindowServer", pid: 21),
                            event(message, sender: plugin, process: "/WindowServer", pid: 0))
        XCTAssertTrue(invalid.observed.isEmpty)
    }

    func testFollowupPluginDetectionAndReportAreIndependentOfFileMatch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let metal = root.appendingPathComponent(DriverSettings.metal)
        let conf = root.appendingPathComponent(DriverCatalog.confPath)
        for file in [metal, conf] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        let legacy = "applevtd\0NVMTL_WS_AHEAD_THREAD\0NVMTL_WS_FOLLOWUP_SUBMIT_EXTRA\0"
        try Data(legacy.utf8).write(to: metal)
        try followupConfig.write(to: conf, atomically: true, encoding: .utf8)
        let evidence = parse(event("NVMTL adjacent submit accepted=1024", sender: plugin, process: "/WindowServer", pid: 21))
        func snapshot() -> VTDDiagnostics {
            let settings = DriverSettings.inspect(gpu: GpuHardwareInfo(), bootArgs: "", root: root.path)
            return VTDDiagnostics(service: .detected, evidence: evidence, driver: settings)
        }
        let old = try XCTUnwrap(snapshot().policies.first { $0.key == .followup })
        XCTAssertEqual(old.condition, .optionNotDetected)
        XCTAssertEqual(old.activity, .unknown)
        try Data((legacy + "NVMTL_WS_FOLLOWUP_SUBMIT\0").utf8).write(to: metal)
        let report = snapshot().reportLines.joined(separator: "\n")
        XCTAssertTrue(report.contains("NVMTL_WS_FOLLOWUP_SUBMIT=applevtd | AppleVTD condition=match | evidence=accepted"))
        try (followupConfig + "\nNVMTL_COMMIT_AHEAD=0").write(to: conf, atomically: true, encoding: .utf8)
        XCTAssertTrue(snapshot().reportLines.contains { $0.contains("condition=mismatch | blockedBy=NVMTL_COMMIT_AHEAD | evidence=accepted") })
        XCTAssertFalse(DriverCatalog.all.contains { $0.key == VTDPolicy.followup.rawValue })
    }

    private let batchConfig = """
    NVMTL_WS_READY_BATCH=applevtd
    NVMTL_WS_IDLE_SUBMIT=WindowServer
    NVMTL_WS_READY_SUBMIT=WindowServer
    """

    private func batchDriver(_ conf: String?, supported: Bool = true) -> DriverSettings {
        var keys: Set<String> = ["applevtd", "NVMTL_WS_FOLLOWUP_SUBMIT"]
        if supported { keys.insert("NVMTL_WS_READY_BATCH") }
        return DriverSettings(conf: conf, bootArgs: "", keys: keys, gpu: GpuHardwareInfo())
    }

    func testReadyBatchRequiresItsOwnOptInAndSharedSubmissionSettings() throws {
        func row(_ text: String?, service: AppleVTDService = .detected) throws -> VTDDiagnostics.Policy {
            let state = VTDDiagnostics(service: service, evidence: VTDEvidence(), driver: batchDriver(text))
            return try XCTUnwrap(state.policies.first { $0.key == .readyBatch })
        }
        XCTAssertEqual(try row(batchConfig).condition, .match)
        XCTAssertEqual(try row(batchConfig + "\nNVMTL_WS_FOLLOWUP_SUBMIT=0").condition, .match)
        XCTAssertEqual(try row(followupConfig).condition, .notRequested)
        XCTAssertEqual(try row(nil).condition, .unknown)
        XCTAssertEqual(try row(batchConfig, service: .absent).condition, .mismatch)
        XCTAssertEqual(try row(batchConfig, service: .unreadable).condition, .unknown)
        for target in ["", "WindowServer", "BatchProbe", " applevtd", "0"] {
            XCTAssertEqual(try row(batchConfig + "\nNVMTL_WS_READY_BATCH=" + target).condition, .notRequested)
        }
        for key in ["NVMTL_WS_IDLE_SUBMIT", "NVMTL_WS_READY_SUBMIT", "NVMTL_WS_WAIT_COMPLETION",
                    "NVMTL_COMMIT_AHEAD", "NVMTL_ASYNC_COMMIT", "NVMTL_GSUB_INFLIGHT"] {
            let policy = try row(batchConfig + "\n\(key)=0")
            XCTAssertEqual(policy.condition, .mismatch)
            XCTAssertEqual(policy.blockedBy, key)
        }
        XCTAssertFalse(DriverCatalog.all.contains { $0.key == VTDPolicy.readyBatch.rawValue })
    }

    func testReadyBatchVerifiesExactRecordDepthAndWindowServerIdentity() {
        let prefix = "NVMTL ready batch accepted="
        let marker = prefix + "1024 depth=4"
        func ws(_ message: String) -> String {
            event(message, sender: plugin, process: "/System/WindowServer", pid: 42)
        }
        func sample(_ rows: String) -> VTDEvidence {
            VTDEvidence.parse(rows, boot: boot, nvrm: driver, metal: plugin, windowServerPID: 42)
        }
        for depth in 2...6 {
            let reading = sample(ws(prefix + "1 depth=\(depth)"))
            XCTAssertEqual(reading.observed, [.readyBatch])
            XCTAssertEqual(reading.readyBatch?.depth, depth)
        }
        for suffix in ["0 depth=3", "2 depth=4", "-1 depth=4", "512 depth=1", "512 depth=7",
                       "1 depth=02", "1 depth=2 extra", "512", "18446744073709551616 depth=4"] {
            XCTAssertNil(sample(ws(prefix + suffix)).readyBatch, suffix)
        }
        let invalid = [
            ws("prefix " + marker), event(marker, session: UUID(), sender: plugin, process: "/WindowServer", pid: 42),
            event(marker, sender: UUID(), process: "/WindowServer", pid: 42),
            event(marker, sender: plugin, process: "/WindowServer", pid: 43),
            event(marker, sender: plugin, process: "/FakeWindowServer", pid: 42)
        ]
        XCTAssertTrue(sample(invalid.joined(separator: "\n")).observed.isEmpty)
        XCTAssertNil(parse(ws(marker)).readyBatch)
        let mixed = sample([ws(marker), ws(prefix + "512 depth=6"), ws("NVMTL adjacent submit accepted=1")].joined(separator: "\n"))
        XCTAssertEqual(mixed.observed, [.followup, .readyBatch])
        XCTAssertEqual(mixed.readyBatch?.accepted, 1024)
        XCTAssertEqual(mixed.readyBatch?.depth, 4)
    }

    @MainActor
    func testReadyBatchRefreshUsesRecentMetalSampleIndependentlyOfNVK() async throws {
        let marker = event("NVMTL ready batch accepted=1024 depth=4", sender: plugin,
                           process: "/System/WindowServer", pid: 42)
        let queries = Queries()
        let reader = VTDEvidenceReader {
            let count = await queries.calls
            return .init(driver: marker, recent: await queries.read(count == 0 ? marker : ""))
        }
        let server = WindowServerSession(pid: 42, started: .distantPast, nvkImage: nil)
        let kexts = [loaded(driver)]
        let first = await reader.read(boot: boot, kexts: kexts, metal: plugin, server: server)
        let state = VTDDiagnostics(service: .detected, evidence: first, driver: batchDriver(batchConfig))
        XCTAssertEqual(first.fence, .unverified)
        XCTAssertEqual(state.policies.first { $0.key == .readyBatch }?.activity, .batchAccepted)
        XCTAssertEqual(state.policies.first { $0.key == .followup }?.activity, .noRecord)
        let report = state.reportLines.joined(separator: "\n")
        XCTAssertTrue(report.contains("NVMTL_WS_READY_BATCH=applevtd | AppleVTD condition=match | evidence=batchAccepted | processAccepted=1024 | sampledDepth=4"))
        XCTAssertFalse(report.contains(plugin.uuidString))
        let legacy = VTDDiagnostics(service: .detected, evidence: first, driver: batchDriver(batchConfig, supported: false))
        XCTAssertEqual(legacy.policies.first { $0.key == .readyBatch }?.condition, .optionNotDetected)
        XCTAssertNil(legacy.readyBatch)
        let cached = await reader.read(boot: boot, kexts: kexts, metal: plugin, server: server)
        XCTAssertEqual(first, cached)
        let refreshed = await reader.read(boot: boot, kexts: kexts, metal: plugin, server: server, force: true)
        let current = VTDDiagnostics(service: .detected, evidence: refreshed, driver: batchDriver(batchConfig))
        XCTAssertNil(current.readyBatch)
        XCTAssertEqual(current.policies.first { $0.key == .readyBatch }?.activity, .noRecord)
        XCTAssertEqual(current.policies.first { $0.key == .readyBatch }?.condition, .match)
        let calls = await queries.calls
        XCTAssertEqual(calls, 2)
    }

    func testPeerSurfaceAndSweepReportOnlyFileEligibility() throws {
        let base = batchConfig + """

        NVMTL_WS_PEER_SCHEDULED=applevtd
        NVMTL_WS_INLINE_SCHEDULED=WindowServer
        NVMTL_WS_AHEAD_THREAD=applevtd
        NVMTL_SURFIN_LINEAR_VRAM=applevtd
        NVMTL_P010_ACTIVE_SWEEP=1
        NVMTL_P010_MAPPING_PROFILE=dual-pool-ring
        NVMTL_P010_ASYNC=1
        """
        func row(_ key: VTDPolicy, _ override: String = "") throws -> VTDDiagnostics.Policy {
            let keys = Set(VTDPolicy.allCases.map(\.rawValue) + ["applevtd", "dual-pool-ring"])
            let settings = DriverSettings(conf: base + "\n" + override, bootArgs: "", keys: keys, gpu: GpuHardwareInfo())
            let state = VTDDiagnostics(service: .detected, evidence: VTDEvidence(), driver: settings)
            return try XCTUnwrap(state.policies.first { $0.key == key })
        }
        for key in [VTDPolicy.peer, .surface, .sweep, .submit] {
            XCTAssertEqual(try row(key).condition, .match)
            XCTAssertEqual(try row(key).activity, .unknown)
        }
        for key in ["NVMTL_WS_IDLE_SUBMIT", "NVMTL_WS_READY_SUBMIT", "NVMTL_WS_READY_BATCH", "NVMTL_WS_INLINE_SCHEDULED"] {
            XCTAssertEqual(try row(.peer, "\(key)=0").blockedBy, key)
        }
        XCTAssertEqual(try row(.peer, "NVMTL_WS_PEER_SCHEDULED=WindowServer").condition, .notRequested)
        XCTAssertEqual(try row(.submit, "NVMTL_COMMIT_AHEAD=0").blockedBy, "NVMTL_COMMIT_AHEAD")
        XCTAssertEqual(try row(.surface, "NVMTL_NO_BUFREUSE=0").blockedBy, "NVMTL_NO_BUFREUSE")
        XCTAssertEqual(try row(.surface, "NVMTL_SURFIN_ORDERED=0").blockedBy, "NVMTL_SURFIN_ORDERED")
        XCTAssertEqual(try row(.sweep, "NVMTL_P010_MAPPING_PROFILE=pool-ring").blockedBy, "NVMTL_P010_MAPPING_PROFILE")
        XCTAssertEqual(try row(.sweep, "NVMTL_P010_ACTIVE_SWEEP=applevtd").condition, .notRequested)
    }

    func testWakeRequestCannotProveExecutionAndMetalUsesCurrentPID() {
        func ws(_ message: String, pid: Int = 21) -> String {
            event(message, sender: plugin, process: "/System/WindowServer", pid: pid)
        }
        let request = "event=ws_submit_route pid=21 cb=ab12 flags=3 pending=4 reservations=2 parts=1 assist=1"
        let worker = "NVMTL submit ahead worker passes=1"
        let wake = parse(ws(request), ws(worker, pid: 22))
        XCTAssertTrue(wake.wakeRequested)
        XCTAssertFalse(wake.observed.contains(.submit))
        let driver = DriverSettings(conf: "NVMTL_WS_AHEAD_THREAD=applevtd", bootArgs: "",
                                    keys: ["applevtd", VTDPolicy.submit.rawValue], gpu: GpuHardwareInfo())
        let state = VTDDiagnostics(service: .detected, evidence: wake, driver: driver)
        XCTAssertEqual(state.policies.first { $0.key == .submit }?.activity, .wakeRequested)
        XCTAssertFalse(parse(ws(request.replacingOccurrences(of: "pid=21", with: "pid=19"))).wakeRequested)
        XCTAssertTrue(parse(ws(worker)).observed.contains(.submit))
        let records = parse(ws("surface-in linear VRAM alias completed=1 bytes=33177600"),
                            ws("NVMTL: paired callback on order queue=256"))
        XCTAssertEqual(records.observed, [.surface, .peer])
        let stale = ws(worker).dropLast() + #","timestamp":"2027-01-15 07:59:59.000000+0000"}"#
        let previous = VTDEvidence.parse(String(stale), boot: boot, nvrm: self.driver, metal: plugin,
                                         windowServerPID: 21, serverStarted: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertTrue(previous.observed.isEmpty)
    }

    func testCurrentP010LogFormatsAndIndependentFifthTransfer() throws {
        func ws(_ message: String, pid: Int = 21) -> String {
            event(message, sender: plugin, process: "/System/WindowServer", pid: pid)
        }
        let upload = "P010 linear VRAM queued=1 bytes=24883200 reused=0"
        let fifth = "P010 fifth direct t=3924873 bytes=24883200 count=7"
        XCTAssertEqual(parse(ws(upload)).observed, [.p010])
        XCTAssertTrue(parse(ws(upload + " extra")).observed.isEmpty)
        let marker = parse(ws(fifth), ws("P010 fifth direct t=121 bytes=24883200 count=2"))
        XCTAssertTrue(marker.observed.isEmpty)
        XCTAssertEqual(marker.fifthDirectCount, 7)
        let conf = "NVMTL_P010_LINEAR_VRAM=applevtd"
        let driver = DriverSettings(conf: conf, bootArgs: nil, keys: [VTDPolicy.p010.rawValue, "applevtd"], gpu: GpuHardwareInfo())
        let view = VTDDiagnostics(service: .detected, evidence: marker, driver: driver)
        XCTAssertEqual(view.policies.first { $0.key == .p010 }?.activity, .fifthDirect)
        XCTAssertTrue(view.reportLines.contains { $0.contains("fifthDirectAtSample=7") })
        XCTAssertNil(VTDDiagnostics(service: .detected, evidence: marker, driver: nil).fifthDirectCount)
        for invalid in [ws(fifth, pid: 99), ws(fifth + " extra"), ws(fifth + "0000000000000000000000000"),
                        ws("P010 fifth direct t=1 bytes=24883200 count=0"),
                        event(fifth, sender: UUID(), process: "/System/WindowServer", pid: 21)] {
            XCTAssertNil(parse(invalid).fifthDirectCount)
        }
    }

    func testEveryPresetPreservesWindowServerPolicies() throws {
        let lines = VTDPolicy.allCases.map { "\($0.rawValue)=\($0 == .sweep ? "1" : "applevtd")" }
            + ["NVMTL_P010_MAPPING_PROFILE=dual-pool-ring", "UNMANAGED_FUTURE_KEY=keep"]
        let overrides = lines.dropFirst().joined(separator: "\n")
        var text = "\(lines[0])\n\(DriverCatalog.blockStart)\n\(overrides)\n\(DriverCatalog.blockEnd)\n"
        for preset in DriverPresets.all(for: .ampere) {
            let plan = try ConfigEngine.buildPlan(desiredValues: preset.values, currentConfText: text, currentBootArgs: "")
            text = plan.newConfText ?? text
            XCTAssertEqual(text.split(separator: "\n").map(String.init).filter { lines.contains($0) }, lines)
        }
    }

    func testCountersKeepZeroAndMissingDistinctAndRebaseAsOneInterval() {
        var sample = CounterInterval()
        let drivers = [loaded(driver)]
        sample.record([.waits: 10, .expired: 0, .skipped: 0], at: 1, kexts: drivers)
        XCTAssertNil(sample.seconds)
        sample.record([.waits: 12, .expired: 1, .skipped: 1], at: 3.5, kexts: drivers)
        XCTAssertEqual(sample.seconds, 2.5)
        XCTAssertEqual(sample.changes, [.waits: 2, .expired: 1, .skipped: 1])
        XCTAssertNil(sample.totals[.timeouts])
        sample.record([.waits: 0, .expired: 2, .skipped: 2], at: 4, kexts: drivers)
        XCTAssertTrue(sample.changes.isEmpty)
        sample.record([.waits: 0, .expired: 2, .skipped: 2], at: 5, kexts: drivers)
        XCTAssertEqual(sample.changes[.waits], 0)
        sample.record([.waits: 3, .expired: 2, .skipped: 2], at: 6, kexts: [loaded(driver, tag: 199)])
        XCTAssertNil(sample.seconds)
        sample.record([.waits: 4], at: 7, kexts: [loaded(driver, tag: 199)])
        XCTAssertTrue(sample.changes.isEmpty)
        XCTAssertTrue(sample.reportLines.contains { $0.contains("16.667 ms") })
        XCTAssertTrue(sample.reportLines.contains { $0.contains("gpu_timeouts: total=unavailable delta=unavailable") })
    }
}

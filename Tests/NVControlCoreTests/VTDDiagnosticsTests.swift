import XCTest
@testable import NVControlCore

final class VTDDiagnosticsTests: XCTestCase {
    private let boot = UUID()
    private let driver = UUID()
    private let plugin = UUID()
    private let enabled = "NVRM-xnu: DMA remap enabled (system 1 device 0)"
    private let identity = "NVRM-xnu: DMA remap identity (system 0 device 0)"

    private func event(_ message: String, session: UUID? = nil, sender: UUID? = nil,
                       process: String = "/kernel", pid: Int = 0) -> String {
        """
        {"eventMessage":"\(message)","bootUUID":"\((session ?? boot).uuidString)","senderImageUUID":"\((sender ?? driver).uuidString)","processID":\(pid),"processImagePath":"\(process)"}
        """
    }

    private func parse(_ lines: String...) -> VTDEvidence {
        VTDEvidence.parse(lines.joined(separator: "\n"), boot: boot, nvrm: driver, metal: plugin)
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
    func testManualRefreshReplacesCachedWindow() async {
        let queries = Queries()
        let row = event("P010 linear VRAM queued=256 bytes=24883200", sender: plugin,
                        process: "/System/WindowServer", pid: 400)
        let mapping = event(enabled)
        let reader = VTDEvidenceReader {
            let count = await queries.calls
            return .init(driver: mapping, recent: await queries.read(count == 0 ? "" : row))
        }
        let kexts = [loaded(driver)]
        let first = await reader.read(boot: boot, kexts: kexts, metal: plugin)
        let again = await reader.read(boot: boot, kexts: kexts, metal: plugin)
        XCTAssertEqual(first, again)
        XCTAssertTrue(first.observed.isEmpty)
        XCTAssertEqual(first.recentReadable, true)
        XCTAssertNotNil(first.sampledAt)
        let refreshed = await reader.read(boot: boot, kexts: kexts, metal: plugin, force: true)
        XCTAssertEqual(refreshed.observed, [.p010])
        XCTAssertEqual(refreshed.dma, .enabled(system: true, device: false))
        let count = await queries.calls
        XCTAssertEqual(count, 2)
    }

    @MainActor
    func testUnavailableStartupLogPreservesWindowServerEvidence() async {
        let row = event("surface-in linear VRAM completed=1 bytes=33177600",
                        sender: plugin, process: "/System/WindowServer", pid: 22)
        let reader = VTDEvidenceReader { .init(driver: nil, recent: row) }
        let evidence = await reader.read(boot: boot, kexts: [loaded(driver)], metal: plugin)
        XCTAssertEqual(evidence.dma, .unreadable)
        XCTAssertEqual(evidence.observed, [.surface])
        let installed = DriverSettings(conf: "", bootArgs: "", keys: Set(VTDPolicy.allCases.map(\.rawValue) + ["applevtd"]),
                                       gpu: GpuHardwareInfo())
        let state = VTDDiagnostics(service: .detected, evidence: evidence, driver: installed)
        XCTAssertEqual(state.policies.map(\.activity), [.noRecord, .completed, .noRecord])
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
        let currentDriver = DriverSettings(conf: "", bootArgs: "", keys: Set(VTDPolicy.allCases.map(\.rawValue) + ["applevtd"]),
                                           gpu: GpuHardwareInfo())
        let state = VTDDiagnostics(service: .detected, evidence: evidence, driver: currentDriver)
        XCTAssertTrue(state.policies.allSatisfy { $0.activity == .unavailable })
        let old = VTDDiagnostics(service: .detected, evidence: evidence, driver: nil)
        XCTAssertTrue(old.policies.allSatisfy { $0.activity == .unknown })
    }

    func testPoliciesRequirePluginSupportAndIndependentExecutionEvidence() {
        let keys = VTDPolicy.allCases.map(\.rawValue)
        let conf = keys.map { "\($0)=applevtd" }.joined(separator: "\n")
        let driver = DriverSettings(conf: conf, bootArgs: "", keys: Set(keys + ["applevtd"]), gpu: GpuHardwareInfo())
        let old = DriverSettings(conf: conf, bootArgs: "", keys: Set(keys), gpu: GpuHardwareInfo())
        func ws(_ text: String, sender: UUID? = nil) -> String {
            event(text, sender: sender ?? plugin, process: "/Framework/WindowServer", pid: 27)
        }
        let evidence = parse(ws("NVMTL submit ahead delayed assistance ready"),
                             ws("P010 linear VRAM queued=1 bytes=24883200", sender: UUID()),
                             ws("surface-in linear VRAM completed=2 bytes=33177600"))
        let current = VTDDiagnostics(service: .detected, evidence: evidence, driver: driver)
        XCTAssertTrue(current.policies.allSatisfy { $0.value == "applevtd" && $0.condition == .match })
        XCTAssertEqual(current.policies.map(\.activity), [.unknown, .completed, .ready])
        let legacy = VTDDiagnostics(service: .detected, evidence: evidence, driver: old)
        XCTAssertTrue(legacy.policies.allSatisfy { $0.condition == .unknown && $0.activity == .unknown })
        let full = parse(ws("P010 linear VRAM queued=1 bytes=24883200"), ws("NVMTL submit ahead delayed passes=1"))
        let absent = VTDDiagnostics(service: .absent, evidence: full, driver: driver)
        XCTAssertTrue(absent.policies.allSatisfy { $0.condition == .mismatch })
        XCTAssertEqual(absent.policies.map(\.activity), [.queued, .unknown, .assisted])
    }

    func testEveryPresetPreservesReadOnlyVTDPolicies() throws {
        let lines = VTDPolicy.allCases.map { "\($0.rawValue)=applevtd" }
        var text = "\(lines[0])\n\(DriverCatalog.blockStart)\n\(lines[1])\n\(DriverCatalog.blockEnd)\n\(lines[2])\n"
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
        XCTAssertTrue(sample.reportLines.contains { $0.contains("gpu_timeouts: total=unknown delta=unknown") })
    }
}

import Darwin
import Foundation
import IOKit

public enum AppleVTDService: String, Sendable {
    case detected, absent, unreadable

    public static func read() -> Self {
        guard let matching = IOServiceMatching("AppleVTD") else { return .unreadable }
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard result == KERN_SUCCESS, iterator != 0 else { return .unreadable }
        defer { IOObjectRelease(iterator) }
        let service = IOIteratorNext(iterator)
        guard service != 0 else { return IOIteratorIsValid(iterator) != 0 ? .absent : .unreadable }
        IOObjectRelease(service)
        return .detected
    }
}

public enum DMARemap: Equatable, Sendable {
    case enabled(system: Bool, device: Bool)
    case identity
    case unknown
    case conflicting
    case unreadable

    // The log has no PCI identifier. Keep the result at NVRM scope, even on a single GPU.
    static func parse(_ message: String) -> Self {
        switch message.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "NVRM-xnu: DMA remap enabled (system 1 device 0)": return .enabled(system: true, device: false)
        case "NVRM-xnu: DMA remap enabled (system 0 device 1)": return .enabled(system: false, device: true)
        case "NVRM-xnu: DMA remap enabled (system 1 device 1)": return .enabled(system: true, device: true)
        case "NVRM-xnu: DMA remap identity (system 0 device 0)": return .identity
        default: return .unknown
        }
    }

    var report: String {
        switch self {
        case let .enabled(system, device): return "enabled (system \(system ? 1 : 0) device \(device ? 1 : 0))"
        case .identity: return "identity (system 0 device 0)"
        case .unknown: return "unknown"
        case .conflicting: return "unknown (conflicting records)"
        case .unreadable: return "unknown (log unavailable)"
        }
    }
}

public enum VTDPolicy: String, CaseIterable, Sendable {
    case p010 = "NVMTL_P010_LINEAR_VRAM"
    case surface = "NVMTL_SURFIN_LINEAR_VRAM"
    case submit = "NVMTL_WS_AHEAD_THREAD"
    case followup = "NVMTL_WS_FOLLOWUP_SUBMIT"
    case readyBatch = "NVMTL_WS_READY_BATCH"
    case peer = "NVMTL_WS_PEER_SCHEDULED"
    case sweep = "NVMTL_P010_ACTIVE_SWEEP"

    public func isGlobalOverride(_ value: String?) -> Bool {
        (self == .p010 || self == .surface) && value == "1"
    }

    func requested(_ value: String?) -> Bool {
        isGlobalOverride(value) || value == (self == .sweep ? "1" : "applevtd")
    }

    // Only static prerequisites are knowable from the file. Queue ownership,
    // buffer compatibility and callback ordering are checked at submission.
    func blocker(in conf: String, driver: DriverSettings? = nil) -> String? {
        func value(_ key: String) -> String? {
            driver?.windowServerValue(key, in: conf) ?? ConfigEngine.confAssignment(from: conf, key: key)
        }
        // The linear P010 upload and the mapping pool sweep both run through
        // nvmtl_upload_p010_binding. It accepts only the literal "1".
        if self == .sweep, value("NVMTL_P010_MAPPING_PROFILE") != "dual-pool-ring" {
            return "NVMTL_P010_MAPPING_PROFILE"
        }
        if self == .p010 || self == .sweep, value("NVMTL_P010_ASYNC") != "1" { return "NVMTL_P010_ASYNC" }
        switch self {
        case .surface, .p010, .sweep:
            if value("NVMTL_SURFIN_UPLOAD") == "cpu" { return "NVMTL_SURFIN_UPLOAD" }
            if self != .sweep, value("NVMTL_NO_BUFREUSE") != nil { return "NVMTL_NO_BUFREUSE" }
            if self == .surface, value("NVMTL_SURFIN_ORDERED")?.first == "0" { return "NVMTL_SURFIN_ORDERED" }
            return nil
        case .followup, .readyBatch, .peer:
            for key in ["NVMTL_WS_IDLE_SUBMIT", "NVMTL_WS_READY_SUBMIT"] where value(key) != "WindowServer" {
                return key
            }
            if self == .peer {
                if value(Self.readyBatch.rawValue) != "applevtd" { return Self.readyBatch.rawValue }
                if value("NVMTL_WS_INLINE_SCHEDULED") != "WindowServer" { return "NVMTL_WS_INLINE_SCHEDULED" }
            }
            // Even "0" and "trace-marks" select a non-default completion policy.
            if value("NVMTL_WS_WAIT_COMPLETION") != nil { return "NVMTL_WS_WAIT_COMPLETION" }
        case .submit:
            break
        }
        for key in ["NVMTL_ASYNC_COMMIT", "NVMTL_COMMIT_AHEAD"] where value(key)?.first == "0" {
            return key
        }
        if let off = value("NVMTL_G79_OFF"), off.contains("sub") || off.contains("all") {
            return "NVMTL_G79_OFF"
        }
        // One peer must be in flight and another submission must still fit.
        if self != .submit, let limit = value("NVMTL_GSUB_INFLIGHT"), (limit as NSString).integerValue < 2 {
            return "NVMTL_GSUB_INFLIGHT"
        }
        return nil
    }
}

extension SettingDescriptor {
    /// Evaluate the complete proposed file, including changes to other policies.
    /// This is a configuration hint only. Runtime records always read the saved file.
    public func windowServerBlocker(in conf: String, driver: DriverSettings? = nil) -> String? {
        guard let value = driver?.windowServerValue(key, in: conf) ?? ConfigEngine.confAssignment(from: conf, key: key) else { return nil }
        if let policy = VTDPolicy(rawValue: key), policy.requested(value) {
            return policy.blocker(in: conf, driver: driver)
        }
        if key == NVKFenceDiagnostics.key, ["WindowServer", "applevtd"].contains(value),
           ConfigEngine.confAssignment(from: conf, key: "NVRM_EVENT_WAIT")?.first == "0" {
            return "NVRM_EVENT_WAIT"
        }
        return nil
    }
}

public struct VTDDiagnostics: Equatable, Sendable {
    public enum Condition: String, Sendable {
        case match, mismatch, unknown, notRequested, optionNotDetected
    }

    public enum Activity: String, Sendable {
        case queued, completed, ready, wakeRequested, assisted, accepted, batchAccepted, paired
        case fifthDirect, noRecord, unavailable, unknown
    }

    public struct Policy: Equatable, Sendable {
        public let key: VTDPolicy
        public let supported: Bool?
        public let value: String?
        public let automatic: Bool
        public let condition: Condition
        public let blockedBy: String?
        public let activity: Activity
    }

    public let service: AppleVTDService
    public let dma: DMARemap
    public let fence: NVKFenceDiagnostics
    public let readyBatch: VTDEvidence.ReadyBatch?
    public let fifthDirectCount: UInt64?
    public let policies: [Policy]
    public let reservedTail: String?
    public let reservedTailAutomatic: Bool
    public let launch: VTDLaunch?
    public let configReadable: Bool
    public let sampledAt: Date?

    public init(service: AppleVTDService, evidence: VTDEvidence, driver: DriverSettings?) {
        self.service = service
        dma = evidence.dma
        fence = NVKFenceDiagnostics(driver: driver, service: service, activity: evidence.fence, reuse: evidence.fenceReuse)
        readyBatch = driver?.vtdPolicyKeys.contains(.readyBatch) == true ? evidence.readyBatch : nil
        fifthDirectCount = driver?.vtdPolicyKeys.contains(.p010) == true ? evidence.fifthDirectCount : nil
        sampledAt = evidence.sampledAt
        configReadable = driver?.conf != nil
        reservedTail = driver?.conf.flatMap { ConfigEngine.confAssignment(from: $0, key: DriverSettings.reservedTail) }
        reservedTailAutomatic = configReadable && reservedTail == nil && driver?.automaticVTDKeys.contains(DriverSettings.reservedTail) == true
        launch = driver?.automaticVTDKeys.isEmpty == false ? evidence.launch : nil
        policies = VTDPolicy.allCases.map { key in
            let fileValue = driver?.conf.flatMap { ConfigEngine.confAssignment(from: $0, key: key.rawValue) }
            let value = driver?.conf.flatMap { driver?.windowServerValue(key.rawValue, in: $0) }
            let supported = driver.flatMap { snapshot -> Bool? in
                guard snapshot.metalInstalled || !snapshot.vtdPolicyKeys.isEmpty else { return nil }
                return snapshot.vtdPolicyKeys.contains(key)
            }
            let recognized = supported == true
            let condition: Condition
            var blockedBy: String?
            if supported == false {
                condition = .optionNotDetected
            } else if !recognized || driver?.conf == nil {
                condition = .unknown
            } else if !key.requested(value) {
                condition = .notRequested
            } else if let conf = driver?.conf, let blocker = key.blocker(in: conf, driver: driver) {
                blockedBy = blocker
                condition = .mismatch
            } else if value == "applevtd" && service == .unreadable {
                condition = .unknown
            } else if value == "applevtd" && service == .absent {
                condition = .mismatch
            } else {
                condition = .match
            }
            let activity: Activity
            if recognized && evidence.observed.contains(key) {
                switch key {
                case .p010: activity = .queued
                case .surface: activity = .completed
                case .submit: activity = .assisted
                case .followup: activity = .accepted
                case .readyBatch: activity = .batchAccepted
                case .peer: activity = .paired
                case .sweep: activity = .unknown
                }
            } else if recognized && key == .p010 && evidence.fifthDirectCount != nil {
                activity = .fifthDirect
            } else if recognized && key == .submit && evidence.wakeRequested {
                activity = .wakeRequested
            } else if recognized && key == .submit && evidence.assistReady {
                activity = .ready
            } else if recognized, let readable = evidence.recentReadable {
                if !readable { activity = .unavailable }
                else if !evidence.hasWindowServerPID || key == .sweep { activity = .unknown }
                else { activity = .noRecord }
            } else {
                activity = .unknown
            }
            return Policy(key: key, supported: supported, value: fileValue, automatic: fileValue == nil && value == "applevtd",
                          condition: condition, blockedBy: blockedBy, activity: activity)
        }
    }

    var reportLines: [String] {
        var lines = ["AppleVTD service: \(service.rawValue)", "NVRM DMA remap (driver): \(dma.report)",
                     "WindowServer policies (recent log sample, 2 min):"]
        if let sampledAt {
            lines.append("WindowServer log sample taken at " + sampledAt.ISO8601Format())
        }
        for policy in policies {
            let value = policy.value ?? (policy.automatic ? "auto(applevtd)" : configReadable ? "unset" : "unreadable")
            let blocker = policy.blockedBy.map { " | blockedBy=\($0)" } ?? ""
            let label = policy.key.isGlobalOverride(policy.value) ? "global" : (policy.key == .sweep ? "profile" : "AppleVTD")
            var line = "  \(policy.key.rawValue)=\(value) | \(label) condition=\(policy.condition.rawValue)\(blocker) | evidence=\(policy.activity.rawValue)"
            if policy.key == .readyBatch, let readyBatch {
                line += " | processAccepted=\(readyBatch.accepted) | sampledDepth=\(readyBatch.depth)"
            }
            if policy.key == .p010, let fifthDirectCount {
                line += " | fifthDirectAtSample=\(fifthDirectCount)"
            }
            line += " | capability=\(policy.supported.map(String.init) ?? "unavailable")"
            lines.append(line)
        }
        if reservedTailAutomatic || reservedTail != nil {
            lines.append("  \(DriverSettings.reservedTail)=\(reservedTail ?? "auto(applevtd)") | read-only")
        }
        if let launch {
            lines.append("Metal auto at launch: service=\(launch.service) readable=\(launch.readable) configured=\(launch.configured) supplied=\(launch.supplied)")
        }
        lines.append(contentsOf: fence.reportLines(configReadable: configReadable))
        return lines
    }
}

public struct VTDEvidence: Equatable, Sendable {
    public struct ReadyBatch: Equatable, Sendable {
        public let accepted: UInt64
        public let depth: Int
    }

    var readyBatch: ReadyBatch?
    var fifthDirectCount: UInt64?
    var launch: VTDLaunch?
    var hasWindowServerPID = false
    public var dma: DMARemap = .unknown
    public var fence: NVKFenceDiagnostics.Activity = .unverified
    public var fenceReuse: NVKFenceDiagnostics.Activity = .unverified
    public var observed: Set<VTDPolicy> = []
    public var assistReady = false
    public var wakeRequested = false
    public var sampledAt: Date?
    public var recentReadable: Bool?

    struct Event: Decodable {
        let eventMessage: String
        let bootUUID: UUID
        let senderImageUUID: UUID
        let processID: Int
        let processImagePath: String?
        let timestamp: String?
    }

    static func parse(_ lines: String, boot: UUID, nvrm: UUID, metal: UUID?,
                      windowServerPID: Int32? = nil, serverStarted: Date? = nil) -> Self {
        var result = Self()
        result.hasWindowServerPID = (windowServerPID ?? 0) > 0
        var mapping: DMARemap?
        let decoder = JSONDecoder()
        lazy var clock = WindowServerSession.logClock()
        for line in lines.split(separator: "\n") {
            guard let event = try? decoder.decode(Event.self, from: Data(line.utf8)),
                  event.bootUUID == boot else { continue }
            let message = event.eventMessage
            if event.processID == 0, event.senderImageUUID == nvrm, message.hasPrefix("NVRM-xnu: DMA remap ") {
                let value = DMARemap.parse(message)
                mapping = mapping == nil || mapping == value ? value : .conflicting
            } else if let windowServerPID, windowServerPID > 0, event.processID == windowServerPID,
                      event.senderImageUUID == metal,
                      event.processImagePath?.hasSuffix("/WindowServer") == true {
                if let serverStarted, let stamp = event.timestamp {
                    guard let time = clock.date(from: stamp), time >= serverStarted else { continue }
                }
                if message.wholeMatch(of: /P010 linear VRAM queued=[1-9][0-9]* bytes=[1-9][0-9]*(?: reused=[0-9]+)?/) != nil {
                    result.observed.insert(.p010)
                }
                // The fifth UHD lease is recorded separately from a linear VRAM upload.
                if let match = message.wholeMatch(of: /P010 fifth direct t=[1-9][0-9]* bytes=[1-9][0-9]* count=([1-9][0-9]*)/),
                   let count = UInt64(match.1) {
                    result.fifthDirectCount = max(result.fifthDirectCount ?? 0, count)
                }
                if message.wholeMatch(of: /surface-in linear VRAM (?:alias )?completed=[1-9][0-9]* bytes=[1-9][0-9]*/) != nil {
                    result.observed.insert(.surface)
                }
                if message.wholeMatch(of: /NVMTL submit ahead (?:delayed|worker) passes=[1-9][0-9]*/) != nil {
                    result.observed.insert(.submit)
                }
                if let route = message.wholeMatch(of: /event=ws_submit_route pid=([0-9]+) cb=[0-9a-fA-F]+ flags=[0-9]+ pending=[0-9]+ reservations=[0-9]+ parts=[0-9]+ assist=1/),
                   Int32(route.1) == windowServerPID {
                    result.wakeRequested = true
                }
                if message.wholeMatch(of: /(?:NVMTL: )?paired callback on order queue=[1-9][0-9]*/) != nil {
                    result.observed.insert(.peer)
                }
                if let match = message.wholeMatch(of: /NVMTL adjacent submit accepted=([1-9][0-9]*)/),
                   UInt64(match.1) != nil {
                    result.observed.insert(.followup)
                }
                // The acceptance count is cumulative per process. Retain the depth
                // paired with its latest sample even when records arrive out of order.
                if let match = message.wholeMatch(of: /NVMTL ready batch accepted=([1-9][0-9]*) depth=([2-6])/),
                   let count = UInt64(match.1), count == 1 || count.isMultiple(of: 512),
                   count > (result.readyBatch?.accepted ?? 0), let depth = Int(match.2) {
                    result.readyBatch = ReadyBatch(accepted: count, depth: depth)
                    result.observed.insert(.readyBatch)
                }
                if message == "NVMTL submit ahead delayed assistance ready" { result.assistReady = true }
            }
        }
        result.dma = mapping ?? .unknown
        return result
    }
}

/// Only queried when opening System diagnostics or exporting. Coalesce overlapping
/// requests and never reuse records across boots or driver replacements.
public actor VTDEvidenceReader {
    private struct Key: Equatable {
        let boot: UUID
        let gpuRegistryID: UInt64?
        let driver: LoadedKextInfo
        let metal: UUID?
        let server: WindowServerSession?
    }

    struct Logs: Sendable {
        let driver: String?
        let recent: String?
        var serverLaunch: String? = ""
    }

    private var pending: (key: Key, id: UUID, task: Task<VTDEvidence, Never>)?
    private var cached: (key: Key, started: ContinuousClock.Instant, evidence: VTDEvidence)?
    private let query: @Sendable (WindowServerSession?) async -> Logs

    public init() { query = Self.readLogs }

    init(query: @escaping @Sendable () async -> Logs) {
        self.query = { _ in await query() }
    }

    // Filter by PID before log show formats messages from unrelated processes.
    // The parser still verifies boot, image and process lifetime independently.
    static func startupPredicate(server: WindowServerSession?) -> String {
        let kernel = #"processID == 0 AND eventMessage BEGINSWITH "NVRM-xnu: DMA remap ""#
        guard let server else { return kernel }
        return "(\(kernel)) OR (\(launchPredicate(server)))"
    }

    private static func launchPredicate(_ server: WindowServerSession) -> String {
        "processID == \(server.pid) AND (\(NVKFenceDiagnostics.logPredicate) OR eventMessage BEGINSWITH \"NVMTL_VTD_AUTO_V1 \")"
    }

    // NVRM emits the mapping decision during initialization. Avoid scanning hours
    // of WindowServer traffic on a long-running host. A missed record stays unknown.
    private static func startupLogs(server: WindowServerSession?) async -> (driver: String?, serverLaunch: String?) {
        var boot = timeval()
        var length = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &length, nil, 0) == 0, boot.tv_sec > 0 else { return (nil, nil) }
        let start = Date(timeIntervalSince1970: Double(boot.tv_sec))
        async let driver = startupLog(from: start, predicate: startupPredicate(server: server))
        // A restarted WindowServer may have missed the boot window entirely.
        if let server, server.started.timeIntervalSince(start) > 180,
           Date.now.timeIntervalSince(server.started) > 120 {
            let marker = launchPredicate(server)
            let launch = await startupLog(from: server.started, predicate: marker)
            return await (driver, launch)
        }
        return await (driver, "")
    }

    private static func startupLog(from start: Date, predicate: String) async -> String? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let window = ["--start", format.string(from: start), "--end", format.string(from: start.addingTimeInterval(300))]
        let result = await SystemAccess.runProcess(executable: "/usr/bin/log",
            arguments: ["show", "--style", "ndjson", "--predicate", predicate] + window, timeoutSeconds: 10)
        return result.exitCode == 0 ? result.stdout : nil
    }

    private static func readLogs(server: WindowServerSession?) async -> Logs {
        var compositor = """
            (process == "WindowServer" AND sender == "NVMTLDriver" AND
            (eventMessage BEGINSWITH "P010 linear VRAM queued=" OR
             eventMessage BEGINSWITH "P010 fifth direct t=" OR
             eventMessage BEGINSWITH "surface-in linear VRAM completed=" OR
             eventMessage BEGINSWITH "surface-in linear VRAM alias completed=" OR
             eventMessage BEGINSWITH "NVMTL submit ahead delayed " OR
             eventMessage BEGINSWITH "NVMTL submit ahead worker passes=" OR
             (eventMessage BEGINSWITH "event=ws_submit_route " AND eventMessage ENDSWITH " assist=1") OR
             eventMessage BEGINSWITH "NVMTL: paired callback on order queue=" OR
             eventMessage BEGINSWITH "paired callback on order queue=" OR
             eventMessage BEGINSWITH "NVMTL adjacent submit accepted=" OR
             eventMessage BEGINSWITH "NVMTL ready batch accepted="))
            """
        if let server {
            compositor = "(processID == \(server.pid) AND \(compositor)) OR (\(launchPredicate(server)))"
        }
        async let startup = startupLogs(server: server)
        let events = await SystemAccess.runProcess(executable: "/usr/bin/log",
            arguments: ["show", "--style", "ndjson", "--predicate", compositor, "--last", "2m"], timeoutSeconds: 6)
        let records = await startup
        return Logs(driver: records.driver, recent: events.exitCode == 0 ? events.stdout : nil,
                    serverLaunch: records.serverLaunch)
    }

    static func bootSession() -> UUID? {
        var bytes = [UInt8](repeating: 0, count: 64)
        var count = bytes.count
        guard sysctlbyname("kern.bootsessionuuid", &bytes, &count, nil, 0) == 0 else { return nil }
        return UUID(uuidString: String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self))
    }

    public func read(kexts: [LoadedKextInfo], gpu: GpuHardwareInfo? = nil, force: Bool = false) async -> VTDEvidence {
        if let gpu, gpu.nvrmRegistryID == nil { return VTDEvidence() }
        let path = URL(fileURLWithPath: DriverSettings.metal)
        let metal = (try? S3KextInstaller.readMachOUUID(at: path)).flatMap(UUID.init(uuidString:))
        let server = WindowServerSession.current()
        var result = await read(boot: Self.bootSession(), kexts: kexts, metal: metal, server: server,
                                gpuRegistryID: gpu?.nvrmRegistryID, force: force)
        // Recheck only this PID after the asynchronous log read.
        if let server {
            let current = WindowServerSession.current(pid: server.pid)
            if server != current {
                result.fence = .unverified
                result.fenceReuse = .unverified
            }
            let currentMetal = (try? S3KextInstaller.readMachOUUID(at: path)).flatMap(UUID.init(uuidString:))
            if server.started != current?.started || currentMetal != metal {
                result = VTDEvidence(dma: result.dma, fence: result.fence, fenceReuse: result.fenceReuse)
            }
        }
        return result
    }

    func read(boot: UUID?, kexts: [LoadedKextInfo], metal: UUID?, server: WindowServerSession? = nil,
              gpuRegistryID: UInt64? = nil, force: Bool = false) async -> VTDEvidence {
        let matches = kexts.filter { $0.bundleId == "com.nullmoth.NVRM" }
        guard let boot, matches.count == 1, let driver = matches.first,
              let nvrm = UUID(uuidString: driver.uuid) else {
            cached = nil
            pending = nil
            return VTDEvidence()
        }
        let key = Key(boot: boot, gpuRegistryID: gpuRegistryID, driver: driver, metal: metal, server: server)
        if let pending, pending.key == key { return await pending.task.value }
        if !force, let cached, cached.key == key,
           cached.started.duration(to: .now) < .seconds(120) {
            return cached.evidence
        }
        let started = ContinuousClock.now
        let id = UUID()
        let alreadyCalled = cached?.key == key && cached?.evidence.fence == .called
        let alreadyReused = cached?.key == key && cached?.evidence.fenceReuse == .reused
        let task = Task(priority: .utility) { [query] in
            let sampledAt = Date.now
            let logs = await query(server)
            var evidence = VTDEvidence.parse(logs.driver ?? "", boot: boot, nvrm: nvrm, metal: nil)
            if logs.driver == nil { evidence.dma = .unreadable }
            if let server {
                let records = server.activities(in: logs, boot: boot)
                evidence.fence = alreadyCalled ? .called : records.wait
                evidence.fenceReuse = alreadyReused ? .reused : records.reuse
            }
            if let metal {
                if let server {
                    evidence.launch = VTDLaunch.read([logs.driver, logs.serverLaunch, logs.recent], boot: boot, image: metal, server: server)
                }
                evidence.recentReadable = logs.recent != nil
                if let recent = logs.recent {
                    let activity = VTDEvidence.parse(recent, boot: boot, nvrm: nvrm, metal: metal,
                                                     windowServerPID: server?.pid, serverStarted: server?.started)
                    evidence.observed = activity.observed
                    evidence.readyBatch = activity.readyBatch
                    evidence.fifthDirectCount = activity.fifthDirectCount
                    evidence.hasWindowServerPID = activity.hasWindowServerPID
                    evidence.assistReady = activity.assistReady
                    evidence.wakeRequested = activity.wakeRequested
                    evidence.sampledAt = sampledAt
                }
            }
            return evidence
        }
        cached = nil
        pending = (key, id, task)
        let result = await task.value
        if pending?.id == id {
            cached = (key, started, result)
            pending = nil
        }
        return result
    }
}

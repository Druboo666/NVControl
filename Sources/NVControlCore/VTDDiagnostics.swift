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

    // Only file-level prerequisites are knowable here. The short handoff window,
    // reservations and kernel writer marks are checked by WindowServer at submit time.
    fileprivate static func followupBlocker(in conf: String) -> String? {
        func value(_ key: String) -> String? { ConfigEngine.confAssignment(from: conf, key: key) }
        for key in ["NVMTL_WS_IDLE_SUBMIT", "NVMTL_WS_READY_SUBMIT"] where value(key) != "WindowServer" {
            return key
        }
        // Even "0" and "trace-marks" select a non-default completion policy.
        if value("NVMTL_WS_WAIT_COMPLETION") != nil { return "NVMTL_WS_WAIT_COMPLETION" }
        for key in ["NVMTL_ASYNC_COMMIT", "NVMTL_COMMIT_AHEAD"] where value(key)?.first == "0" {
            return key
        }
        if let off = value("NVMTL_G79_OFF"), off.contains("sub") || off.contains("all") {
            return "NVMTL_G79_OFF"
        }
        // One peer must be in flight and another submission must still fit.
        if let limit = value("NVMTL_GSUB_INFLIGHT"), (limit as NSString).integerValue < 2 {
            return "NVMTL_GSUB_INFLIGHT"
        }
        return nil
    }
}

public struct VTDDiagnostics: Equatable, Sendable {
    public enum Condition: String, Sendable {
        case match, mismatch, unknown, notRequested, optionNotDetected
    }

    public enum Activity: String, Sendable {
        case queued, completed, ready, assisted, accepted, noRecord, unavailable, unknown
    }

    public struct Policy: Equatable, Sendable {
        public let key: VTDPolicy
        public let value: String?
        public let condition: Condition
        public let blockedBy: String?
        public let activity: Activity
    }

    public let service: AppleVTDService
    public let dma: DMARemap
    public let fence: NVKFenceDiagnostics
    public let policies: [Policy]
    public let configReadable: Bool
    public let sampledAt: Date?

    public init(service: AppleVTDService, evidence: VTDEvidence, driver: DriverSettings?) {
        self.service = service
        dma = evidence.dma
        fence = NVKFenceDiagnostics(driver: driver, service: service, activity: evidence.fence)
        sampledAt = evidence.sampledAt
        configReadable = driver?.conf != nil
        policies = VTDPolicy.allCases.map { key in
            let value = driver?.conf.flatMap { ConfigEngine.confAssignment(from: $0, key: key.rawValue) }
            let recognized = driver?.vtdPolicyKeys.contains(key) == true
            let condition: Condition
            var blockedBy: String?
            if !recognized && key == .followup && driver?.vtdPolicyKeys.isEmpty == false {
                condition = .optionNotDetected
            } else if !recognized || driver?.conf == nil {
                condition = .unknown
            } else if value != "applevtd" {
                condition = .notRequested
            } else {
                switch service {
                case .detected:
                    if key == .followup, let conf = driver?.conf {
                        blockedBy = VTDPolicy.followupBlocker(in: conf)
                    }
                    condition = blockedBy == nil ? .match : .mismatch
                case .absent: condition = .mismatch
                case .unreadable: condition = .unknown
                }
            }
            let activity: Activity
            if recognized && evidence.observed.contains(key) {
                switch key {
                case .p010: activity = .queued
                case .surface: activity = .completed
                case .submit: activity = .assisted
                case .followup: activity = .accepted
                }
            } else if recognized && key == .submit && evidence.assistReady {
                activity = .ready
            } else if recognized, let readable = evidence.recentReadable {
                activity = readable ? .noRecord : .unavailable
            } else {
                activity = .unknown
            }
            return Policy(key: key, value: value, condition: condition, blockedBy: blockedBy, activity: activity)
        }
    }

    var reportLines: [String] {
        var lines = ["AppleVTD service: \(service.rawValue)", "NVRM DMA remap (driver): \(dma.report)",
                     "WindowServer policies (recent log sample, 2 min):"]
        if let sampledAt {
            lines.append("WindowServer log sample taken at " + sampledAt.ISO8601Format())
        }
        for policy in policies {
            let value = policy.value ?? (configReadable ? "unset" : "unreadable")
            let blocker = policy.blockedBy.map { " | blockedBy=\($0)" } ?? ""
            lines.append("  \(policy.key.rawValue)=\(value) | AppleVTD condition=\(policy.condition.rawValue)\(blocker) | evidence=\(policy.activity.rawValue)")
        }
        lines.append(contentsOf: fence.reportLines(configReadable: configReadable))
        return lines
    }
}

public struct VTDEvidence: Equatable, Sendable {
    public var dma: DMARemap = .unknown
    public var fence: NVKFenceDiagnostics.Activity = .unverified
    public var observed: Set<VTDPolicy> = []
    public var assistReady = false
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

    static func parse(_ lines: String, boot: UUID, nvrm: UUID, metal: UUID?) -> Self {
        var result = Self()
        var mapping: DMARemap?
        let decoder = JSONDecoder()
        for line in lines.split(separator: "\n") {
            guard let event = try? decoder.decode(Event.self, from: Data(line.utf8)),
                  event.bootUUID == boot else { continue }
            let message = event.eventMessage
            if event.processID == 0, event.senderImageUUID == nvrm, message.hasPrefix("NVRM-xnu: DMA remap ") {
                let value = DMARemap.parse(message)
                mapping = mapping == nil || mapping == value ? value : .conflicting
            } else if event.processID > 0, event.senderImageUUID == metal,
                      event.processImagePath?.hasSuffix("/WindowServer") == true {
                if message.wholeMatch(of: /P010 linear VRAM queued=[1-9][0-9]* bytes=[1-9][0-9]*/) != nil {
                    result.observed.insert(.p010)
                }
                if message.wholeMatch(of: /surface-in linear VRAM completed=[1-9][0-9]* bytes=[1-9][0-9]*/) != nil {
                    result.observed.insert(.surface)
                }
                if message.wholeMatch(of: /NVMTL submit ahead delayed passes=[1-9][0-9]*/) != nil {
                    result.observed.insert(.submit)
                }
                if let match = message.wholeMatch(of: /NVMTL adjacent submit accepted=([1-9][0-9]*)/),
                   UInt64(match.1) != nil {
                    result.observed.insert(.followup)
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
        let driver: LoadedKextInfo
        let metal: UUID?
        let server: NVKWindowServer?
    }

    struct Logs: Sendable {
        let driver: String?
        let recent: String?
        var serverLaunch: String? = ""
    }

    private var pending: (key: Key, id: UUID, task: Task<VTDEvidence, Never>)?
    private var cached: (key: Key, started: ContinuousClock.Instant, evidence: VTDEvidence)?
    private let query: @Sendable (NVKWindowServer?) async -> Logs

    public init() { query = Self.readLogs }

    init(query: @escaping @Sendable () async -> Logs) {
        self.query = { _ in await query() }
    }

    // NVRM emits the mapping decision during initialization. Avoid scanning hours
    // of WindowServer traffic on a long-running host. A missed record stays unknown.
    private static func startupLogs(server: NVKWindowServer?) async -> (driver: String?, serverLaunch: String?) {
        var boot = timeval()
        var length = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &length, nil, 0) == 0, boot.tv_sec > 0 else { return (nil, nil) }
        let start = Date(timeIntervalSince1970: Double(boot.tv_sec))
        let kernel = #"process == "kernel" AND eventMessage BEGINSWITH "NVRM-xnu: DMA remap ""#
        let marker = #"eventMessage == "\#(NVKFenceDiagnostics.marker)""#
        let predicate = server == nil ? kernel : "(\(kernel)) OR \(marker)"
        async let driver = startupLog(from: start, predicate: predicate)
        // A restarted WindowServer may have missed the boot window entirely.
        if let server, server.started.timeIntervalSince(start) > 180,
           Date.now.timeIntervalSince(server.started) > 120 {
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

    private static func readLogs(server: NVKWindowServer?) async -> Logs {
        var compositor = """
            (process == "WindowServer" AND sender == "NVMTLDriver" AND
            (eventMessage BEGINSWITH "P010 linear VRAM queued=" OR
             eventMessage BEGINSWITH "surface-in linear VRAM completed=" OR
             eventMessage BEGINSWITH "NVMTL submit ahead delayed " OR
             eventMessage BEGINSWITH "NVMTL adjacent submit accepted="))
            """
        if server != nil { compositor += #" OR eventMessage == "\#(NVKFenceDiagnostics.marker)""# }
        async let startup = startupLogs(server: server)
        let events = await SystemAccess.runProcess(executable: "/usr/bin/log",
            arguments: ["show", "--style", "ndjson", "--predicate", compositor, "--last", "2m"], timeoutSeconds: 6)
        let records = await startup
        return Logs(driver: records.driver, recent: events.exitCode == 0 ? events.stdout : nil,
                    serverLaunch: records.serverLaunch)
    }

    private static func bootSession() -> UUID? {
        var bytes = [UInt8](repeating: 0, count: 64)
        var count = bytes.count
        guard sysctlbyname("kern.bootsessionuuid", &bytes, &count, nil, 0) == 0 else { return nil }
        return UUID(uuidString: String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self))
    }

    public func read(kexts: [LoadedKextInfo], force: Bool = false) async -> VTDEvidence {
        let path = URL(fileURLWithPath: DriverSettings.metal)
        let metal = (try? S3KextInstaller.readMachOUUID(at: path)).flatMap(UUID.init(uuidString:))
        let server = NVKWindowServer.current()
        var result = await read(boot: Self.bootSession(), kexts: kexts, metal: metal, server: server, force: force)
        if result.fence == .called, server != NVKWindowServer.current() { result.fence = .unverified }
        return result
    }

    func read(boot: UUID?, kexts: [LoadedKextInfo], metal: UUID?, server: NVKWindowServer? = nil,
              force: Bool = false) async -> VTDEvidence {
        let matches = kexts.filter { $0.bundleId == "com.nullmoth.NVRM" }
        guard let boot, matches.count == 1, let driver = matches.first,
              let nvrm = UUID(uuidString: driver.uuid) else {
            cached = nil
            pending = nil
            return VTDEvidence()
        }
        let key = Key(boot: boot, driver: driver, metal: metal, server: server)
        if let pending, pending.key == key { return await pending.task.value }
        if !force, let cached, cached.key == key,
           cached.started.duration(to: .now) < .seconds(120) {
            return cached.evidence
        }
        let started = ContinuousClock.now
        let id = UUID()
        let alreadyCalled = cached?.key == key && cached?.evidence.fence == .called
        let task = Task(priority: .utility) { [query] in
            let sampledAt = Date.now
            let logs = await query(alreadyCalled ? nil : server)
            var evidence = VTDEvidence.parse(logs.driver ?? "", boot: boot, nvrm: nvrm, metal: nil)
            if logs.driver == nil { evidence.dma = .unreadable }
            if let server {
                evidence.fence = alreadyCalled ? .called : server.activity(in: logs, boot: boot)
            }
            if let metal {
                evidence.recentReadable = logs.recent != nil
                if let recent = logs.recent {
                    let activity = VTDEvidence.parse(recent, boot: boot, nvrm: nvrm, metal: metal)
                    evidence.observed = activity.observed
                    evidence.assistReady = activity.assistReady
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

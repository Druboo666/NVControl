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
}

public struct VTDDiagnostics: Equatable, Sendable {
    public enum Condition: String, Sendable {
        case match, mismatch, unknown, notRequested
    }

    public enum Activity: String, Sendable {
        case queued, completed, ready, assisted, unknown
    }

    public struct Policy: Equatable, Sendable {
        public let key: VTDPolicy
        public let value: String?
        public let condition: Condition
        public let activity: Activity
    }

    public let service: AppleVTDService
    public let dma: DMARemap
    public let policies: [Policy]
    public let configReadable: Bool

    public init(service: AppleVTDService, evidence: VTDEvidence, driver: DriverSettings?) {
        self.service = service
        dma = evidence.dma
        configReadable = driver?.conf != nil
        policies = VTDPolicy.allCases.map { key in
            let value = driver?.conf.flatMap { ConfigEngine.confGetAny(from: $0, key: key.rawValue) }
            let recognized = driver?.vtdPolicyKeys.contains(key) == true
            let condition: Condition
            if !recognized || driver?.conf == nil { condition = .unknown }
            else if value != "applevtd" { condition = .notRequested }
            else {
                switch service {
                case .detected: condition = .match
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
                }
            } else if recognized && key == .submit && evidence.assistReady {
                activity = .ready
            } else {
                activity = .unknown
            }
            return Policy(key: key, value: value, condition: condition, activity: activity)
        }
    }

    var reportLines: [String] {
        var lines = ["AppleVTD service: \(service.rawValue)", "NVRM DMA remap (driver): \(dma.report)",
                     "WindowServer policies (recent log sample, 2 min):"]
        for policy in policies {
            let value = policy.value ?? (configReadable ? "unset" : "unreadable")
            lines.append("  \(policy.key.rawValue)=\(value) | AppleVTD condition=\(policy.condition.rawValue) | evidence=\(policy.activity.rawValue)")
        }
        return lines
    }
}

public struct VTDEvidence: Equatable, Sendable {
    public var dma: DMARemap = .unknown
    public var observed: Set<VTDPolicy> = []
    public var assistReady = false

    private struct Event: Decodable {
        let eventMessage: String
        let bootUUID: UUID
        let senderImageUUID: UUID
        let processID: Int
        let processImagePath: String?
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
    }

    private var cached: (key: Key, started: ContinuousClock.Instant, task: Task<VTDEvidence, Never>)?
    private let query: @Sendable () async -> String?

    public init() { query = Self.readLogs }

    init(query: @escaping @Sendable () async -> String?) {
        self.query = query
    }

    // NVRM emits the mapping decision during initialization. Avoid scanning hours
    // of WindowServer traffic on a long-running host. A missed record stays unknown.
    private static func readLogs() async -> String? {
        var boot = timeval()
        var length = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &length, nil, 0) == 0, boot.tv_sec > 0 else { return nil }
        let start = Date(timeIntervalSince1970: Double(boot.tv_sec))
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let window = ["--start", format.string(from: start), "--end", format.string(from: start.addingTimeInterval(300))]
        let kernel = #"process == "kernel" AND eventMessage BEGINSWITH "NVRM-xnu: DMA remap ""#
        let compositor = """
            process == "WindowServer" AND sender == "NVMTLDriver" AND
            (eventMessage BEGINSWITH "P010 linear VRAM queued=" OR
             eventMessage BEGINSWITH "surface-in linear VRAM completed=" OR
             eventMessage BEGINSWITH "NVMTL submit ahead delayed ")
            """
        let arguments = ["show", "--style", "ndjson", "--predicate"]
        async let mapping = SystemAccess.runProcess(executable: "/usr/bin/log",
            arguments: arguments + [kernel] + window, timeoutSeconds: 10)
        async let recent = SystemAccess.runProcess(executable: "/usr/bin/log",
            arguments: arguments + [compositor, "--last", "2m"], timeoutSeconds: 6)
        let (driver, events) = await (mapping, recent)
        guard driver.exitCode == 0 else { return nil }
        return driver.stdout + "\n" + (events.exitCode == 0 ? events.stdout : "")
    }

    private static func bootSession() -> UUID? {
        var bytes = [UInt8](repeating: 0, count: 64)
        var count = bytes.count
        guard sysctlbyname("kern.bootsessionuuid", &bytes, &count, nil, 0) == 0 else { return nil }
        return UUID(uuidString: String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self))
    }

    public func read(kexts: [LoadedKextInfo]) async -> VTDEvidence {
        let path = URL(fileURLWithPath: DriverSettings.metal)
        let metal = (try? S3KextInstaller.readMachOUUID(at: path)).flatMap(UUID.init(uuidString:))
        return await read(boot: Self.bootSession(), kexts: kexts, metal: metal)
    }

    func read(boot: UUID?, kexts: [LoadedKextInfo], metal: UUID?) async -> VTDEvidence {
        let matches = kexts.filter { $0.bundleId == "com.nullmoth.NVRM" }
        guard let boot, matches.count == 1, let driver = matches.first,
              let nvrm = UUID(uuidString: driver.uuid) else {
            cached = nil
            return VTDEvidence()
        }
        let key = Key(boot: boot, driver: driver, metal: metal)
        if let cached, cached.key == key, cached.started.duration(to: .now) < .seconds(300) {
            return await cached.task.value
        }
        let task = Task(priority: .utility) { [query] in
            guard let output = await query() else { return VTDEvidence(dma: .unreadable) }
            return VTDEvidence.parse(output, boot: boot, nvrm: nvrm, metal: metal)
        }
        cached = (key, .now, task)
        return await task.value
    }
}

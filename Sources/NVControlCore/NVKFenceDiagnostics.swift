import Darwin
import Foundation

/// This option is evaluated once per process by NVK, independently of NVMTL's
/// two-minute counters. The file can change after the process starts.
public struct NVKFenceDiagnostics: Equatable, Sendable {
    public static let key = "NVRM_EVENT_FENCE_SLEEP"
    static let marker = "NVK binary fence event wait armed"
    static let reuseMarker = "NVK adjacent binary fence event count reused"
    static let logPredicate = #"(eventMessage == "\#(marker)" OR eventMessage == "\#(reuseMarker)")"#

    public enum Condition: String, Sendable {
        case defaultOff, off, matched, serviceAbsent, otherProcess, eventWaitDisabled, optionNotDetected, unknown
    }

    public enum Activity: String, Sendable {
        case called, reused, noRecord, stale, otherProcess, unverified, unavailable
    }

    public let value: String?
    public let condition: Condition
    public let activity: Activity
    public let reuse: Activity
    public let waitSupported: Bool?
    public let reuseSupported: Bool?
    public let automatic: Bool

    init(driver: DriverSettings?, service: AppleVTDService, activity: Activity, reuse: Activity = .unverified) {
        self.activity = activity
        self.reuse = reuse
        waitSupported = driver?.nvkFenceSupported
        reuseSupported = driver?.nvkReuseSupported
        value = driver?.conf.flatMap { ConfigEngine.confAssignment(from: $0, key: Self.key) }
        automatic = driver?.conf != nil && value == nil && driver?.automaticVTDKeys.contains(Self.key) == true
        guard let conf = driver?.conf, let supported = driver?.nvkFenceSupported else {
            condition = .unknown
            return
        }
        guard supported else {
            condition = .optionNotDetected
            return
        }
        guard let value = driver?.windowServerValue(Self.key, in: conf), !value.isEmpty else {
            condition = .defaultOff
            return
        }
        if value == "0" {
            condition = .off
        } else if ConfigEngine.confAssignment(from: conf, key: "NVRM_EVENT_WAIT")?.first == "0" {
            condition = .eventWaitDisabled
        } else if value == "applevtd" {
            switch service {
            case .detected: condition = .matched
            case .absent: condition = .serviceAbsent
            case .unreadable: condition = .unknown
            }
        } else {
            condition = value == "WindowServer" ? .matched : .otherProcess
        }
    }

    func reportLines(configReadable: Bool) -> [String] {
        let setting = value ?? (automatic ? "auto(applevtd)" : configReadable ? "unset" : "unreadable")
        let blocker = condition == .eventWaitDisabled ? " | blockedBy=NVRM_EVENT_WAIT" : ""
        return [
            "NVK single binary graphics fence (current WindowServer):",
            "  \(Self.key)=\(setting) | condition=\(condition.rawValue)\(blocker) | eventMethod=\(activity.rawValue)",
            "  waitCapability=\(waitSupported.map(String.init) ?? "unavailable") | reuseCapability=\(reuseSupported.map(String.init) ?? "unavailable") | eventCountReuse=\(reuse.rawValue)",
            "  The marker records a successful timed call. Blocking duration and performance are unmeasured."
        ]
    }
}

/// Metal diagnostics can still identify WindowServer if NVK is unavailable.
struct WindowServerSession: Equatable, Sendable {
    let pid: Int32
    let started: Date
    let nvkImage: UUID?

    func activities(in logs: VTDEvidenceReader.Logs, boot: UUID) -> (wait: NVKFenceDiagnostics.Activity, reuse: NVKFenceDiagnostics.Activity) {
        guard let nvkImage else { return (.unverified, .unverified) }
        let segments = [logs.driver, logs.serverLaunch, logs.recent]
        let decoder = JSONDecoder()
        let clock = Self.logClock()
        var verified: Set<String> = []
        var stale: Set<String> = []
        var otherProcess: Set<String> = []
        var unverifiable: Set<String> = []
        let markers = [NVKFenceDiagnostics.marker, NVKFenceDiagnostics.reuseMarker]
        for text in segments.compactMap({ $0 }) {
            for line in text.split(separator: "\n") where line.contains("NVK ") {
                guard let event = try? decoder.decode(VTDEvidence.Event.self, from: Data(line.utf8)) else {
                    for marker in markers where line.contains(marker) { unverifiable.insert(marker) }
                    continue
                }
                let marker = event.eventMessage
                guard markers.contains(marker) else { continue }
                // The unified log can cache an old filename such as signed.dylib.
                // Validate the Mach-O identity instead of trusting senderImagePath.
                guard event.bootUUID == boot, event.senderImageUUID == nvkImage else {
                    stale.insert(marker)
                    continue
                }
                if let path = event.processImagePath, (path as NSString).lastPathComponent != "WindowServer" {
                    otherProcess.insert(marker)
                    continue
                }
                guard event.processID == pid else {
                    if event.processImagePath == nil { unverifiable.insert(marker) } else { stale.insert(marker) }
                    continue
                }
                guard let timestamp = event.timestamp, let time = clock.date(from: timestamp) else {
                    unverifiable.insert(marker)
                    continue
                }
                guard time >= started else {
                    stale.insert(marker)
                    continue
                }
                verified.insert(marker)
            }
        }
        func result(_ marker: String, success: NVKFenceDiagnostics.Activity) -> NVKFenceDiagnostics.Activity {
            if verified.contains(marker) { return success }
            if unverifiable.contains(marker) { return .unverified }
            if segments.contains(nil) { return .unavailable }
            if stale.contains(marker) { return .stale }
            if otherProcess.contains(marker) { return .otherProcess }
            return .noRecord
        }
        return (result(NVKFenceDiagnostics.marker, success: .called),
                result(NVKFenceDiagnostics.reuseMarker, success: .reused))
    }

    static func logClock() -> DateFormatter {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSxx"
        return clock
    }

    static func current(pid: Int32? = nil) -> Self? {
        let url = URL(fileURLWithPath: DriverSettings.nvk)
        let image = (try? S3KextInstaller.readMachOUUID(at: url)).flatMap(UUID.init(uuidString:))

        var mib: [Int32] = [CTL_KERN, KERN_PROC, pid == nil ? KERN_PROC_ALL : KERN_PROC_PID, pid ?? 0]
        var length = 0
        guard sysctl(&mib, 4, nil, &length, nil, 0) == 0, length > 0 else { return nil }
        let stride = MemoryLayout<kinfo_proc>.stride
        var processes = [kinfo_proc](repeating: kinfo_proc(), count: pid == nil ? length / stride + 64 : 1)
        length = processes.count * stride
        let status = processes.withUnsafeMutableBytes { sysctl(&mib, 4, $0.baseAddress, &length, nil, 0) }
        guard status == 0 else { return nil }
        var found: Self?
        for entry in processes.prefix(length / stride) {
            let process = entry.kp_proc
            let isServer = withUnsafeBytes(of: process.p_comm) {
                $0.prefix { $0 != 0 }.elementsEqual("WindowServer".utf8)
            }
            guard isServer else { continue }
            let stamp = process.p_un.__p_starttime
            guard found == nil, process.p_pid > 0, stamp.tv_sec > 0 else { return nil }
            let seconds = Double(stamp.tv_sec) + Double(stamp.tv_usec) / 1_000_000
            found = Self(pid: process.p_pid, started: Date(timeIntervalSince1970: seconds), nvkImage: image)
        }
        return found
    }
}

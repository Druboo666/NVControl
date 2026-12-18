import Foundation

public enum GpuArchitecture: String, Sendable {
    case turing = "Turing (RTX 20 / GTX 16)"
    case ampere = "Ampere (RTX 30)"
    case ada = "Ada Lovelace (RTX 40)"
    case hopper = "Hopper"
    case blackwell = "Blackwell (RTX 50)"
    case unknown = "NVIDIA GPU"

    public var supportsGDQ: Bool {
        switch self {
        case .ampere, .ada, .blackwell: return true
        case .turing, .hopper, .unknown: return false
        }
    }

    public static func detect(from name: String) -> GpuArchitecture {
        let u = name.uppercased()
        if u.contains("5090") || u.contains("5080") || u.contains("5070") || u.contains("5060") || u.contains("5050")
            || u.contains("GB2") || u.contains("BLACKWELL") || u.contains("RTX PRO") {
            return .blackwell
        }
        if u.contains("4090") || u.contains("4080") || u.contains("4070") || u.contains("4060") || u.contains("4050")
            || u.contains("AD1") || u.contains("ADA") || u.contains("L40") || u.contains("L4 ") {
            return .ada
        }
        if u.contains("3090") || u.contains("3080") || u.contains("3070") || u.contains("3060") || u.contains("3050")
            || u.contains("GA1") || u.contains("AMPERE")
            || u.contains("A500") || u.contains("A1000") || u.contains("A2000") || u.contains("A3000") || u.contains("A4000")
            || u.contains("A4500") || u.contains("A5000") || u.contains("A5500") || u.contains("A6000") {
            return .ampere
        }
        if u.contains("2080") || u.contains("2070") || u.contains("2060") || u.contains("1660") || u.contains("1650") || u.contains("1630")
            || u.contains("TU1") || u.contains("TURING") || u.contains("TITAN RTX") || u.contains("QUADRO RTX") || u.contains("QUADRO T")
            || u.contains("T400") || u.contains("T500") || u.contains("T550") || u.contains("T600")
            || u.contains("T1000") || u.contains("T1200") || u.contains("T2000") {
            return .turing
        }
        if u.contains("H100") || u.contains("H200") || u.contains("GH1") || u.contains("HOPPER") {
            return .hopper
        }
        return .unknown
    }

    public static func detectHasTensorCores(from name: String) -> Bool {
        let u = name.uppercased()
        if u.contains("GTX 16") || u.contains("1660") || u.contains("1650") || u.contains("1630")
            || u.contains("TU116") || u.contains("TU117")
            || u.contains("QUADRO T")
            || u.contains("T400") || u.contains("T500") || u.contains("T550") || u.contains("T600")
            || u.contains("T1000") || u.contains("T1200") || u.contains("T2000") {
            return false
        }
        return true
    }
}

public struct ThrottleReason: Identifiable, Hashable, Sendable {
    public let mask: UInt32
    public let label: String
    public let isWarning: Bool

    public var id: UInt32 { mask }
}

public enum TelemetrySource: String, Equatable, Sendable, Codable {
    case none
    case iokit
    case rusd
}

public struct SmiSnapshot: Equatable, Sendable, Codable {
    public var temperatureC: Double?
    public var powerW: Double?
    public var powerLimitRequestedW: Double?
    public var powerLimitEnforcedW: Double?
    public var graphicsClockMHz: Int?
    public var graphicsTargetMHz: Int?
    public var memoryClockMHz: Int?
    public var memoryTargetMHz: Int?
    public var videoClockMHz: Int?
    public var smClockMHz: Int?
    public var pstate: String?
    public var gpuUtilPct: Int?
    public var memoryUtilPct: Int?
    public var nvencUtilPct: Int?
    public var nvdecUtilPct: Int?
    public var throttleMask: UInt32?
    public var fanRPM: Int?
    public var tgpSummary: String?
    public var available: Bool = false
    public var source: TelemetrySource = .none

    public init() {}

    public func merged(withFallback fallback: SmiSnapshot) -> SmiSnapshot {
        var out = self
        if out.temperatureC == nil { out.temperatureC = fallback.temperatureC }
        if out.powerW == nil { out.powerW = fallback.powerW }
        if out.powerLimitRequestedW == nil { out.powerLimitRequestedW = fallback.powerLimitRequestedW }
        if out.powerLimitEnforcedW == nil { out.powerLimitEnforcedW = fallback.powerLimitEnforcedW }
        if out.graphicsClockMHz == nil { out.graphicsClockMHz = fallback.graphicsClockMHz }
        if out.graphicsTargetMHz == nil { out.graphicsTargetMHz = fallback.graphicsTargetMHz }
        if out.memoryClockMHz == nil { out.memoryClockMHz = fallback.memoryClockMHz }
        if out.memoryTargetMHz == nil { out.memoryTargetMHz = fallback.memoryTargetMHz }
        if out.videoClockMHz == nil { out.videoClockMHz = fallback.videoClockMHz }
        if out.smClockMHz == nil { out.smClockMHz = fallback.smClockMHz }
        if out.pstate == nil { out.pstate = fallback.pstate }
        if out.gpuUtilPct == nil { out.gpuUtilPct = fallback.gpuUtilPct }
        if out.memoryUtilPct == nil { out.memoryUtilPct = fallback.memoryUtilPct }
        if out.nvencUtilPct == nil { out.nvencUtilPct = fallback.nvencUtilPct }
        if out.nvdecUtilPct == nil { out.nvdecUtilPct = fallback.nvdecUtilPct }
        if out.throttleMask == nil { out.throttleMask = fallback.throttleMask }
        if out.fanRPM == nil { out.fanRPM = fallback.fanRPM }
        if out.tgpSummary == nil { out.tgpSummary = fallback.tgpSummary }
        out.available = self.available || fallback.available
        if self.source == .rusd || fallback.source == .rusd {
            out.source = .rusd
        } else if out.available {
            out.source = .iokit
        } else {
            out.source = .none
        }
        return out
    }

    public var decodedThrottleReasons: [ThrottleReason] {
        guard let mask = throttleMask, mask != 0 else { return [] }
        let table: [(UInt32, String, Bool)] = [
            (0x0001, "GPU Idle", false),
            (0x0002, "App Clocks", false),
            (0x0004, "SW Power Cap", false),
            (0x0008, "HW Slowdown", true),
            (0x0010, "Sync Boost", false),
            (0x0020, "SW Thermal", true),
            (0x0040, "HW Thermal", true),
            (0x0080, "HW Power Brake", true),
            (0x0100, "Display Clock", false)
        ]
        var list = table.compactMap { bit, name, warn in
            (mask & bit) != 0 ? ThrottleReason(mask: bit, label: name, isWarning: warn) : nil
        }
        if list.isEmpty {
            list.append(ThrottleReason(mask: mask, label: String(format: "0x%x", mask), isWarning: false))
        }
        return list
    }
}

public struct KernelTelemetry: Equatable, Sendable {
    public var hasWiredReading = false
    public var hasHealthReadings = false
    public var hasVRAMReading = false
    public var hasSwapReading = false
    public var wiredPages: UInt64 = 0
    public var peakWiredPages: UInt64 = 0
    public var capWiredPages: UInt64 = 0
    public var refusedWiredAllocs: UInt64 = 0
    public var displayCounters: [DisplayCounter: UInt64] = [:]
    public var displayPolicy = DisplayPolicy()
    public var surfaceGpuTimeouts: UInt64 {
        get { displayCounters[.timeouts] ?? 0 }
        set { displayCounters[.timeouts] = newValue }
    }
    public var surfaceGpuWaits: UInt64 {
        get { displayCounters[.waits] ?? 0 }
        set { displayCounters[.waits] = newValue }
    }
    var measuredWaitMaxUs: UInt64?
    public var surfaceGpuWaitMaxUs: UInt64 {
        get { measuredWaitMaxUs ?? 0 }
        set { measuredWaitMaxUs = newValue }
    }
    public var vramMappedBytes: UInt64 = 0
    public var vramBudgetBytes: UInt64 = 0
    public var vramDisplayBytes: UInt64 = 0
    public var flipCount: UInt64 = 0
    public var flipUsSum: UInt64 = 0
    public var flipUsMax: UInt64 = 0
    public var vramPrezeroHits: UInt64 = 0
    public var vramPrezeroMisses: UInt64 = 0
    public var vramPrezeroPoolBytes: UInt64 = 0
    public var swapUsedMB: Double = 0
    public var swapTotalMB: Double = 0
    public var tgpPresent: Bool = false
    public var tgpEnabled: Bool = false
    public var tgpStateOn: Bool = false
    public var tgpOnAC: Bool = false

    public init() {}

    public var wiredMiB: Double { Double(wiredPages * 4096) / (1024.0 * 1024.0) }
    public var peakWiredMiB: Double { Double(peakWiredPages * 4096) / (1024.0 * 1024.0) }
    public var capWiredMiB: Double { Double(capWiredPages * 4096) / (1024.0 * 1024.0) }
    public var vramMappedMiB: Double { Double(vramMappedBytes) / (1024.0 * 1024.0) }
    public var vramBudgetMiB: Double { Double(vramBudgetBytes) / (1024.0 * 1024.0) }
    public var avgFlipUs: Double { flipCount > 0 ? Double(flipUsSum) / Double(flipCount) : 0 }
    public var vramPrezeroPoolMiB: Double { Double(vramPrezeroPoolBytes) / (1024.0 * 1024.0) }
    public var vramPrezeroHitRatePct: Double {
        let total = vramPrezeroHits + vramPrezeroMisses
        return total > 0 ? (Double(vramPrezeroHits) / Double(total)) * 100.0 : 0
    }
}

public struct LoadedKextInfo: Identifiable, Equatable, Sendable {
    public let bundleId: String
    public let version: String
    public let uuid: String
    public let loadTag: UInt32?

    public var id: String { bundleId }

    public init(bundleId: String, version: String, uuid: String, loadTag: UInt32? = nil) {
        self.bundleId = bundleId
        self.version = version
        self.uuid = uuid
        self.loadTag = loadTag
    }
}

public struct NullMothGameModeStatus: Equatable, Sendable {
    public static let policyScriptPath = "/Library/NullMoth/gamemode/nullmoth-gamemode-policy.py"
    public static let daemonPlistPath = "/Library/LaunchDaemons/com.nullmoth.gamemode.plist"
    public static let daemonLabel = "com.nullmoth.gamemode"
    public static let indicatorPlistPath = "/Library/LaunchAgents/com.nullmoth.gamemode.indicator.plist"
    public static let indicatorLabel = "com.nullmoth.gamemode.indicator"
    public static let activeMarkerPath = "/Library/NullMoth/gamemode-active"

    public var serviceInstalled: Bool = false
    public var daemonPlistExists: Bool = false
    public var indicatorPlistExists: Bool = false
    public var daemonLoaded: Bool = false
    public var indicatorLoaded: Bool = false
    public var gameCurrentlyActive: Bool = false

    public var isAnyServiceRunning: Bool {
        daemonLoaded || indicatorLoaded
    }

    public init(
        serviceInstalled: Bool = false,
        daemonPlistExists: Bool = false,
        indicatorPlistExists: Bool = false,
        daemonLoaded: Bool = false,
        indicatorLoaded: Bool = false,
        gameCurrentlyActive: Bool = false
    ) {
        self.serviceInstalled = serviceInstalled
        self.daemonPlistExists = daemonPlistExists
        self.indicatorPlistExists = indicatorPlistExists
        self.daemonLoaded = daemonLoaded
        self.indicatorLoaded = indicatorLoaded
        self.gameCurrentlyActive = gameCurrentlyActive
    }
}

public struct Bar1Info: Equatable, Sendable {
    public enum RuntimeState: String, Sendable {
        case active, supported, unavailable, unknown
    }

    public enum FirmwareState: String, Sendable {
        case enabled = "on"
        case disabled = "off"
        case unavailable = "none"
        case unknown
    }

    // NVRM can resize BAR1 after firmware handoff. Only the live window
    // determines how much memory the application's presets can map.
    public var sizeMB: Int?
    /// Final CPU physical address of BAR1, in bytes. Independent of DMA mappings.
    public var physicalAddress: UInt64?
    /// Driver evidence of a PCI window at or above 4 GiB, independent of ReBAR.
    public var above4G: Bool?
    public var firmwareState: FirmwareState = .unknown
    public var firmwareMB: Int?
    public var maximumMB: Int?
    public var hasRebarCapability: Bool?

    private static let smallWindowLimitMB = 256

    var isSmall: Bool {
        guard let sizeMB else { return false }
        return sizeMB > 0 && sizeMB <= Self.smallWindowLimitMB
    }

    public var runtimeState: RuntimeState {
        guard let hasRebarCapability else { return .unknown }
        guard hasRebarCapability else { return .unavailable }
        guard let sizeMB, sizeMB > Self.smallWindowLimitMB else { return .supported }
        return .active
    }

    public var driverExpansion: String? {
        guard runtimeState == .active, let firmwareMB, let sizeMB, firmwareMB < sizeMB,
              let before = Self.formatSize(firmwareMB), let after = sizeLabel else { return nil }
        return "\(before) → \(after)"
    }

    public var sizeLabel: String? { Self.formatSize(sizeMB) }
    public var addressLabel: String? {
        guard let physicalAddress, physicalAddress != 0 else { return nil }
        return "0x" + String(physicalAddress, radix: 16, uppercase: true)
    }
    public var maximumLabel: String? { Self.formatSize(maximumMB) }

    private static func formatSize(_ mb: Int?) -> String? {
        guard let mb, mb > 0 else { return nil }
        return mb.isMultiple(of: 1024) ? "\(mb / 1024) GiB" : "\(mb) MiB"
    }
}

public struct GpuHardwareInfo: Equatable, Sendable {
    /// The selected Metal registry ID after checking its NVAccel/NVRM service and PCI parent.
    public internal(set) var nvrmRegistryID: UInt64?
    public var name: String = "NVIDIA GPU"
    public var architecture: GpuArchitecture = .unknown
    /// Metal's recommendedMaxWorkingSetSize: a per-app budget, NOT the card's VRAM size.
    public var recommendedVramMB: Int = 0
    /// Physical VRAM reported by the driver in the IORegistry (VRAM,totalMB / vramTotalBytes).
    public var totalVramMB: Int = 0
    public var bar1 = Bar1Info()
    public var bar1SizeMB: Int? {
        get { bar1.sizeMB }
        set { bar1.sizeMB = newValue }
    }
    public var hasTensorCores: Bool = true
    public var hasUnifiedMemory: Bool = false
    public var metalDetected: Bool = false
    public var supportsRaytracing: Bool = false
    public var dlssInstalled: Bool = false
    public var dlssVersion: String? = nil
    public var dlssHasRayReconstruction: Bool = false
    public var dlssHasFrameGen: Bool = false

    /// Budget guard for presets. An aperture alone cannot establish firmware ReBAR state.
    public var isSmallBar: Bool { bar1.isSmall }

    /// Best available VRAM size: driver-reported total, else the Metal working set.
    public var vramMB: Int {
        totalVramMB > 0 ? totalVramMB : recommendedVramMB
    }

    public var displayName: String {
        Self.formatDisplayName(name).full
    }

    public var shortDisplayName: String {
        Self.formatDisplayName(name).short
    }

    public var chipCodename: String? {
        Self.formatDisplayName(name).chip
    }

    public static func formatDisplayName(_ raw: String) -> (full: String, short: String, chip: String?) {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var chip: String? = nil
        if let open = s.range(of: "(NVK ", options: [.caseInsensitive, .backwards]),
           let close = s[open.lowerBound...].firstIndex(of: ")") {
            let inside = s[s.index(after: open.lowerBound)..<close].trimmingCharacters(in: .whitespacesAndNewlines)
            if !inside.isEmpty { chip = inside }
        }

        while s.hasPrefix("("), s.hasSuffix(")") {
            var depth = 0
            var closesAtEnd = true
            for (idx, ch) in s.enumerated() {
                if ch == "(" { depth += 1 }
                else if ch == ")" { depth -= 1 }
                if depth == 0 && idx < s.count - 1 {
                    closesAtEnd = false
                    break
                }
            }
            if closesAtEnd && depth == 0 {
                s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                break
            }
        }

        if s.lowercased().hasPrefix("nvmtl over ") {
            s = String(s.dropFirst("nvmtl over ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let nested = s.range(of: "(nvmtl over ", options: [.caseInsensitive]) {
            s = String(s[..<nested.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let open = s.range(of: "(NVK ", options: [.caseInsensitive, .backwards]),
           let close = s[open.lowerBound...].firstIndex(of: ")") {
            if chip == nil {
                let inside = s[s.index(after: open.lowerBound)..<close].trimmingCharacters(in: .whitespacesAndNewlines)
                if !inside.isEmpty { chip = inside }
            }
            s.removeSubrange(open.lowerBound...close)
            s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if s.isEmpty { s = raw.trimmingCharacters(in: .whitespacesAndNewlines) }
        var short = s
        for prefix in ["NVIDIA GeForce ", "NVIDIA "] {
            if short.hasPrefix(prefix) {
                short = String(short.dropFirst(prefix.count))
                break
            }
        }
        return (s, short, chip)
    }

    public init() {}
}

public struct DisplayInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let displayID: UInt32
    public let name: String
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let scaleFactor: Double
    public let refreshHz: Int
    public let supportsEDR: Bool
    public let maxEDRHeadroom: Double
    public let availableModes: [DisplayModeOption]

    public init(
        id: String,
        displayID: UInt32 = 0,
        name: String,
        pixelWidth: Int,
        pixelHeight: Int,
        scaleFactor: Double,
        refreshHz: Int,
        supportsEDR: Bool,
        maxEDRHeadroom: Double,
        availableModes: [DisplayModeOption] = []
    ) {
        self.id = id
        self.displayID = displayID
        self.name = name
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.scaleFactor = scaleFactor
        self.refreshHz = refreshHz
        self.supportsEDR = supportsEDR
        self.maxEDRHeadroom = maxEDRHeadroom
        self.availableModes = availableModes
    }

    public var logicalResolution: String {
        let lw = Int(Double(pixelWidth) / max(scaleFactor, 1.0))
        let lh = Int(Double(pixelHeight) / max(scaleFactor, 1.0))
        return "\(lw) × \(lh)"
    }
}

public struct BackupEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let path: String
    public let rollbackScriptPath: String?
    public let modifiedAt: Date?

    public init(name: String, path: String, rollbackScriptPath: String?, modifiedAt: Date?) {
        self.id = path
        self.name = name
        self.path = path
        self.rollbackScriptPath = rollbackScriptPath
        self.modifiedAt = modifiedAt
    }
}

public struct TelemetrySample: Identifiable, Sendable {
    public let id = UUID()
    public let timestamp: Date
    public let tempC: Double
    public let powerW: Double
    public let gpuUtilPct: Double
    public let wiredMiB: Double

    /// Keep missing readings as gaps in the graph. A measured zero is valid.
    public init(smi: SmiSnapshot, kernel: KernelTelemetry) {
        self.init(tempC: smi.temperatureC ?? .nan, powerW: smi.powerW ?? .nan,
                  gpuUtilPct: smi.gpuUtilPct.map(Double.init) ?? .nan,
                  wiredMiB: kernel.hasWiredReading ? kernel.wiredMiB : .nan)
    }

    public init(timestamp: Date = Date(), tempC: Double, powerW: Double, gpuUtilPct: Double, wiredMiB: Double) {
        self.timestamp = timestamp
        self.tempC = tempC
        self.powerW = powerW
        self.gpuUtilPct = gpuUtilPct
        self.wiredMiB = wiredMiB
    }
}

public enum TelemetryParsers {
    public enum SmiPStateEncoding: Sendable {
        case stateIndex
        case legacyRUSDBitmask

        fileprivate func decode(_ token: String) -> String? {
            guard token.first == "P", let value = UInt32(token.dropFirst()) else { return nil }
            switch self {
            case .stateIndex:
                return value <= 15 ? "P\(value)" : nil
            case .legacyRUSDBitmask:
                guard value <= 0x8000, value.nonzeroBitCount == 1 else { return nil }
                return "P\(value.trailingZeroBitCount)"
            }
        }
    }

    public static func parseSmiOutput(_ text: String, pstateEncoding: SmiPStateEncoding = .stateIndex) -> SmiSnapshot {
        var snap = SmiSnapshot()
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard parts.count >= 2 else { continue }

            switch parts[0] {
            case "temperature_c":
                if let v = Double(parts[1]) { snap.temperatureC = v; snap.available = true }
            case "power_w":
                if let v = Double(parts[1]) { snap.powerW = v; snap.available = true }
            case "power_limit_w":
                if parts.count >= 5, parts[1] == "requested", parts[3] == "enforced" {
                    snap.powerLimitRequestedW = Double(parts[2])
                    snap.powerLimitEnforcedW = Double(parts[4])
                    snap.available = true
                }
            case "clock_mhz_graphics":
                if let v = Double(parts[1]) { snap.graphicsClockMHz = Int(v.rounded()); snap.available = true }
                if parts.count >= 4, parts[2] == "target" { snap.graphicsTargetMHz = Int(parts[3]) }
            case "clock_mhz_memory":
                if let v = Double(parts[1]) { snap.memoryClockMHz = Int(v.rounded()); snap.available = true }
                if parts.count >= 4, parts[2] == "target" { snap.memoryTargetMHz = Int(parts[3]) }
            case "clock_mhz_video":
                if let v = Double(parts[1]) { snap.videoClockMHz = Int(v.rounded()) }
            case "clock_mhz_sm":
                if let v = Double(parts[1]) { snap.smClockMHz = Int(v.rounded()) }
            case "pstate":
                if let state = pstateEncoding.decode(parts[1]) { snap.pstate = state; snap.available = true }
            case "util_gpu_pct":
                if let v = Int(parts[1]) { snap.gpuUtilPct = v; snap.available = true }
            case "util_memory_pct":
                if let v = Int(parts[1]) { snap.memoryUtilPct = v }
            case "util_nvenc_pct":
                if let v = Int(parts[1]) { snap.nvencUtilPct = v }
            case "util_nvdec_pct":
                if let v = Int(parts[1]) { snap.nvdecUtilPct = v }
            case "throttle_reasons":
                if parts[1].hasPrefix("0x"), let v = UInt32(parts[1].dropFirst(2), radix: 16) {
                    snap.throttleMask = v
                }
            case "fan_rpm":
                if let v = Int(parts[1]) { snap.fanRPM = v }
            case "tgp_mode":
                snap.tgpSummary = parts.dropFirst().joined(separator: " ")
            default:
                break
            }
        }
        if snap.available {
            snap.source = .rusd
        }
        return snap
    }

    public static func parseIOKitPerformanceStatistics(_ dict: [String: Any]) -> SmiSnapshot {
        var snap = SmiSnapshot()

        func intVal(_ key: String) -> Int? {
            if let num = dict[key] as? NSNumber { return num.intValue }
            if let i = dict[key] as? Int { return i }
            if let u = dict[key] as? UInt64 { return Int(clamping: u) }
            if let u = dict[key] as? UInt32 { return Int(u) }
            return nil
        }

        func doubleVal(_ key: String) -> Double? {
            if let num = dict[key] as? NSNumber { return num.doubleValue }
            if let d = dict[key] as? Double { return d }
            if let i = dict[key] as? Int { return Double(i) }
            return nil
        }

        // NVAccel publishes "Temperature(C)" from the raw TSENS register, about 10 °C low on some cards.
        // "GPU Temperature(C)" is the calibrated reading, present when a sensor kext adds it.
        let temperatures = ["GPU Temperature(C)", "Temperature(C)"].compactMap(doubleVal)
        if let t = temperatures.first(where: { $0 >= 1.0 && $0 <= 130.0 }) {
            snap.temperatureC = t
            snap.available = true
        }
        if let core = intVal("Device Utilization %") ?? intVal("GPU Core Utilization %"), (0...100).contains(core) {
            snap.gpuUtilPct = core
            snap.available = true
        }
        if let mem = intVal("GPU Memory Utilization %"), (0...100).contains(mem) {
            snap.memoryUtilPct = mem
            snap.available = true
        }
        if let enc = intVal("GPU Video Engine Utilization %"), (0...100).contains(enc) {
            snap.nvencUtilPct = enc
            snap.available = true
        }
        if let dec = intVal("GPU Video Decode Utilization %"), (0...100).contains(dec) {
            snap.nvdecUtilPct = dec
            snap.available = true
        }

        if snap.available {
            snap.source = .iokit
        }
        return snap
    }

    public static func parseSwapUsage(_ text: String) -> (usedMB: Double, totalMB: Double) {
        func extract(_ label: String) -> Double {
            guard let range = text.range(of: "\(label) = ") else { return 0 }
            let rest = text[range.upperBound...]
            let token = rest.split(separator: " ", maxSplits: 1).first.map(String.init) ?? ""
            if token.hasSuffix("M") {
                return Double(token.dropLast()) ?? 0
            }
            if token.hasSuffix("G") {
                return (Double(token.dropLast()) ?? 0) * 1024.0
            }
            return Double(token) ?? 0
        }
        return (extract("used"), extract("total"))
    }

    public static func parseKmutilNullmoth(_ text: String) -> [LoadedKextInfo] {
        var result: [LoadedKextInfo] = []
        for rawLine in text.split(separator: "\n") {
            let line = String(rawLine)
            guard line.contains("com.nullmoth.") else { continue }
            let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let idIdx = tokens.firstIndex(where: { $0.hasPrefix("com.nullmoth.") }) else { continue }
            let bundleId = tokens[idIdx]
            let version = (idIdx + 1 < tokens.count)
                ? tokens[idIdx + 1].trimmingCharacters(in: CharacterSet(charactersIn: "()"))
                : "?"
            let uuid = (idIdx + 2 < tokens.count) ? tokens[idIdx + 2] : "?"
            result.append(LoadedKextInfo(bundleId: bundleId, version: version, uuid: uuid,
                                         loadTag: tokens.first.flatMap { UInt32($0) }))
        }
        return result.sorted { $0.bundleId < $1.bundleId }
    }

    public static func sanitizeDiagnostics(_ text: String, username: String) -> String {
        var cleaned = text
        if !username.isEmpty {
            cleaned = cleaned.replacingOccurrences(of: "/Users/\(username)", with: "/Users/<user>")
            cleaned = cleaned.replacingOccurrences(of: username, with: "<user>", options: .caseInsensitive)
        }
        if let ipRegex = try? NSRegularExpression(pattern: "\\b(?:192\\.168|10\\.[0-9]{1,3}|172\\.(?:1[6-9]|2[0-9]|3[0-1]))\\.[0-9]{1,3}\\.[0-9]{1,3}\\b") {
            let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
            cleaned = ipRegex.stringByReplacingMatches(in: cleaned, range: range, withTemplate: "<local-ip>")
        }
        return cleaned
    }
}

public enum S3MachineProfile: String, Equatable, Sendable {
    case laptopMux = "laptop_mux"
    case laptopDgpuOnly = "laptop_dgpu_only"
    case desktopExternal = "desktop_external"
    case unknown = "unknown"
}

public struct S3SleepStatus: Equatable, Sendable {
    public var deepIdleSupported: Bool?
    public var hibernatemode: Int?
    public var standby: Int?
    public var autopoweroff: Int?
    public var powernap: Int?
    public var proximitywake: Int?
    public var gpuAcpiPath: String
    public var hasAcpiEdpMux: Bool
    public var hasActiveIGpu: Bool
    public var s3FixBootArgActive: Bool
    public var legacyLoqS3BootArgActive: Bool
    public var nopmBootArgActive: Bool
    public var nvrmKextSupportsS3Fix: Bool
    public var installedNvrmVersion: String
    public var installedNvrmFbVersion: String

    public init(
        deepIdleSupported: Bool? = nil,
        hibernatemode: Int? = nil,
        standby: Int? = nil,
        autopoweroff: Int? = nil,
        powernap: Int? = nil,
        proximitywake: Int? = nil,
        gpuAcpiPath: String = "",
        hasAcpiEdpMux: Bool = false,
        hasActiveIGpu: Bool = false,
        s3FixBootArgActive: Bool = false,
        legacyLoqS3BootArgActive: Bool = false,
        nopmBootArgActive: Bool = false,
        nvrmKextSupportsS3Fix: Bool = false,
        installedNvrmVersion: String = "",
        installedNvrmFbVersion: String = ""
    ) {
        self.deepIdleSupported = deepIdleSupported
        self.hibernatemode = hibernatemode
        self.standby = standby
        self.autopoweroff = autopoweroff
        self.powernap = powernap
        self.proximitywake = proximitywake
        self.gpuAcpiPath = gpuAcpiPath
        self.hasAcpiEdpMux = hasAcpiEdpMux
        self.hasActiveIGpu = hasActiveIGpu
        self.s3FixBootArgActive = s3FixBootArgActive
        self.legacyLoqS3BootArgActive = legacyLoqS3BootArgActive
        self.nopmBootArgActive = nopmBootArgActive
        self.nvrmKextSupportsS3Fix = nvrmKextSupportsS3Fix
        self.installedNvrmVersion = installedNvrmVersion
        self.installedNvrmFbVersion = installedNvrmFbVersion
    }

    public var driverReleaseKey: String {
        if !installedNvrmFbVersion.isEmpty {
            return installedNvrmFbVersion
        }
        return installedNvrmVersion
    }

    public var profileKind: S3MachineProfile {
        if hasAcpiEdpMux {
            return .laptopMux
        }
        if !gpuAcpiPath.isEmpty {
            return hasActiveIGpu ? .desktopExternal : .laptopDgpuOnly
        }
        return .unknown
    }

    public var anyS3FixBootArgActive: Bool {
        s3FixBootArgActive || legacyLoqS3BootArgActive
    }

    public var isPmsetS3Optimized: Bool {
        hibernatemode == 0
            && (standby == nil || standby == 0)
            && (autopoweroff == nil || autopoweroff == 0)
            && (powernap == nil || powernap == 0)
    }
}

public struct MacOSUISmoothnessStatus: Equatable, Sendable {
    public var dockAutohideDelay: Double?
    public var dockAutohideTimeModifier: Double?
    public var dockExposeDuration: Double?
    public var springboardShowDuration: Double?
    public var springboardHideDuration: Double?
    public var finderDisableAnimations: Bool?
    public var automaticWindowAnimations: Bool?
    public var windowResizeTime: Double?
    public var qlPanelAnimationDuration: Double?

    public init(
        dockAutohideDelay: Double? = nil,
        dockAutohideTimeModifier: Double? = nil,
        dockExposeDuration: Double? = nil,
        springboardShowDuration: Double? = nil,
        springboardHideDuration: Double? = nil,
        finderDisableAnimations: Bool? = nil,
        automaticWindowAnimations: Bool? = nil,
        windowResizeTime: Double? = nil,
        qlPanelAnimationDuration: Double? = nil
    ) {
        self.dockAutohideDelay = dockAutohideDelay
        self.dockAutohideTimeModifier = dockAutohideTimeModifier
        self.dockExposeDuration = dockExposeDuration
        self.springboardShowDuration = springboardShowDuration
        self.springboardHideDuration = springboardHideDuration
        self.finderDisableAnimations = finderDisableAnimations
        self.automaticWindowAnimations = automaticWindowAnimations
        self.windowResizeTime = windowResizeTime
        self.qlPanelAnimationDuration = qlPanelAnimationDuration
    }

    public var appliedCount: Int {
        var count = 0
        if let v = dockAutohideDelay, v <= 0.01 { count += 1 }
        if let v = dockAutohideTimeModifier, v <= 0.2 { count += 1 }
        if let v = dockExposeDuration, v <= 0.15 { count += 1 }
        if let v = springboardShowDuration, v <= 0.12 { count += 1 }
        if let v = springboardHideDuration, v <= 0.12 { count += 1 }
        if finderDisableAnimations == true { count += 1 }
        if automaticWindowAnimations == false { count += 1 }
        if let v = windowResizeTime, v <= 0.01 { count += 1 }
        if let v = qlPanelAnimationDuration, v <= 0.01 { count += 1 }
        return count
    }

    public var isFullyOptimized: Bool { appliedCount == 9 }
    public var hasAnyApplied: Bool { appliedCount > 0 }
}


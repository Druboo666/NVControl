import CoreServices
import CryptoKit
import Darwin
import Foundation
import IOKit
import Metal

public struct DriverBinaryInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let path: String
    public let exists: Bool
    public let sizeBytes: Int64
    public let sha256Short: String
    public let modifiedAt: Date?
}

public struct LiveKernelControls: Equatable, Sendable {
    public var tgpEnable: Int32?
    public var flipInterval: Int32?
    public var iopFlip: Int32?
    public var iopAsync: Int32?
    public var surfaceGpuOn: Int32?
    public var vramPrezero: Int32?

    public init(
        tgpEnable: Int32? = nil,
        flipInterval: Int32? = nil,
        iopFlip: Int32? = nil,
        iopAsync: Int32? = nil,
        surfaceGpuOn: Int32? = nil,
        vramPrezero: Int32? = nil
    ) {
        self.tgpEnable = tgpEnable
        self.flipInterval = flipInterval
        self.iopFlip = iopFlip
        self.iopAsync = iopAsync
        self.surfaceGpuOn = surfaceGpuOn
        self.vramPrezero = vramPrezero
    }
}

public struct LiveZinkControls: Equatable, Sendable {
    public var asyncPresent: String?
    public var presentMailbox: String?
    public var skipFlushEvery: String?
    public var glthread: String?
    public var noError: String?
    public var presentMode: String?
    public var obsCompat: String?

    public init(
        asyncPresent: String? = nil,
        presentMailbox: String? = nil,
        skipFlushEvery: String? = nil,
        glthread: String? = nil,
        noError: String? = nil,
        presentMode: String? = nil,
        obsCompat: String? = nil
    ) {
        self.asyncPresent = asyncPresent
        self.presentMailbox = presentMailbox
        self.skipFlushEvery = skipFlushEvery
        self.glthread = glthread
        self.noError = noError
        self.presentMode = presentMode
        self.obsCompat = obsCompat
    }

    public var hasAnyOverride: Bool {
        asyncPresent != nil || presentMailbox != nil || skipFlushEvery != nil || glthread != nil || noError != nil || presentMode != nil || obsCompat != nil
    }

    /// `KEY=VALUE` lines for every explicit override, ready to paste into a game launcher's environment variables.
    public var envLines: [String] {
        let pairs: [(String, String?)] = [
            ("NVKZINK_ASYNC_PRESENT", asyncPresent),
            ("NULLMOTH_PRESENT_MAILBOX", presentMailbox),
            ("NVKZINK_SKIP_FLUSH_EVERY", skipFlushEvery),
            ("NVKZINK_GLTHREAD", glthread),
            ("NVKZINK_NO_ERROR", noError),
            ("NVKZINK_PRESENT", presentMode),
            ("NVKZINK_OBS_COMPAT", obsCompat)
        ]
        return pairs.compactMap { key, value in
            guard let value, !value.isEmpty else { return nil }
            return "\(key)=\(value)"
        }
    }
}

/// What the installed OpenGL/Zink bridge does when an env var is NOT set, for this machine's GPU.
/// HighDelay ae20c80: on Turing (RTX 20 / GTX 16) libnvk_cgl reads `nvrm-gpu-profile.generation` and defaults to
/// NVKZINK_ASYNC_PRESENT=0 and NVKZINK_SKIP_FLUSH_EVERY=1; an explicitly set variable always wins.
public struct ZinkDriverDefaults: Equatable, Sendable {
    public var gpuGeneration: String
    public var driverHasTuringAuto: Bool

    public init(gpuGeneration: String = "", driverHasTuringAuto: Bool = false) {
        self.gpuGeneration = gpuGeneration
        self.driverHasTuringAuto = driverHasTuringAuto
    }

    public var isTuring: Bool { gpuGeneration.lowercased().hasPrefix("turing") }
    public var turingAutoActive: Bool { isTuring && driverHasTuringAuto }
    public var asyncPresentDefault: String { turingAutoActive ? "0" : "1" }
    public var skipFlushEveryDefault: String { turingAutoActive ? "1" : "16" }

    public func effectiveAsyncPresent(_ override: String?) -> String {
        if let override, !override.isEmpty { return override }
        return asyncPresentDefault
    }

    public func effectiveSkipFlushEvery(_ override: String?) -> String {
        if let override, !override.isEmpty { return override }
        return skipFlushEveryDefault
    }
}

public enum SystemCommandError: Error, LocalizedError, Sendable {
    case cancelledByUser
    case executionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .cancelledByUser:
            return "Administrator authorization was cancelled."
        case let .executionFailed(message):
            return message
        }
    }
}

public enum SystemAccess {
    public static let smiCandidatePaths = [
        "/usr/local/bin/nvmtl-smi",
        "/Library/GPUBundles/nvmtl/bin/nvmtl-smi",
        "/opt/homebrew/bin/nvmtl-smi"
    ]

    public static let backupRoot = "/Library/GPUBundles/nvmtl/backups"

    package static func isBackgroundLaunch(arguments: [String], event: NSAppleEventDescriptor?) -> Bool {
        if arguments.contains("--background") { return true }
        // SMAppService.mainApp marks the open event instead of passing a command-line flag.
        return event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    public static func locateSmiBinary() -> String? {
        let fm = FileManager.default
        for path in smiCandidatePaths where fm.isExecutableFile(atPath: path) {
            return path
        }
        var bundledCandidates: [String] = [
            Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/nvmtl-smi").path
        ]
        if let execURL = Bundle.main.executableURL {
            let relativeHelper = execURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Helpers/nvmtl-smi").path
            if !bundledCandidates.contains(relativeHelper) {
                bundledCandidates.append(relativeHelper)
            }
        }
        for path in bundledCandidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    // MARK: - Fast Native Sysctl Reads

    static func readSysctlUInt64(_ name: String) -> UInt64? {
        var val: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        guard sysctlbyname(name, &val, &size, nil, 0) == 0 else { return nil }
        if size == MemoryLayout<UInt32>.size {
            return UInt64(UInt32(truncatingIfNeeded: val))
        }
        return val
    }

    static func readSysctlInt32(_ name: String) -> Int32? {
        var val: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &val, &size, nil, 0) == 0 ? val : nil
    }

    public static func readKernelTelemetry(includeDisplayCounters: Bool = false) -> KernelTelemetry {
        var t = KernelTelemetry()
        if let value = readSysctlUInt64("debug.nvrm_sys_wired_pages") {
            t.hasWiredReading = true
            t.wiredPages = value
        }
        t.peakWiredPages = readSysctlUInt64("debug.nvrm_sys_peak_pages") ?? 0
        t.capWiredPages = readSysctlUInt64("debug.nvrm_sys_cap_pages") ?? 0
        let refusedWiredAllocs = readSysctlUInt64("debug.nvrm_sys_refused")
        t.refusedWiredAllocs = refusedWiredAllocs ?? 0
        let counters = includeDisplayCounters ? DisplayCounter.allCases : [.timeouts, .waits]
        for counter in counters {
            t.displayCounters[counter] = readSysctlUInt64("debug." + counter.rawValue)
        }
        if includeDisplayCounters {
            t.displayPolicy.retry = readSysctlInt32("debug.nvaccel_iop_copy_retry")
            t.displayPolicy.phaseMask = readSysctlInt32("debug.nvrmfb_vbl_phase_mask")
            t.displayPolicy.referenceSource = readSysctlInt32("debug.nvrmfb_vbl_phase_reference_source_h0")
        }
        t.hasHealthReadings = refusedWiredAllocs != nil && t.displayCounters[.timeouts] != nil && t.displayCounters[.waits] != nil
        t.measuredWaitMaxUs = readSysctlUInt64("debug.nvaccel_surface_gpu_wait_max_us")
        if let value = readSysctlUInt64("debug.nvrmfb_vram_mapped_bytes") {
            t.hasVRAMReading = true
            t.vramMappedBytes = value
        }
        t.vramBudgetBytes = readSysctlUInt64("debug.nvrmfb_vram_budget_bytes") ?? 0
        t.vramDisplayBytes = readSysctlUInt64("debug.nvrmfb_vram_display_bytes") ?? 0
        t.flipCount = readSysctlUInt64("debug.nvrmfb_flip_n") ?? 0
        t.flipUsSum = readSysctlUInt64("debug.nvrmfb_flip_us_sum") ?? 0
        t.flipUsMax = readSysctlUInt64("debug.nvrmfb_flip_us_max") ?? 0
        t.vramPrezeroHits = readSysctlUInt64("debug.nvrmfb_vram_prezero_hits") ?? 0
        t.vramPrezeroMisses = readSysctlUInt64("debug.nvrmfb_vram_prezero_misses") ?? 0
        t.vramPrezeroPoolBytes = readSysctlUInt64("debug.nvrmfb_vram_prezero_pool_bytes") ?? 0

        if let tgpState = readSysctlInt32("debug.nvrm_tgp_state") {
            t.tgpPresent = true
            t.tgpStateOn = tgpState > 0
            t.tgpEnabled = (readSysctlInt32("debug.nvrm_tgp_enable") ?? 0) > 0
            t.tgpOnAC = (readSysctlInt32("debug.nvrm_tgp_ac") ?? 0) > 0
        }

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            t.hasSwapReading = true
            t.swapUsedMB = Double(swap.xsu_used) / (1024.0 * 1024.0)
            t.swapTotalMB = Double(swap.xsu_total) / (1024.0 * 1024.0)
        }
        return t
    }

    public static let allowedLiveSysctls: Set<String> = [
        "debug.nvrm_tgp_enable",
        "debug.nvrmfb_flip_interval",
        "debug.nvaccel_iop_flip",
        "debug.nvaccel_iop_async",
        "debug.nvaccel_surface_gpu_on",
        "debug.nvrmfb_vram_prezero"
    ]

    public static let allowedZinkEnvKeys: Set<String> = [
        "NVKZINK_ASYNC_PRESENT",
        "NULLMOTH_PRESENT_MAILBOX",
        "NVKZINK_SKIP_FLUSH_EVERY",
        "NVKZINK_GLTHREAD",
        "NVKZINK_NO_ERROR",
        "NVKZINK_PRESENT",
        "NVKZINK_OBS_COMPAT"
    ]

    public static func parseLiveZinkEnvOutput(_ text: String) -> LiveZinkControls {
        var controls = LiveZinkControls()
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let eq = rawLine.firstIndex(of: "=") else { continue }
            let key = String(rawLine[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines)
            let val = String(rawLine[rawLine.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !val.isEmpty else { continue }
            switch key {
            case "NVKZINK_ASYNC_PRESENT": controls.asyncPresent = val
            case "NULLMOTH_PRESENT_MAILBOX": controls.presentMailbox = val
            case "NVKZINK_SKIP_FLUSH_EVERY": controls.skipFlushEvery = val
            case "NVKZINK_GLTHREAD": controls.glthread = val
            case "NVKZINK_NO_ERROR": controls.noError = val
            case "NVKZINK_PRESENT": controls.presentMode = val
            case "NVKZINK_OBS_COMPAT": controls.obsCompat = val
            default: break
            }
        }
        return controls
    }

    public static func readLiveZinkControls() async -> LiveZinkControls {
        let keys = allowedZinkEnvKeys.sorted()
        let script = keys.map { "printf '%s=%s\\n' '\($0)' \"$(/bin/launchctl getenv '\($0)' 2>/dev/null)\"" }.joined(separator: "; ")
        let res = await runProcess(executable: "/bin/sh", arguments: ["-c", script], timeoutSeconds: 3.0)
        guard res.exitCode == 0 else { return LiveZinkControls() }
        return parseLiveZinkEnvOutput(res.stdout)
    }

    public static let zinkCglBridgePath = "/Library/GPUBundles/nvmtl/zink/libnvk_cgl.dylib"

    /// True when the installed CGL bridge carries HighDelay's Turing auto-defaults (it looks up `nvrm-gpu-profile`).
    public static func detectCglTuringAuto(at path: String = zinkCglBridgePath) -> Bool {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else { return false }
        return data.range(of: Data("nvrm-gpu-profile".utf8)) != nil
    }

    /// The GPU generation NVRM publishes in the NVIDIA PCI device's `nvrm-gpu-profile` ("Turing", "Ampere", "Ada", ...).
    public static func readNvrmGpuGeneration() -> String {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOPCIDevice"), &iter) == KERN_SUCCESS,
              iter != 0 else { return "" }
        defer { IOObjectRelease(iter) }
        while case let entry = IOIteratorNext(iter), entry != 0 {
            defer { IOObjectRelease(entry) }
            guard let profile = IORegistryEntryCreateCFProperty(entry, "nvrm-gpu-profile" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? [String: Any],
                  let generation = profile["generation"] as? String,
                  !generation.isEmpty else { continue }
            return generation
        }
        return ""
    }

    public static func readZinkDriverDefaults() -> ZinkDriverDefaults {
        ZinkDriverDefaults(gpuGeneration: readNvrmGpuGeneration(), driverHasTuringAuto: detectCglTuringAuto())
    }

    private static func validateZinkValue(key: String, value: String) throws {
        let allowedValues: Set<String>
        switch key {
        case "NVKZINK_PRESENT":
            allowedValues = ["auto", "native", "gpu", "cpu"]
        case "NVKZINK_SKIP_FLUSH_EVERY":
            allowedValues = ["0", "1", "2", "4", "8", "16"]
        default:
            allowedValues = ["0", "1"]
        }
        guard allowedValues.contains(value) else {
            throw SystemCommandError.executionFailed("Refused invalid value '\(value)' for \(key)")
        }
    }

    public static func setLiveZinkEnv(key: String, value: String?) async throws {
        try await setLiveZinkEnvBatch([(key: key, value: value)])
    }

    public static func setLiveZinkEnvBatch(_ updates: [(key: String, value: String?)]) async throws {
        guard !updates.isEmpty else { return }
        var commands: [String] = []
        for (key, value) in updates {
            guard allowedZinkEnvKeys.contains(key) else {
                throw SystemCommandError.executionFailed("Refused invalid Zink environment key: \(key)")
            }
            if let value, !value.isEmpty {
                try validateZinkValue(key: key, value: value)
                commands.append("/bin/launchctl setenv \(shellSingleQuote(key)) \(shellSingleQuote(value))")
            } else {
                commands.append("/bin/launchctl unsetenv \(shellSingleQuote(key))")
            }
        }
        let res = await runProcess(executable: "/bin/sh", arguments: ["-c", commands.joined(separator: " && ")], timeoutSeconds: 4.0)
        if res.exitCode != 0 {
            throw SystemCommandError.executionFailed(res.stderr.isEmpty ? "launchctl batch update failed" : res.stderr)
        }
        let actual = await readLiveZinkControls().envLines
        for (key, value) in updates {
            let line = actual.first { $0.hasPrefix(key + "=") }
            guard line == value.map({ key + "=" + $0 }) else {
                throw SystemCommandError.executionFailed("Could not verify \(key)")
            }
        }
    }

    public static func resetAllLiveZinkEnv() async throws {
        let updates = allowedZinkEnvKeys.sorted().map { (key: $0, value: Optional<String>.none) }
        try await setLiveZinkEnvBatch(updates)
    }

    public static func parseBar1SizeMB(fromNvrmBars raw: String) -> Int? {
        for token in raw.split(whereSeparator: \.isWhitespace) {
            let s = String(token)
            guard s.hasPrefix("bar1@"), let plusIdx = s.firstIndex(of: "+") else { continue }
            let sizePart = String(s[s.index(after: plusIdx)...])
            let clean = sizePart.hasPrefix("0x") || sizePart.hasPrefix("0X")
                ? String(sizePart.dropFirst(2))
                : sizePart
            if let bytes = UInt64(clean, radix: 16), bytes >= 1024 * 1024 {
                return Int(bytes / (1024 * 1024))
            }
        }
        return nil
    }

    public static func readBar1SizeMB() -> Int? {
        guard let matching = IOServiceMatching("NVRM") else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS else { return nil }
        return readGpuMemory(registryID: id).bar1.sizeMB
    }

    static func readBar1Info(pciProperty: (String) -> Any?,
                             legacyProperty: (String) -> Any? = { _ in nil }) -> Bar1Info {
        func property(_ key: String) -> Any? {
            pciProperty(key) ?? legacyProperty(key)
        }

        func positiveNumber(_ raw: Any?) -> Int? {
            guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  let value = Int(exactly: number), value > 0 else { return nil }
            return value
        }

        let profile = property("nvrm-gpu-profile") as? [String: Any]
        let offsets = property("Capability Offsets") as? [String: Any]
        let state = (property("nvrm-rebar") as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var info = Bar1Info()
        // Only trust direct properties on the selected GPU's PCI device. A child
        // service may describe an IOVA or a mapping from before BAR resizing.
        if let number = pciProperty("nvrm-bar1-addr") as? NSNumber,
           CFGetTypeID(number) != CFBooleanGetTypeID(),
           !["f", "d"].contains(String(cString: number.objCType)),
           let address = UInt64(exactly: number), address > 0 {
            info.physicalAddress = address
        }
        switch pciProperty("nvrm-above-4g") as? String {
        case "yes": info.above4G = true
        case "no": info.above4G = false
        default: break
        }
        // Older drivers expose the live size only in the PCI profile or NVRM's BAR table.
        info.sizeMB = positiveNumber(property("nvrm-bar1-mb"))
            ?? positiveNumber(profile?["bar1-mb"])
            ?? (property("nvrm-bars") as? String).flatMap(parseBar1SizeMB(fromNvrmBars:))
        info.firmwareState = state.flatMap(Bar1Info.FirmwareState.init(rawValue:)) ?? .unknown
        info.firmwareMB = positiveNumber(property("nvrm-bar1-firmware-mb"))
        info.maximumMB = positiveNumber(property("nvrm-rebar-max-mb"))
        switch info.firmwareState {
        case .enabled, .disabled: info.hasRebarCapability = true
        case .unavailable: info.hasRebarCapability = false
        case .unknown:
            if positiveNumber(offsets?["ResizableBAR"]) != nil || info.maximumMB != nil {
                info.hasRebarCapability = true
            }
        }
        return info
    }

    static func totalVramMB(totalMB: NSNumber?, totalBytes: NSNumber?, statisticsBytes: NSNumber?) -> Int? {
        if let totalMB, totalMB.intValue > 0 { return totalMB.intValue }
        for bytes in [totalBytes, statisticsBytes].compactMap({ $0 }) {
            let mb = bytes.int64Value / (1024 * 1024)
            if mb > 0 { return Int(mb) }
        }
        return nil
    }

    /// NVAccel and NVRM are sibling services on the same PCI device. Tie both
    /// readings to Metal's registry ID even when service enumeration order differs.
    static func readGpuMemory(registryID: UInt64) -> (totalMB: Int?, bar1: Bar1Info, nvrmRegistryID: UInt64?) {
        let missing = (nil as Int?, Bar1Info(), nil as UInt64?)
        guard registryID != 0, let matching = IORegistryEntryIDMatching(registryID) else { return missing }
        let accelerator = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard accelerator != IO_OBJECT_NULL else { return missing }
        defer { IOObjectRelease(accelerator) }
        guard IOObjectConformsTo(accelerator, "NVAccel") != 0 ||
              IOObjectConformsTo(accelerator, "NVRM") != 0 else { return missing }

        var pci: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(accelerator, kIOServicePlane, &pci) == KERN_SUCCESS else {
            return missing
        }
        defer { IOObjectRelease(pci) }
        guard IOObjectConformsTo(pci, "IOPCIDevice") != 0 else { return missing }

        func property(_ key: String) -> Any? {
            IORegistryEntrySearchCFProperty(pci, kIOServicePlane, key as CFString, kCFAllocatorDefault,
                                            IOOptionBits(kIORegistryIterateRecursively))
        }
        let stats = IORegistryEntryCreateCFProperty(accelerator, "PerformanceStatistics" as CFString,
                                                    kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any]
        let total = totalVramMB(totalMB: property("VRAM,totalMB") as? NSNumber,
                                totalBytes: property("VRAM,totalsize") as? NSNumber,
                                statisticsBytes: stats?["vramTotalBytes"] as? NSNumber)
        let bar = readBar1Info(pciProperty: { key in
            IORegistryEntryCreateCFProperty(pci, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }, legacyProperty: property)
        return (total, bar, registryID)
    }

    static let versionPath = "/Library/NullMoth/driver-version"

    public static func readDriverVersion() -> String? {
        readDriverVersion(at: versionPath)
    }

    static func readDriverVersion(at path: String) -> String? {
        guard let raw = try? String(contentsOfFile: path, encoding: .utf8) else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func readLiveKernelControls() -> LiveKernelControls {
        LiveKernelControls(
            tgpEnable: readSysctlInt32("debug.nvrm_tgp_enable"),
            flipInterval: readSysctlInt32("debug.nvrmfb_flip_interval"),
            iopFlip: readSysctlInt32("debug.nvaccel_iop_flip"),
            iopAsync: readSysctlInt32("debug.nvaccel_iop_async"),
            surfaceGpuOn: readSysctlInt32("debug.nvaccel_surface_gpu_on"),
            vramPrezero: readSysctlInt32("debug.nvrmfb_vram_prezero")
        )
    }

    public static func setLiveSysctl(name: String, value: Int32) async throws {
        guard allowedLiveSysctls.contains(name), (value == 0 || value == 1) else {
            throw SystemCommandError.executionFailed("Refused invalid live sysctl \(name)=\(value)")
        }
        guard readSysctlInt32(name) != nil else { throw SystemCommandError.executionFailed("Unavailable: \(name)") }
        try await runPrivilegedShell("/usr/sbin/sysctl -w \(shellSingleQuote("\(name)=\(value)"))")
        guard readSysctlInt32(name) == value else {
            throw SystemCommandError.executionFailed("Could not verify \(name)=\(value)")
        }
    }

    // MARK: - GPU Metal Hardware Discovery

    public static let dlssRootPath = "/Library/NullMoth/dlss"

    public static func parseDlssSnippetFiles(_ filenames: [String]) -> (version: String?, hasSR: Bool, hasRR: Bool, hasFG: Bool) {
        var version: String?
        var hasSR = false
        var hasRR = false
        var hasFG = false

        func extractVersion(from name: String, prefix: String) -> String? {
            guard name.hasPrefix(prefix) else { return nil }
            let suffix = String(name.dropFirst(prefix.count))
            return suffix.isEmpty ? nil : suffix
        }

        for f in filenames.sorted() {
            if f.hasPrefix("libnvidia-ngx-dlss.so") {
                hasSR = true
                if let v = extractVersion(from: f, prefix: "libnvidia-ngx-dlss.so.") {
                    version = v
                }
            } else if f.hasPrefix("libnvidia-ngx-dlssd.so") {
                hasRR = true
                if version == nil, let v = extractVersion(from: f, prefix: "libnvidia-ngx-dlssd.so.") {
                    version = v
                }
            } else if f.hasPrefix("libnvidia-ngx-dlssg.so") {
                hasFG = true
                if version == nil, let v = extractVersion(from: f, prefix: "libnvidia-ngx-dlssg.so.") {
                    version = v
                }
            }
        }
        return (version, hasSR, hasRR, hasFG)
    }

    public static func readGpuHardwareInfo() -> GpuHardwareInfo {
        var info = GpuHardwareInfo()
        let devices = MTLCopyAllDevices()
        let nvidia = devices.first(where: { $0.name.localizedCaseInsensitiveContains("nvidia") || $0.name.localizedCaseInsensitiveContains("rtx") || $0.name.localizedCaseInsensitiveContains("gtx") })
        let chosen = nvidia ?? devices.first(where: { !$0.isLowPower })
            ?? MTLCreateSystemDefaultDevice()

        if let dev = chosen {
            info.name = dev.name
            info.architecture = GpuArchitecture.detect(from: dev.name)
            info.hasTensorCores = nvidia != nil && GpuArchitecture.detectHasTensorCores(from: dev.name)
            info.recommendedVramMB = Int(dev.recommendedMaxWorkingSetSize / (1024 * 1024))
            let memory = readGpuMemory(registryID: dev.registryID)
            info.nvrmRegistryID = memory.nvrmRegistryID
            info.bar1 = memory.bar1
            info.totalVramMB = memory.totalMB ?? 0
            info.hasUnifiedMemory = dev.hasUnifiedMemory
            info.metalDetected = true
            info.supportsRaytracing = dev.supportsRaytracing
        }

        let fm = FileManager.default
        let snippetsDir = "\(dlssRootPath)/snippets"
        let ngxDir = "\(dlssRootPath)/ngx"
        if let snippets = try? fm.contentsOfDirectory(atPath: snippetsDir),
           let ngxFiles = try? fm.contentsOfDirectory(atPath: ngxDir),
           ngxFiles.contains(where: { $0.hasPrefix("libnvidia-ngx.so") }) {
            let parsed = parseDlssSnippetFiles(snippets)
            info.dlssInstalled = parsed.hasSR
            info.dlssVersion = parsed.version
            info.dlssHasRayReconstruction = parsed.hasRR
            info.dlssHasFrameGen = parsed.hasFG
        }
        return info
    }

    // MARK: - Process Runner (Async / Non-Blocking / Deadlock-Safe Pipes)

    public static func runProcess(
        executable: String,
        arguments: [String],
        timeoutSeconds: Double = 5.0
    ) async -> (exitCode: Int32, stdout: String, stderr: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments

                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe
                let done = DispatchSemaphore(value: 0)
                proc.terminationHandler = { _ in done.signal() }

                do {
                    try proc.run()
                } catch {
                    try? outPipe.fileHandleForReading.close()
                    try? errPipe.fileHandleForReading.close()
                    continuation.resume(returning: (-1, "", error.localizedDescription))
                    return
                }

                // Close parent write ends immediately so EOF propagates cleanly on exit
                try? outPipe.fileHandleForWriting.close()
                try? errPipe.fileHandleForWriting.close()

                final class PipeBox: @unchecked Sendable {
                    var outData = Data()
                    var errData = Data()
                }
                let box = PipeBox()
                let readGroup = DispatchGroup()

                readGroup.enter()
                DispatchQueue.global(qos: .utility).async {
                    box.outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    try? outPipe.fileHandleForReading.close()
                    readGroup.leave()
                }
                readGroup.enter()
                DispatchQueue.global(qos: .utility).async {
                    box.errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    try? errPipe.fileHandleForReading.close()
                    readGroup.leave()
                }

                let deadline = DispatchTime.now() + timeoutSeconds
                if done.wait(timeout: deadline) == .timedOut {
                    proc.terminate()
                    _ = readGroup.wait(timeout: .now() + 0.5)
                    continuation.resume(returning: (-2, "", "Timed out after \(Int(timeoutSeconds))s"))
                    return
                }

                // A child may keep the pipe open after its parent exits. Do not
                // access either buffer until both readers have finished writing.
                guard readGroup.wait(timeout: .now() + 1.0) == .success else {
                    continuation.resume(returning: (-2, "", "Timed out reading process output"))
                    return
                }
                let outStr = String(data: box.outData, encoding: .utf8) ?? ""
                let errStr = String(data: box.errData, encoding: .utf8) ?? ""
                continuation.resume(returning: (proc.terminationStatus, outStr, errStr))
            }
        }
    }

    public static func readIOKitGpuTelemetry() -> SmiSnapshot {
        for serviceName in ["NVAccel", "IOAccelerator"] {
            guard let matching = IOServiceMatching(serviceName) else { continue }
            var iter: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iter) == KERN_SUCCESS else {
                continue
            }
            defer { IOObjectRelease(iter) }
            while true {
                let service = IOIteratorNext(iter)
                if service == IO_OBJECT_NULL { break }
                defer { IOObjectRelease(service) }
                if serviceName == "IOAccelerator" {
                    let ioClass = IORegistryEntryCreateCFProperty(service, "IOClass" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
                    let metalPlugin = IORegistryEntryCreateCFProperty(service, "MetalPluginClassName" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
                    if ioClass != "NVAccel" && metalPlugin != "NVMTLDevice" {
                        continue
                    }
                }
                guard let prop = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
                      let dict = prop as? [String: Any] else {
                    continue
                }
                let parsed = TelemetryParsers.parseIOKitPerformanceStatistics(dict)
                if parsed.available {
                    return parsed
                }
            }
        }
        return SmiSnapshot()
    }

    public static func pollSmi(smiPath: String? = nil, gpuIndex: Int = 0) async -> SmiSnapshot {
        let iokit = readIOKitGpuTelemetry()
        guard let smi = smiPath ?? locateSmiBinary() else { return iokit }
        let res = await runProcess(executable: smi, arguments: ["\(gpuIndex)"], timeoutSeconds: 4.5)
        guard res.exitCode == 0 else { return iokit }
        let rusd = TelemetryParsers.parseSmiOutput(res.stdout, pstateEncoding: .legacyRUSDBitmask)
        return rusd.available ? rusd.merged(withFallback: iokit) : iokit
    }

    public static func readBootArgs() async -> String {
        await readBootArgsIfAvailable() ?? ""
    }

    static func readBootArgsIfAvailable() async -> String? {
        let res = await runProcess(executable: "/usr/sbin/nvram", arguments: ["boot-args"], timeoutSeconds: 3.0)
        guard res.exitCode == 0, let tab = res.stdout.firstIndex(of: "\t") else { return nil }
        return String(res.stdout[res.stdout.index(after: tab)...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func readConfText() -> String {
        (try? String(contentsOfFile: DriverCatalog.confPath, encoding: .utf8)) ?? ""
    }

    public static func readLoadedKexts() async -> [LoadedKextInfo] {
        let res = await runProcess(executable: "/usr/bin/kmutil", arguments: ["showloaded", "--list-only"], timeoutSeconds: 4.0)
        if res.exitCode == 0 {
            let parsed = TelemetryParsers.parseKmutilNullmoth(res.stdout)
            if !parsed.isEmpty { return parsed }
        }
        let fallback = await runProcess(executable: "/usr/sbin/kextstat", arguments: ["-l"], timeoutSeconds: 4.0)
        return TelemetryParsers.parseKmutilNullmoth(fallback.stdout)
    }

    private final class HashCache: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String: (size: Int64, mtime: TimeInterval, digest: String)] = [:]

        func get(path: String, size: Int64, mtime: TimeInterval) -> String? {
            lock.lock()
            defer { lock.unlock() }
            guard let e = entries[path], e.size == size, e.mtime == mtime else { return nil }
            return e.digest
        }

        func set(path: String, size: Int64, mtime: TimeInterval, digest: String) {
            lock.lock()
            entries[path] = (size, mtime, digest)
            lock.unlock()
        }
    }

    private static let binaryHashCache = HashCache()

    public static func sha256ShortStreaming(atPath path: String) -> String? {
        guard let fh = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? fh.close() }
        var hasher = SHA256()
        let chunkSize = 65_536
        while true {
            var done = false
            autoreleasepool {
                guard let chunk = try? fh.read(upToCount: chunkSize), !chunk.isEmpty else {
                    done = true
                    return
                }
                hasher.update(data: chunk)
            }
            if done { break }
        }
        let hash = hasher.finalize()
        return hash.prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    public static func readDriverBinaries() -> [DriverBinaryInfo] {
        let targets: [(String, String)] = [
            ("NVMTLDriver (Metal)", "/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver"),
            ("libvulkan_nouveau (NVK)", "/Library/GPUBundles/nvmtl/libvulkan_nouveau.dylib"),
            ("NVKZinkGLDriver (OpenGL)", "/Library/GPUBundles/NVKZinkGLDriver.bundle/Contents/MacOS/NVKZinkGLDriver"),
            ("libnvk_zink (Mesa Zink)", "/Library/GPUBundles/nvmtl/zink/libnvk_zink.dylib"),
            ("libnvk_renderer (Zink)", "/Library/GPUBundles/nvmtl/zink/libnvk_renderer.dylib"),
            ("libnvmtl_translate", "/Library/GPUBundles/nvmtl/libnvmtl_translate.dylib"),
            ("NVRM.kext", "/Library/Extensions/NVRM.kext/Contents/MacOS/NVRM"),
            ("nvmtl-smi", locateSmiBinary() ?? "/usr/local/bin/nvmtl-smi")
        ]
        let fm = FileManager.default
        return targets.map { name, path in
            guard fm.fileExists(atPath: path),
                  let attrs = try? fm.attributesOfItem(atPath: path) else {
                return DriverBinaryInfo(id: path, name: name, path: path, exists: false, sizeBytes: 0, sha256Short: "—", modifiedAt: nil)
            }
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            let mtime = attrs[.modificationDate] as? Date
            let mtimeSec = mtime?.timeIntervalSince1970 ?? 0
            let digestStr: String
            if let cached = binaryHashCache.get(path: path, size: size, mtime: mtimeSec) {
                digestStr = cached
            } else if let shortDigest = sha256ShortStreaming(atPath: path) {
                digestStr = shortDigest
                binaryHashCache.set(path: path, size: size, mtime: mtimeSec, digest: digestStr)
            } else {
                digestStr = "unreadable"
            }
            return DriverBinaryInfo(id: path, name: name, path: path, exists: true, sizeBytes: size, sha256Short: digestStr, modifiedAt: mtime)
        }
    }

    // MARK: - NullMoth Game Mode Service Control

    public static func readNullMothGameModeStatus() async -> NullMothGameModeStatus {
        let fm = FileManager.default
        let serviceInstalled = fm.fileExists(atPath: NullMothGameModeStatus.policyScriptPath)
        let daemonPlistExists = fm.fileExists(atPath: NullMothGameModeStatus.daemonPlistPath)
        let indicatorPlistExists = fm.fileExists(atPath: NullMothGameModeStatus.indicatorPlistPath)
        let gameCurrentlyActive = fm.fileExists(atPath: NullMothGameModeStatus.activeMarkerPath)

        var daemonLoaded = false
        var indicatorLoaded = false

        if daemonPlistExists || serviceInstalled {
            async let sysRes = runProcess(
                executable: "/bin/launchctl",
                arguments: ["print", "system/\(NullMothGameModeStatus.daemonLabel)"],
                timeoutSeconds: 2.0
            )
            async let guiRes = runProcess(
                executable: "/bin/launchctl",
                arguments: ["print", "gui/\(getuid())/\(NullMothGameModeStatus.indicatorLabel)"],
                timeoutSeconds: 2.0
            )
            let (s, g) = await (sysRes, guiRes)
            daemonLoaded = (s.exitCode == 0)
            indicatorLoaded = (g.exitCode == 0)
        } else if indicatorPlistExists {
            let g = await runProcess(
                executable: "/bin/launchctl",
                arguments: ["print", "gui/\(getuid())/\(NullMothGameModeStatus.indicatorLabel)"],
                timeoutSeconds: 2.0
            )
            indicatorLoaded = (g.exitCode == 0)
        }

        return NullMothGameModeStatus(
            serviceInstalled: serviceInstalled,
            daemonPlistExists: daemonPlistExists,
            indicatorPlistExists: indicatorPlistExists,
            daemonLoaded: daemonLoaded,
            indicatorLoaded: indicatorLoaded,
            gameCurrentlyActive: gameCurrentlyActive
        )
    }

    public static func setNullMothGameModeEnabled(_ enabled: Bool, currentConfText: String) async throws {
        let uid = getuid()
        let fm = FileManager.default

        // 1. User-domain indicator LaunchAgent requires no root privilege
        if enabled {
            if fm.fileExists(atPath: NullMothGameModeStatus.indicatorPlistPath) {
                let target = "gui/\(uid)/\(NullMothGameModeStatus.indicatorLabel)"
                _ = await runProcess(executable: "/bin/launchctl", arguments: ["enable", target], timeoutSeconds: 2.0)
                _ = await runProcess(
                    executable: "/bin/launchctl",
                    arguments: ["bootstrap", "gui/\(uid)", NullMothGameModeStatus.indicatorPlistPath],
                    timeoutSeconds: 2.0
                )
            }
        } else {
            let target = "gui/\(uid)/\(NullMothGameModeStatus.indicatorLabel)"
            _ = await runProcess(executable: "/bin/launchctl", arguments: ["bootout", target], timeoutSeconds: 2.0)
            _ = await runProcess(executable: "/bin/launchctl", arguments: ["disable", target], timeoutSeconds: 2.0)
        }

        // 2. Build nvrm610.conf change for NVMTL Game Mode GPU priority switches
        let desired: [String: String?] = [
            "game-priority": enabled ? nil : "0",
            "game-lower-bg": enabled ? nil : "0"
        ]
        let plan = try ConfigEngine.buildPlan(desiredValues: desired, currentConfText: currentConfText, currentBootArgs: "")

        var cmds: [String] = []
        if enabled {
            cmds.append("/bin/launchctl enable system/\(NullMothGameModeStatus.daemonLabel) 2>/dev/null || true")
            cmds.append("if [ -f \(shellSingleQuote(NullMothGameModeStatus.daemonPlistPath)) ]; then /bin/launchctl bootstrap system \(shellSingleQuote(NullMothGameModeStatus.daemonPlistPath)) 2>/dev/null || true; fi")
        } else {
            cmds.append("if [ -f \(shellSingleQuote(NullMothGameModeStatus.policyScriptPath)) ]; then /usr/bin/python3 \(shellSingleQuote(NullMothGameModeStatus.policyScriptPath)) restore 2>/dev/null || true; fi")
            cmds.append("/bin/launchctl bootout system/\(NullMothGameModeStatus.daemonLabel) 2>/dev/null || true")
            cmds.append("/bin/launchctl disable system/\(NullMothGameModeStatus.daemonLabel) 2>/dev/null || true")
            cmds.append("/bin/rm -f \(shellSingleQuote(NullMothGameModeStatus.activeMarkerPath))")
        }

        var tempConfPath: String?
        if let confText = plan.newConfText {
            let tsFormatter = DateFormatter()
            tsFormatter.dateFormat = "yyyyMMdd-HHmmss"
            let backupDir = "\(backupRoot)/nvcontrol-gamemode-\(tsFormatter.string(from: Date()))"
            cmds.append("mkdir -p \(shellSingleQuote(backupDir))")
            let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("nvcontrol-gm-\(UUID().uuidString).conf")
            try confText.write(to: tmpURL, atomically: true, encoding: .utf8)
            tempConfPath = tmpURL.path
            let confDst = DriverCatalog.confPath
            cmds.append("if [ -f \(shellSingleQuote(confDst)) ]; then cp -p \(shellSingleQuote(confDst)) \(shellSingleQuote("\(backupDir)/nvrm610.conf")); fi")
            cmds.append("install -o root -g wheel -m 644 \(shellSingleQuote(tmpURL.path)) \(shellSingleQuote(confDst))")
        }

        defer {
            if let tempConfPath {
                try? FileManager.default.removeItem(atPath: tempConfPath)
            }
        }

        if !cmds.isEmpty {
            try await runPrivilegedShell(cmds.joined(separator: " && "))
        }
    }

    // MARK: - Universal S3 Sleep & Wake

    public static func parsePmsetOutput(_ text: String) -> [String: Int] {
        var values: [String: Int] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count == 2, let intVal = Int(parts[1]) else { continue }
            values[String(parts[0])] = intVal
        }
        return values
    }

    private static func readLittleEndianUInt32(_ data: Data) -> UInt32? {
        guard data.count >= 4 else { return nil }
        return UInt32(data[0])
            | (UInt32(data[1]) << 8)
            | (UInt32(data[2]) << 16)
            | (UInt32(data[3]) << 24)
    }

    private static func inspectS3AcpiTopology() -> (gpuAcpiPath: String, hasAcpiEdpMux: Bool, hasActiveIGpu: Bool) {
        var gpuAcpiPath = ""
        var hasAcpiEdpMux = false
        var hasActiveIGpu = false

        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOPCIDevice"), &iter) == KERN_SUCCESS,
              iter != 0 else {
            return (gpuAcpiPath, hasAcpiEdpMux, hasActiveIGpu)
        }
        defer { IOObjectRelease(iter) }

        while case let entry = IOIteratorNext(iter), entry != 0 {
            defer { IOObjectRelease(entry) }
            guard let classData = IORegistryEntryCreateCFProperty(entry, "class-code" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data,
                  let classCode = readLittleEndianUInt32(classData),
                  (classCode >> 16) == 0x03 else {
                continue
            }
            guard let vendorData = IORegistryEntryCreateCFProperty(entry, "vendor-id" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data,
                  let vendorId = readLittleEndianUInt32(vendorData) else {
                continue
            }

            if vendorId == 0x8086 || vendorId == 0x1002 {
                hasActiveIGpu = true
            } else if vendorId == 0x10de {
                if let path = IORegistryEntryCreateCFProperty(entry, "acpi-path" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String {
                    gpuAcpiPath = path
                    let acpiEntry = IORegistryEntryFromPath(kIOMainPortDefault, path)
                    if acpiEntry != 0 {
                        defer { IOObjectRelease(acpiEntry) }
                        var childIter: io_iterator_t = 0
                        if IORegistryEntryGetChildIterator(acpiEntry, "IOACPIPlane", &childIter) == KERN_SUCCESS, childIter != 0 {
                            defer { IOObjectRelease(childIter) }
                            while case let child = IOIteratorNext(childIter), child != 0 {
                                defer { IOObjectRelease(child) }
                                var nameBuf = io_name_t(
                                    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                                    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                                    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                                    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                                    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                                    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                                    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                                    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
                                )
                                if IORegistryEntryGetName(child, &nameBuf) == KERN_SUCCESS {
                                    let childName = withUnsafePointer(to: &nameBuf) {
                                        $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<io_name_t>.size) {
                                            String(cString: $0)
                                        }
                                    }
                                    if childName.hasPrefix("LCD") || childName.hasPrefix("EDP") || childName.hasPrefix("PNL") {
                                        hasAcpiEdpMux = true
                                    }
                                }
                                if !hasAcpiEdpMux,
                                   let adrProp = IORegistryEntryCreateCFProperty(child, "_ADR" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() {
                                    if let num = adrProp as? NSNumber {
                                        if (num.uint64Value & 0x0F00) == 0x0400 {
                                            hasAcpiEdpMux = true
                                        }
                                    } else if let data = adrProp as? Data, let adrVal = readLittleEndianUInt32(data) {
                                        if (adrVal & 0x0F00) == 0x0400 {
                                            hasAcpiEdpMux = true
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return (gpuAcpiPath, hasAcpiEdpMux, hasActiveIGpu)
    }

    public static func readS3SleepStatus(bootArgs: String? = nil) async -> S3SleepStatus {
        let resolvedBootArgs = if let bootArgs {
            bootArgs
        } else {
            await readBootArgs()
        }
        let tokens = Set(resolvedBootArgs.split(whereSeparator: \.isWhitespace).map(String.init))

        async let pmsetRes = runProcess(executable: "/usr/bin/pmset", arguments: ["-g"], timeoutSeconds: 3.0)
        async let topologyTask: (gpuAcpiPath: String, hasAcpiEdpMux: Bool, hasActiveIGpu: Bool) = Task.detached(priority: .utility) {
            inspectS3AcpiTopology()
        }.value
        async let deepIdleTask: Bool? = Task.detached(priority: .utility) {
            let rootDomain = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
            guard rootDomain != 0 else { return nil }
            defer { IOObjectRelease(rootDomain) }
            return IORegistryEntryCreateCFProperty(rootDomain, "IOPMDeepIdleSupported" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool
        }.value
        async let kextInfoTask: (patched: Bool, nvrmVer: String, nvrmFbVer: String) = Task.detached(priority: .utility) {
            (
                detectNvrmS3PatchBinary(),
                readBundleShortVersion(at: "/Library/Extensions/NVRM.kext/Contents/Info.plist"),
                readBundleShortVersion(at: "/Library/Extensions/NVRMFB.kext/Contents/Info.plist")
            )
        }.value

        let (pmRes, topology, deepIdle, kextInfo) = await (pmsetRes, topologyTask, deepIdleTask, kextInfoTask)
        let pmValues = parsePmsetOutput(pmRes.stdout)

        return S3SleepStatus(
            deepIdleSupported: deepIdle,
            hibernatemode: pmValues["hibernatemode"],
            standby: pmValues["standby"],
            autopoweroff: pmValues["autopoweroff"],
            powernap: pmValues["powernap"],
            proximitywake: pmValues["proximitywake"],
            gpuAcpiPath: topology.gpuAcpiPath,
            hasAcpiEdpMux: topology.hasAcpiEdpMux,
            hasActiveIGpu: topology.hasActiveIGpu,
            s3FixBootArgActive: tokens.contains("nvrms3fix=1"),
            legacyLoqS3BootArgActive: tokens.contains("nvrmloqs3=1"),
            nopmBootArgActive: tokens.contains("-nvrmnopm"),
            nvrmKextSupportsS3Fix: kextInfo.patched,
            installedNvrmVersion: kextInfo.nvrmVer,
            installedNvrmFbVersion: kextInfo.nvrmFbVer
        )
    }

    public static func readBundleShortVersion(at plistPath: String) -> String {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: plistPath)),
              let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return ""
        }
        if let short = dict["CFBundleShortVersionString"] as? String, !short.isEmpty {
            return short.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let ver = dict["CFBundleVersion"] as? String, !ver.isEmpty {
            return ver.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    public static func detectNvrmS3PatchBinary(at path: String = "/Library/Extensions/NVRM.kext/Contents/MacOS/NVRM") -> Bool {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else {
            return false
        }
        return data.range(of: Data("nvrms3fix".utf8)) != nil || data.range(of: Data("nvrmloqs3".utf8)) != nil
    }

    public static func applySafeS3Pmset() async throws {
        let cmd = "/usr/bin/pmset -a hibernatemode 0 standby 0 autopoweroff 0 && (/usr/bin/pmset -a powernap 0 2>/dev/null || true) && (/usr/bin/pmset -a proximitywake 0 2>/dev/null || true)"
        try await runPrivilegedShell(cmd)
    }

    public static func restoreDefaultPmset() async throws {
        let cmd = "/usr/bin/pmset -a hibernatemode 3 standby 1 autopoweroff 1 && (/usr/bin/pmset -a powernap 1 2>/dev/null || true)"
        try await runPrivilegedShell(cmd)
    }

    // MARK: - macOS UI Smoothness (Dock, Finder, Global Window Animations)

    private static func readPrefDouble(domain: CFString, key: String) -> Double? {
        guard let raw = CFPreferencesCopyAppValue(key as CFString, domain) else { return nil }
        if let num = raw as? NSNumber { return num.doubleValue }
        if let str = raw as? String { return Double(str) }
        return nil
    }

    private static func readPrefBool(domain: CFString, key: String) -> Bool? {
        guard let raw = CFPreferencesCopyAppValue(key as CFString, domain) else { return nil }
        if let num = raw as? NSNumber { return num.boolValue }
        if let str = raw as? String {
            let low = str.lowercased()
            if low == "true" || low == "1" || low == "yes" { return true }
            if low == "false" || low == "0" || low == "no" { return false }
        }
        return nil
    }

    public static func readMacOSUISmoothnessStatus() -> MacOSUISmoothnessStatus {
        let dock = "com.apple.dock" as CFString
        let finder = "com.apple.finder" as CFString
        let global = kCFPreferencesAnyApplication
        CFPreferencesAppSynchronize(dock)
        CFPreferencesAppSynchronize(finder)
        CFPreferencesAppSynchronize(global)

        return MacOSUISmoothnessStatus(
            dockAutohideDelay: readPrefDouble(domain: dock, key: "autohide-delay"),
            dockAutohideTimeModifier: readPrefDouble(domain: dock, key: "autohide-time-modifier"),
            dockExposeDuration: readPrefDouble(domain: dock, key: "expose-animation-duration"),
            springboardShowDuration: readPrefDouble(domain: dock, key: "springboard-show-duration"),
            springboardHideDuration: readPrefDouble(domain: dock, key: "springboard-hide-duration"),
            finderDisableAnimations: readPrefBool(domain: finder, key: "DisableAllAnimations"),
            automaticWindowAnimations: readPrefBool(domain: global, key: "NSAutomaticWindowAnimationsEnabled"),
            windowResizeTime: readPrefDouble(domain: global, key: "NSWindowResizeTime"),
            qlPanelAnimationDuration: readPrefDouble(domain: global, key: "QLPanelAnimationDuration")
        )
    }

    public static func applyMacOSUISmoothness() async throws {
        let cmds = [
            "/usr/bin/defaults write com.apple.dock autohide-delay -float 0",
            "/usr/bin/defaults write com.apple.dock autohide-time-modifier -float 0.15",
            "/usr/bin/defaults write com.apple.dock expose-animation-duration -float 0.12",
            "/usr/bin/defaults write com.apple.dock springboard-show-duration -float 0.1",
            "/usr/bin/defaults write com.apple.dock springboard-hide-duration -float 0.1",
            "/usr/bin/defaults write com.apple.finder DisableAllAnimations -bool true",
            "/usr/bin/defaults write -g NSAutomaticWindowAnimationsEnabled -bool false",
            "/usr/bin/defaults write -g NSWindowResizeTime -float 0.001",
            "/usr/bin/defaults write -g QLPanelAnimationDuration -float 0",
            "(/usr/bin/killall Dock 2>/dev/null || true)",
            "(/usr/bin/killall Finder 2>/dev/null || true)"
        ]
        let res = await runProcess(executable: "/bin/sh", arguments: ["-c", cmds.joined(separator: " && ")], timeoutSeconds: 8.0)
        if res.exitCode != 0 {
            throw SystemCommandError.executionFailed(res.stderr.isEmpty ? "defaults write failed" : res.stderr)
        }
    }

    public static func restoreMacOSUIDefaults() async throws {
        let cmds = [
            "(/usr/bin/defaults delete com.apple.dock autohide-delay 2>/dev/null || true)",
            "(/usr/bin/defaults delete com.apple.dock autohide-time-modifier 2>/dev/null || true)",
            "(/usr/bin/defaults delete com.apple.dock expose-animation-duration 2>/dev/null || true)",
            "(/usr/bin/defaults delete com.apple.dock springboard-show-duration 2>/dev/null || true)",
            "(/usr/bin/defaults delete com.apple.dock springboard-hide-duration 2>/dev/null || true)",
            "(/usr/bin/defaults delete com.apple.finder DisableAllAnimations 2>/dev/null || true)",
            "(/usr/bin/defaults delete -g NSAutomaticWindowAnimationsEnabled 2>/dev/null || true)",
            "(/usr/bin/defaults delete -g NSWindowResizeTime 2>/dev/null || true)",
            "(/usr/bin/defaults delete -g QLPanelAnimationDuration 2>/dev/null || true)",
            "(/usr/bin/killall Dock 2>/dev/null || true)",
            "(/usr/bin/killall Finder 2>/dev/null || true)"
        ]
        let res = await runProcess(executable: "/bin/sh", arguments: ["-c", cmds.joined(separator: " && ")], timeoutSeconds: 8.0)
        if res.exitCode != 0 {
            throw SystemCommandError.executionFailed(res.stderr.isEmpty ? "defaults delete failed" : res.stderr)
        }
    }

    public static func shaderCacheDirectories() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "/Library/GPUBundles/nvmtl/spvcache",
            "/Library/GPUBundles/nvmtl/aircache",
            "\(home)/Library/Caches/nvmtl",
            "\(home)/Library/Caches/com.nullmoth.nvmtl"
        ]
    }

    public static func computeShaderCacheBytes() -> Int64 {
        let fm = FileManager.default
        var total: Int64 = 0
        for dir in shaderCacheDirectories() {
            guard fm.fileExists(atPath: dir),
                  let en = fm.enumerator(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else {
                continue
            }
            for case let fileURL as URL in en {
                if let vals = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                   vals.isRegularFile == true {
                    total += Int64(vals.fileSize ?? 0)
                }
            }
        }
        return total
    }

    public static func listBackups() -> [BackupEntry] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: backupRoot) else { return [] }
        var entries: [BackupEntry] = []
        for item in items where !item.hasPrefix(".") && item != "NVRM-latest" {
            let full = "\(backupRoot)/\(item)"
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue else { continue }
            let attrs = try? fm.attributesOfItem(atPath: full)
            let mtime = attrs?[.modificationDate] as? Date
            let rollbackPath = "\(full)/rollback.sh"
            let hasRollback = fm.fileExists(atPath: rollbackPath)
            entries.append(BackupEntry(name: item, path: full, rollbackScriptPath: hasRollback ? rollbackPath : nil, modifiedAt: mtime))
        }
        return entries.sorted { ($0.modifiedAt ?? .distantPast) > ($1.modifiedAt ?? .distantPast) }
    }

    // MARK: - Privileged Actions (macOS Admin Prompt)

    public static func shellSingleQuote(_ str: String) -> String {
        "'" + str.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func runPrivilegedShell(_ script: String) async throws {
        let escapedForAppleScript = script
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = "do shell script \"\(escapedForAppleScript)\" with administrator privileges"
        let res = await runProcess(executable: "/usr/bin/osascript", arguments: ["-e", appleScript], timeoutSeconds: 180.0)
        if res.exitCode != 0 {
            let msg = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if msg.contains("-128") || msg.localizedCaseInsensitiveContains("User canceled") {
                throw SystemCommandError.cancelledByUser
            }
            throw SystemCommandError.executionFailed(msg.isEmpty ? "Command failed with code \(res.exitCode)" : msg)
        }
    }

    public static func applyPlan(_ plan: ApplyPlan) async throws {
        guard !plan.isEmpty else { return }
        var cmds: [String] = []
        let tsFormatter = DateFormatter()
        tsFormatter.dateFormat = "yyyyMMdd-HHmmss"
        let backupDir = "\(backupRoot)/nvcontrol-\(tsFormatter.string(from: Date()))"

        cmds.append("mkdir -p \(shellSingleQuote(backupDir))")

        var tempConfPath: String?
        if let confText = plan.newConfText {
            let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("nvcontrol-\(UUID().uuidString).conf")
            try confText.write(to: tmpURL, atomically: true, encoding: .utf8)
            tempConfPath = tmpURL.path
            let confDst = DriverCatalog.confPath
            cmds.append("if [ -f \(shellSingleQuote(confDst)) ]; then cp -p \(shellSingleQuote(confDst)) \(shellSingleQuote("\(backupDir)/nvrm610.conf")); fi")
            cmds.append("install -o root -g wheel -m 644 \(shellSingleQuote(tmpURL.path)) \(shellSingleQuote(confDst))")
        }

        if let bootArgs = plan.newBootArgs {
            cmds.append("/usr/sbin/nvram boot-args > \(shellSingleQuote("\(backupDir)/boot-args.txt")) 2>/dev/null || true")
            cmds.append("/usr/sbin/nvram \(shellSingleQuote("boot-args=\(bootArgs)"))")
        }

        defer {
            if let tempConfPath {
                try? FileManager.default.removeItem(atPath: tempConfPath)
            }
        }

        try await runPrivilegedShell(cmds.joined(separator: " && "))
    }

    public static func clearShaderCaches() async throws {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        for userDir in ["\(home)/Library/Caches/nvmtl", "\(home)/Library/Caches/com.nullmoth.nvmtl"] {
            if fm.fileExists(atPath: userDir) {
                try? fm.removeItem(atPath: userDir)
            }
        }
        let sysDirs = ["/Library/GPUBundles/nvmtl/spvcache", "/Library/GPUBundles/nvmtl/aircache"]
        var cmds: [String] = []
        for dir in sysDirs where fm.fileExists(atPath: dir) {
            cmds.append("find \(shellSingleQuote(dir)) -mindepth 1 -maxdepth 2 -delete")
        }
        if !cmds.isEmpty {
            try await runPrivilegedShell(cmds.joined(separator: " && "))
        }
    }

    public static func runRollbackScript(at path: String) async throws {
        guard path.hasPrefix("\(backupRoot)/"), path.hasSuffix("/rollback.sh") else {
            throw SystemCommandError.executionFailed("Refused rollback script outside \(backupRoot)")
        }
        try await runPrivilegedShell("/bin/bash \(shellSingleQuote(path))")
    }

    public static func installBundleToApplications(bundlePath: String) async throws {
        let source = URL(fileURLWithPath: bundlePath)
        let destination = URL(fileURLWithPath: "/Applications/NVControl.app")
        guard source.pathExtension == "app", source.standardizedFileURL != destination else {
            throw SystemCommandError.executionFailed("Not running from a .app bundle.")
        }
        let script = bundleInstallScript(source: source, destination: destination)
        if FileManager.default.isWritableFile(atPath: "/Applications") {
            let result = await runProcess(executable: "/bin/bash", arguments: ["-c", script], timeoutSeconds: 30)
            if result.exitCode == 0 { return }
            // Only retry permission failures with authorization, never a failed signature.
            guard result.exitCode == 77 else { throw SystemCommandError.executionFailed(result.stderr) }
        }
        try await runPrivilegedShell(script)
    }

    static func bundleInstallScript(source: URL, destination: URL) -> String {
        // Make a clean copy on the destination volume. Keep quarantine, but
        // exclude FinderInfo and resource forks that break strict validation.
        let template = destination.deletingLastPathComponent().appendingPathComponent(".nvcontrol.XXXXXXXX").path
        return """
        set -e
        dst=\(shellSingleQuote(destination.path))
        work=$(/usr/bin/mktemp -d \(shellSingleQuote(template))) || exit 77
        next="$work/NVControl.app"
        previous="$work/previous.app"
        trap 'if [ ! -e "$previous" ] && [ ! -L "$previous" ]; then /bin/rm -rf "$work"; fi' EXIT
        /usr/bin/ditto --norsrc --noextattr --qtn \(shellSingleQuote(source.path)) "$next"
        /usr/bin/codesign --verify --deep --strict -R='identifier "io.github.geekaudio.NVControl"' "$next"
        if [ "$(/usr/bin/id -u)" = 0 ]; then /usr/sbin/chown -R root:admin "$next"; fi
        if [ -L "$dst" ]; then exit 1; fi
        if [ -e "$dst" ]; then /bin/mv "$dst" "$previous" || exit 77; fi
        if ! /bin/mv "$next" "$dst"; then
            if [ -e "$previous" ]; then /bin/mv "$previous" "$dst"; fi
            exit 1
        fi
        /bin/rm -rf "$previous"
        """
    }

    public static func buildSanitizedDiagnosticsReport(
        gpu: GpuHardwareInfo,
        smi: SmiSnapshot,
        kernel: KernelTelemetry,
        kexts: [LoadedKextInfo],
        binaries: [DriverBinaryInfo],
        confText: String,
        bootArgs: String,
        vtd: VTDDiagnostics? = nil,
        interval: CounterInterval? = nil,
        displayModes: [String] = []
    ) -> String {
        let osVer = ProcessInfo.processInfo.operatingSystemVersionString
        let hostRAMGiB = Double(ProcessInfo.processInfo.physicalMemory) / (1024.0 * 1024.0 * 1024.0)
        var lines: [String] = [
            "=== NVControl Sanitized Diagnostics Report ===",
            "Generated: \(ISO8601DateFormatter().string(from: Date()))",
            "macOS: \(osVer)",
            String(format: "Host RAM: %.1f GiB", hostRAMGiB),
            "GPU: \(gpu.name) [\(gpu.architecture.rawValue)]",
            "Driver Package Version: \(readDriverVersion() ?? "unknown")",
            "VRAM: \(gpu.totalVramMB > 0 ? "\(gpu.totalVramMB) MB" : "unknown")",
            "Metal Working Set: \(gpu.recommendedVramMB) MB (detected=\(gpu.metalDetected), tensorCores=\(gpu.hasTensorCores))",
            "BAR1 Aperture: \(gpu.bar1.sizeLabel ?? "unknown")",
            "BAR1 CPU physical base: \(gpu.bar1.addressLabel ?? "unknown")",
            "Above 4G (observed PCI mapping >= 4 GiB): \(gpu.bar1.above4G.map { $0 ? "yes" : "no" } ?? "unknown")",
            "ReBAR (runtime): \(gpu.bar1.runtimeState.rawValue)",
            "ReBAR capability: \(gpu.bar1.hasRebarCapability.map { $0 ? "yes" : "no" } ?? "unknown")",
            "ReBAR (firmware): \(gpu.bar1.firmwareState.rawValue)",
            "BAR1 (firmware): \(gpu.bar1.firmwareMB.map { "\($0) MiB" } ?? "unknown")",
            "ReBAR maximum: \(gpu.bar1.maximumMB.map { "\($0) MiB" } ?? "unknown")",
            ""
        ]

        if let vtd {
            lines.append("Selected GPU / NVRM registry match: \(gpu.nvrmRegistryID == nil ? "unavailable" : "verified")")
            lines.append("DMA and counters are driver-wide. WindowServer records are process-wide.")
            lines.append(contentsOf: vtd.reportLines)
            lines.append("")
        }
        let telemetryHeader: String
        switch smi.source {
        case .rusd: telemetryHeader = "--- Live Telemetry (RUSD / nvmtl-smi) ---"
        case .iokit: telemetryHeader = "--- Live Telemetry (IOKit NVAccel PerformanceStatistics) ---"
        case .none: telemetryHeader = "--- Live Telemetry ---"
        }
        lines.append(telemetryHeader)
        if smi.available {
            lines.append("Temp: \(smi.temperatureC.map { String(format: "%.1f C", $0) } ?? "n/a")")
            lines.append("Power: \(smi.powerW.map { String(format: "%.1f W", $0) } ?? "n/a") / Enforced: \(smi.powerLimitEnforcedW.map { String(format: "%.1f W", $0) } ?? "n/a")")
            lines.append("Clocks: Graphics \(smi.graphicsClockMHz.map(String.init) ?? "n/a") MHz, Memory \(smi.memoryClockMHz.map(String.init) ?? "n/a") MHz, P-State \(smi.pstate ?? "n/a")")
            lines.append("Util: GPU \(smi.gpuUtilPct.map { "\($0)%" } ?? "n/a"), Mem \(smi.memoryUtilPct.map { "\($0)%" } ?? "n/a"), NVENC \(smi.nvencUtilPct.map { "\($0)%" } ?? "n/a"), NVDEC \(smi.nvdecUtilPct.map { "\($0)%" } ?? "n/a")")
        } else {
            lines.append("GPU telemetry unavailable (no RUSD or IOKit PerformanceStatistics)")
        }
        lines.append("")

        lines.append("--- Kernel Health (sysctl) ---")
        lines.append(String(format: "NVRM Wired RAM: %.1f MiB (peak %.1f MiB / cap %.1f MiB, refused %llu)",
                            kernel.wiredMiB, kernel.peakWiredMiB, kernel.capWiredMiB, kernel.refusedWiredAllocs))
        lines.append(String(format: "NVRMFB VRAM Mapped: %.1f MiB / Budget %.1f MiB",
                            kernel.vramMappedMiB, kernel.vramBudgetMiB))
        let totals = interval?.totals ?? kernel.displayCounters
        let waits = totals[.waits].map(String.init) ?? "unavailable"
        let timeouts = totals[.timeouts].map(String.init) ?? "unavailable"
        let maximum = kernel.measuredWaitMaxUs.map(String.init) ?? "unavailable"
        lines.append("NVAccel Surface GPU: waits=\(waits) timeouts=\(timeouts) max_us=\(maximum)")
        if let interval { lines.append(contentsOf: interval.reportLines) }
        for (index, mode) in displayModes.enumerated() {
            lines.append("Display mode \(index + 1): \(mode)")
        }
        if kernel.vramPrezeroHits > 0 || kernel.vramPrezeroMisses > 0 || kernel.vramPrezeroPoolBytes > 0 {
            lines.append(String(format: "NVRMFB VRAM Pre-Zero: hits=%llu misses=%llu (%.1f%%) pool=%.1f MiB",
                                kernel.vramPrezeroHits, kernel.vramPrezeroMisses, kernel.vramPrezeroHitRatePct, kernel.vramPrezeroPoolMiB))
        }
        lines.append(String(format: "Display Flips: count=%llu avg=%.0f us max=%llu us", kernel.flipCount, kernel.avgFlipUs, kernel.flipUsMax))
        lines.append(String(format: "macOS Swap: %.1f MiB used / %.1f MiB total", kernel.swapUsedMB, kernel.swapTotalMB))
        lines.append("")

        lines.append("--- Loaded Nullmoth Kexts ---")
        for k in kexts {
            lines.append("  \(k.bundleId) (\(k.version)) \(k.uuid)")
        }
        lines.append("")

        lines.append("--- Driver Binaries ---")
        for b in binaries {
            lines.append("  \(b.name): exists=\(b.exists) size=\(b.sizeBytes) sha256=\(b.sha256Short)")
        }
        lines.append("")

        lines.append("--- boot-args ---")
        lines.append(bootArgs.isEmpty ? "(empty)" : bootArgs)
        lines.append("")

        lines.append("--- nvrm610.conf ---")
        lines.append(confText.isEmpty ? "(missing)" : confText)

        let raw = lines.joined(separator: "\n") + "\n"
        return TelemetryParsers.sanitizeDiagnostics(raw, username: NSUserName())
    }
}

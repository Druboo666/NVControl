import Foundation
import IOKit

/// Readings for one GPU. The framebuffer's BAR1 budget and the memory-controller
/// busy percentage are different metrics from physical memory in use.
public struct MenuSensors: Equatable, Sendable, Codable {
    public struct Fan: Equatable, Identifiable, Sendable, Codable {
        public let id: Int
        public let rpm: Int
    }
    public var sample = SmiSnapshot()
    var sampledAt: Date?
    var acceleratorID: UInt64?
    var pciID: UInt64?
    public var averagePowerW: Double?
    /// Instant power over the last minute, for cards whose driver reports no average (RTX 20).
    struct PowerPoint: Equatable, Sendable, Codable {
        let time: Date
        let watts: Double
    }
    var powerHistory: [PowerPoint] = []
    public var fans: [Fan] = []
    public var memoryTemperature: Int?
    var registryMemoryTemperature: Bool = false
    public var usedMiB: Int?
    public var totalMiB: Int?
    public var generation: Int?
    public var lanes: Int?
    public var usesSMC = false

    public init() {}

    /// Fill only a short-lived first paint. Never retain numeric readings across
    /// device changes or reuse the previous frame as a live sample.
    public mutating func fillPreview(from recent: Self, now: Date) {
        guard let acceleratorID, let pciID, acceleratorID == recent.acceleratorID,
              pciID == recent.pciID, let timestamp = recent.sampledAt,
              (0...18).contains(now.timeIntervalSince(timestamp)) else { return }
        let native = self
        self = recent
        // Never resurrect a registry reading withdrawn by the driver.
        if native.memoryTemperature != nil || recent.registryMemoryTemperature {
            memoryTemperature = native.memoryTemperature
            registryMemoryTemperature = native.registryMemoryTemperature
        }
        usedMiB = native.usedMiB ?? usedMiB
        totalMiB = native.totalMiB ?? totalMiB
        generation = native.generation ?? generation
        lanes = native.lanes ?? lanes
        sample = recent.sample.merged(withFallback: native.sample)
        sample.gpuUtilPct = native.sample.gpuUtilPct ?? sample.gpuUtilPct
    }

    /// The driver's own average always wins. Otherwise use the mean of at least two instant readings.
    mutating func averagePower(following previous: Self?, now: Date) {
        guard averagePowerW == nil else { return }
        if let previous, previous.acceleratorID == acceleratorID, previous.pciID == pciID {
            powerHistory = previous.powerHistory.filter { (0...60).contains(now.timeIntervalSince($0.time)) }
        }
        if let watts = sample.powerW { powerHistory.append(PowerPoint(time: now, watts: watts)) }
        guard powerHistory.count > 1 else { return }
        averagePowerW = powerHistory.reduce(0) { $0 + $1.watts } / Double(powerHistory.count)
    }

    public var link: String? {
        guard let generation, let lanes else { return nil }
        return "Gen\(generation) ×\(lanes)"
    }

    static func decodeLink(_ raw: Int) -> (Int, Int)? {
        let speed = raw & 15
        let width = (raw >> 4) & 63
        guard (1...6).contains(speed), [1, 2, 4, 8, 12, 16, 32].contains(width) else { return nil }
        return (speed, width)
    }

    mutating func readNative(statistics: [String: Any], accumulated: [String: Any]?, fanRPM: [String: Any]?,
                             linkStatus: Int?, installedMiB: Int,
                             acceleratorProperty: (String) -> Any? = { _ in nil }) {
        sample = TelemetryParsers.parseIOKitPerformanceStatistics(statistics)
        func integer(_ value: Any?) -> Int? {
            guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  let result = Int(exactly: n), result >= 0 else { return nil }
            return result
        }
        func memoryCelsius(_ raw: Any?) -> Int? {
            guard let n = raw as? NSNumber, !["f", "d"].contains(String(cString: n.objCType)),
                  let value = integer(n), (1...125).contains(value) else { return nil }
            return value
        }
        // Both keys describe the same sample. Prefer the atomic statistics
        // dictionary; only consult the tagged fallback on this exact NVAccel.
        memoryTemperature = memoryCelsius(statistics["GPU Memory Temperature(C)"])
        if memoryTemperature == nil,
           acceleratorProperty("NVRMVRAMTemperatureSource") as? String == "ga102-bar0-e2a8" {
            memoryTemperature = memoryCelsius(acceleratorProperty("NVRMVRAMTemperatureC"))
        }
        registryMemoryTemperature = memoryTemperature != nil
        if let raw = linkStatus, let (gen, width) = Self.decodeLink(raw) {
            generation = gen
            lanes = width
        }
        if let bytes = integer(accumulated?["inUseVidMemoryBytes"]) ?? integer(statistics["inUseVidMemoryBytes"]),
           installedMiB > 0, installedMiB <= Int.max / 1_048_576, bytes <= installedMiB * 1_048_576 {
            usedMiB = bytes / 1_048_576
            totalMiB = installedMiB
        }
        fans = (fanRPM ?? [:]).compactMap { key, value in
            guard let slot = Int(key), String(slot) == key, (0..<16).contains(slot),
                  let rpm = integer(value), rpm <= 30_000 else { return nil }
            return Fan(id: slot, rpm: rpm)
        }.sorted { $0.id < $1.id }
        sample.graphicsClockMHz = integer(statistics["Core Clock(MHz)"])
        sample.memoryClockMHz = integer(statistics["Memory Clock(MHz)"])
        if let mw = integer(statistics["GPU Instant Power(mW)"]) {
            sample.powerW = Double(mw) / 1000
        } else if let w = integer(statistics["Instant Power(W)"]) {
            sample.powerW = Double(w)
        }
    }

    /// Optional read-only compatibility with zzzyy678/SMCNvidiaGPU. Its sysctls
    /// identify no PCI device, so never use them on an ambiguous system.
    mutating func supplement(singleGPU: Bool, read: (String) -> Int?) {
        guard singleGPU, read("kern.nvgpulive") == 1 else { return }
        func value(_ key: String, in range: ClosedRange<Int>) -> Int? {
            guard let v = read("kern." + key), range.contains(v) else { return nil }
            return v
        }
        let before = self
        memoryTemperature = memoryTemperature ?? value("nvgpuvramtemp", in: 1...130)
        if fans.isEmpty, let count = value("nvgpufancount", in: 1...8) {
            fans = (0..<count).compactMap { id in
                value("nvgpufan\(id)", in: 0...30_000).map { Fan(id: id, rpm: $0) }
            }
        }
        if usedMiB == nil, let total = value("nvgvramtotal", in: 1...1_048_576),
           let used = value("nvgvramused", in: 0...total) {
            totalMiB = total
            usedMiB = used
        }
        if link == nil, let gen = value("nvgpupciegen", in: 1...6),
           let width = value("nvgpupciewidth", in: 1...32),
           Self.decodeLink((width << 4) | gen) != nil {
            generation = gen
            lanes = width
        }
        if sample.powerW == nil, let mw = value("nvgpuinstpower", in: 1...2_000_000) {
            sample.powerW = Double(mw) / 1000
        }
        if averagePowerW == nil, let mw = value("nvgpupower", in: 1...2_000_000) {
            averagePowerW = Double(mw) / 1000
        }
        sample.graphicsClockMHz = sample.graphicsClockMHz ?? value("nvggpcclk", in: 1...20_000)
        sample.memoryClockMHz = sample.memoryClockMHz ?? value("nvgdramclk", in: 1...50_000)
        if sample.temperatureC == nil, let temp = value("nvgputemp", in: 1...125) {
            sample.temperatureC = Double(temp)
        }
        if sample.gpuUtilPct == nil, let busy = value("nvgutil", in: 0...10_000) {
            sample.gpuUtilPct = busy / 100
        }
        usesSMC = self != before
    }

    public var fanReadings: [Fan] {
        if !fans.isEmpty { return fans }
        guard let rpm = sample.fanRPM, (0...30_000).contains(rpm) else { return [] }
        return [Fan(id: 0, rpm: rpm)]
    }
}

extension SystemAccess {
    public static func soleMenuGPU() -> GpuHardwareInfo? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("NVAccel"), &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }
        let device = IOIteratorNext(iterator)
        guard device != 0 else { return nil }
        defer { IOObjectRelease(device) }
        let second = IOIteratorNext(iterator)
        if second != 0 {
            IOObjectRelease(second)
            return nil
        }
        var id: UInt64 = 0
        guard IOIteratorIsValid(iterator) != 0, IORegistryEntryGetRegistryEntryID(device, &id) == KERN_SUCCESS
        else { return nil }
        let memory = readGpuMemory(registryID: id)
        guard memory.nvrmRegistryID != nil else { return nil }
        var info = GpuHardwareInfo()
        info.nvrmRegistryID = id
        info.totalVramMB = memory.totalMB ?? 0
        return info
    }

    public static func menuPreview(for gpu: GpuHardwareInfo) -> MenuSensors {
        menuSnapshot(for: gpu).0
    }

    /// Resolve Metal's selected service to its PCI parent. The NVAccel service
    /// and NVRM are siblings. The helper only exposes an ordinal, so use it
    /// only when the selected GPU is the sole NVIDIA device.
    static func menuSnapshot(for gpu: GpuHardwareInfo) -> (MenuSensors, Bool) {
        var result = MenuSensors()
        guard let registryID = gpu.nvrmRegistryID,
              let match = IORegistryEntryIDMatching(registryID) else { return (result, false) }
        let selected = IOServiceGetMatchingService(kIOMainPortDefault, match)
        guard selected != 0 else { return (result, false) }
        defer { IOObjectRelease(selected) }
        var pci: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(selected, kIOServicePlane, &pci) == KERN_SUCCESS else { return (result, false) }
        defer { IOObjectRelease(pci) }
        guard IOObjectConformsTo(pci, "IOPCIDevice") != 0 else { return (result, false) }
        func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("NVAccel"), &iter) == KERN_SUCCESS
        else { return (result, false) }
        defer { IOObjectRelease(iter) }
        var found = false
        var count = 0
        while true {
            let service = IOIteratorNext(iter)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }
            count += 1
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(service, kIOServicePlane, &parent) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(parent) }
            guard IOObjectIsEqualTo(parent, pci) != 0 else { continue }
            var accelID: UInt64 = 0
            var pciID: UInt64 = 0
            guard !found, IORegistryEntryGetRegistryEntryID(service, &accelID) == KERN_SUCCESS,
                  IORegistryEntryGetRegistryEntryID(pci, &pciID) == KERN_SUCCESS else { return (MenuSensors(), false) }
            found = true
            result.acceleratorID = accelID
            result.pciID = pciID
            result.readNative(statistics: property(service, "PerformanceStatistics") as? [String: Any] ?? [:],
                              accumulated: property(service, "PerformanceStatisticsAccum") as? [String: Any],
                              fanRPM: property(service, "NVRMFanRPM") as? [String: Any],
                              linkStatus: (property(pci, "IOPCIExpressLinkStatus") as? NSNumber)?.intValue,
                              installedMiB: gpu.totalVramMB,
                              acceleratorProperty: { property(service, $0) })
        }
        guard found, count == 1, IOIteratorIsValid(iter) != 0 else { return (result, false) }
        var drivers: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("NVRM"), &drivers) == KERN_SUCCESS
        else { return (result, false) }
        defer { IOObjectRelease(drivers) }
        let driver = IOIteratorNext(drivers)
        guard driver != 0 else { return (result, false) }
        defer { IOObjectRelease(driver) }
        let other = IOIteratorNext(drivers)
        if other != 0 {
            IOObjectRelease(other)
            return (result, false)
        }
        var owner: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(driver, kIOServicePlane, &owner) == KERN_SUCCESS else { return (result, false) }
        defer { IOObjectRelease(owner) }
        return (result, IOObjectIsEqualTo(owner, pci) != 0 && IOIteratorIsValid(drivers) != 0)
    }
}

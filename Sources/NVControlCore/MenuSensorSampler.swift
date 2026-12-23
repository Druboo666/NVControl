import Foundation

/// State is local to one open panel. A controller can stop only after a
/// positive observation on this device and another, distinct firmware sample.
struct MenuFanHistory: Sendable {
    private var device: UInt64?
    private var token: UInt64?
    private var known: Set<Int> = []

    mutating func readings(device id: UInt64, token next: UInt64?, slots: [Int: Int]) -> [MenuSensors.Fan] {
        if id != device { self = Self(); device = id }
        guard let next, next > 0 else { return [] }
        let changed = token != nil && next != token
        token = next
        var result: [MenuSensors.Fan] = []
        for slot in slots.keys.sorted() {
            guard (0..<16).contains(slot), let rpm = slots[slot], (0...30_000).contains(rpm) else { continue }
            if rpm > 0 { known.insert(slot) }
            guard rpm > 0 || (changed && known.contains(slot)) else { continue }
            result.append(.init(id: slot, rpm: rpm))
        }
        return result
    }
}

extension MenuSensors {
    /// Accept only the per-accelerator protocol. Older helpers interpret an
    /// unknown command as ordinal zero, so a successful exit alone is insufficient.
    mutating func acceptSensorReport(_ text: String, accelerator: UInt64, pci: UInt64,
                                     history: inout MenuFanHistory) -> Bool {
        var fields: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let pair = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard pair.count == 2, fields.updateValue(String(pair[1]), forKey: String(pair[0])) == nil else { return false }
        }
        guard accelerator > 0, pci > 0, fields["sensors_version"] == "1",
              fields["nvaccel_registry_id"] == String(accelerator),
              fields["pci_registry_id"] == String(pci) else { return false }
        func number(_ name: String, _ range: ClosedRange<Double>) -> Double? {
            guard let raw = fields[name], let n = Double(raw), n.isFinite, range.contains(n) else { return nil }
            return n
        }
        let common = ["pstate", "power_limit_w", "util_gpu_pct", "util_memory_pct", "util_nvenc_pct",
                      "util_nvdec_pct", "throttle_reasons"]
        let values = common.compactMap { key in fields[key].map { "\(key) \($0)" } }
        let report = TelemetryParsers.parseSmiOutput(values.joined(separator: "\n"))
        sample = report.merged(withFallback: sample)
        if let n = number("temperature_c", 1...130) { sample.temperatureC = n }
        if let n = number("vram_temperature_c", 1...130) {
            memoryTemperature = Int(n.rounded())
            registryMemoryTemperature = false
        }
        if let n = number("power_w", 0...2000) { sample.powerW = n }
        averagePowerW = number("average_power_w", 0...2000)
        if let n = number("clock_mhz_graphics", 1...20_000) { sample.graphicsClockMHz = Int(n.rounded()) }
        if let n = number("clock_mhz_memory", 1...50_000) { sample.memoryClockMHz = Int(n.rounded()) }
        if sample.powerW != nil || sample.temperatureC != nil { sample.available = true }
        var slots: [Int: Int] = [:]
        for index in 0..<16 {
            slots[index] = fields["fan_slot_\(index)_raw_rpm"].flatMap(Int.init)
        }
        let measured = history.readings(device: accelerator, token: fields["fan_sample"].flatMap(UInt64.init), slots: slots)
        if !measured.isEmpty { fans = measured }
        // EVGA iCX2 cards: the card's own controller drives fans 2 and 3, and the driver's other slots repeat fan 1.
        if let first = slots[0], (0...30_000).contains(first),
           let second = number("icx_fan_2_rpm", 0...30_000), let third = number("icx_fan_3_rpm", 0...30_000) {
            fans = [.init(id: 0, rpm: first), .init(id: 1, rpm: Int(second)), .init(id: 2, rpm: Int(third))]
        }
        return true
    }
}

public struct MenuSensorSampler: Sendable {
    private let helper: String?
    private let acceptsRegistryID: Bool
    private var history = MenuFanHistory()
    private var previous: MenuSensors?

    public init(helper fallback: String?, continuing recent: MenuSensors? = nil) {
        previous = recent
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/nvmtl-smi").path
        let helper = FileManager.default.isExecutableFile(atPath: bundled) ? bundled : fallback
        self.helper = helper
        // Inspect only the trusted helper selected by NVControl, once per panel.
        // Never probe a legacy executable with an unsupported GPU selector.
        if let helper, let binary = try? Data(contentsOf: URL(fileURLWithPath: helper), options: .mappedIfSafe) {
            acceptsRegistryID = binary.range(of: Data("--sensors".utf8)) != nil
                && binary.range(of: Data("sensors_version 1".utf8)) != nil
        } else { acceptsRegistryID = false }
    }

    public mutating func sample(for gpu: GpuHardwareInfo) async -> MenuSensors {
        var (sensors, single) = SystemAccess.menuSnapshot(for: gpu)
        if acceptsRegistryID, let helper, let id = sensors.acceleratorID, let pci = sensors.pciID {
            let report = await SystemAccess.runProcess(executable: helper, arguments: ["--sensors", String(id)],
                                                       timeoutSeconds: 4.5)
            guard !Task.isCancelled, report.exitCode == 0,
                  sensors.acceptSensorReport(report.stdout, accelerator: id, pci: pci, history: &history)
            else {
                history = MenuFanHistory()
                return sensors
            }
        } else if single, !acceptsRegistryID, let helper {
            let report = await SystemAccess.runProcess(executable: helper, arguments: ["0"], timeoutSeconds: 4.5)
            if report.exitCode == 0 {
                let fresh = TelemetryParsers.parseSmiOutput(report.stdout, pstateEncoding: .legacyRUSDBitmask)
                if fresh.available { sensors.sample = fresh.merged(withFallback: sensors.sample) }
            }
        } else {
            history = MenuFanHistory()
        }
        sensors.supplement(singleGPU: single) { SystemAccess.readSysctlInt32($0).map(Int.init) }
        let now = Date()
        sensors.averagePower(following: previous, now: now)
        sensors.sampledAt = now
        previous = sensors
        return sensors
    }
}

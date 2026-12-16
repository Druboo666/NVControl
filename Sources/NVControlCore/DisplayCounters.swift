import Foundation

public enum DisplayCounter: String, CaseIterable, Sendable {
    case waits = "nvaccel_surface_gpu_waits"
    case wait4 = "nvaccel_surface_gpu_wait_4ms"
    case wait12 = "nvaccel_surface_gpu_wait_12ms"
    case waitFrame = "nvaccel_surface_gpu_wait_16ms"
    case timeouts = "nvaccel_surface_gpu_timeouts"
    case expired = "nvaccel_iop_copy_expired"
    case skipped = "nvaccel_iop_copy_skip"
    case limit = "nvaccel_iop_copy_limit"
    case firstLate = "nvaccel_iop_copy_first_late"
    case rearmLate = "nvaccel_iop_copy_rearm_late"
    case deadline = "nvaccel_iop_copy_deadline"
    case overlap = "nvaccel_iop_copy_overlap"
    case rejected = "nvaccel_iop_copy_rejected"
    case latchTimeouts = "nvrmfb_flip_latch_timeouts"
    case head0 = "nvrmfb_copy_present_latched_h0"
    case head1 = "nvrmfb_copy_present_latched_h1"
}

public struct CounterInterval: Equatable, Sendable {
    public private(set) var totals: [DisplayCounter: UInt64] = [:]
    public private(set) var changes: [DisplayCounter: UInt64] = [:]
    public private(set) var seconds: TimeInterval?
    private var timestamp: TimeInterval?
    private var generation: [LoadedKextInfo] = []

    public init() {}

    var reportLines: [String] {
        let elapsed = seconds.map { String(format: "%.3f s", $0) } ?? "insufficient samples"
        var lines = [
            "Driver counters (interval: \(elapsed))",
            "Wait thresholds overlap: >=4 ms, >=12 ms, >=16.667 ms (16ms counter).",
            "Expired copies can also count as skipped. These counters do not measure video drops.",
            "h0/h1 count completed copy flips by head, independently of display mode Hz."
        ]
        for counter in DisplayCounter.allCases {
            let total = totals[counter].map(String.init) ?? "unknown"
            let delta = changes[counter].map(String.init) ?? "unknown"
            lines.append("  debug.\(counter.rawValue): total=\(total) delta=\(delta)")
        }
        return lines
    }

    public mutating func record(_ sample: [DisplayCounter: UInt64], at now: TimeInterval, kexts: [LoadedKextInfo]) {
        let drivers = kexts.filter { ["com.nullmoth.NVAccel", "com.nullmoth.NVRM", "com.nullmoth.NVRMFB"].contains($0.bundleId) }
        defer {
            timestamp = now
            generation = drivers
            totals = sample
        }

        // A backwards jump invalidates the whole interval, including counters
        // which may already have caught up since a reset.
        changes = [:]
        seconds = nil
        guard let timestamp, now > timestamp, drivers == generation, !drivers.isEmpty,
              !sample.isEmpty, sample.keys == totals.keys else { return }
        var differences: [DisplayCounter: UInt64] = [:]
        for (key, value) in sample {
            guard let previous = totals[key], value >= previous else { return }
            differences[key] = value - previous
        }
        seconds = now - timestamp
        changes = differences
    }
}

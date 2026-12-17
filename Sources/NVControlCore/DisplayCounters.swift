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
    case tail0 = "nvaccel_iop_copy_tail_h0"
    case tailOK0 = "nvaccel_iop_copy_tail_ok_h0"
    case tailBusy0 = "nvaccel_iop_copy_tail_busy_h0"
    case tailExpired0 = "nvaccel_iop_copy_tail_expired_h0"
    case tailCancelled0 = "nvaccel_iop_copy_tail_cancelled_h0"
    case tail1 = "nvaccel_iop_copy_tail_h1"
    case tailOK1 = "nvaccel_iop_copy_tail_ok_h1"
    case tailBusy1 = "nvaccel_iop_copy_tail_busy_h1"
    case tailExpired1 = "nvaccel_iop_copy_tail_expired_h1"
    case tailCancelled1 = "nvaccel_iop_copy_tail_cancelled_h1"
    case phaseChecks0 = "nvrmfb_vbl_phase_checks_h0"
    case phaseLate0 = "nvrmfb_vbl_phase_late_h0"
    case phaseDeferred0 = "nvrmfb_vbl_phase_deferred_h0"
    case phaseChecks1 = "nvrmfb_vbl_phase_checks_h1"
    case phaseLate1 = "nvrmfb_vbl_phase_late_h1"
    case phaseDeferred1 = "nvrmfb_vbl_phase_deferred_h1"
    case referenceReady = "nvrmfb_vbl_phase_reference_ready_h0"
    case referenceChecks = "nvrmfb_vbl_phase_reference_checks_h0"
    case referenceExtra = "nvrmfb_vbl_phase_reference_extra_h0"
    case primed = "nvrmfb_vram_prezero_primed"
    case primeHits = "nvrmfb_vram_prezero_prime_hits"
    case displayHits = "nvrmfb_vram_prezero_display_hits"
    case displayMisses = "nvrmfb_vram_prezero_display_misses"

    public enum Group: String, CaseIterable, Identifiable, Sendable {
        case general, retries, phase, prezero

        public var id: Self { self }

        public var highlights: [[DisplayCounter]] {
            switch self {
            case .general: [[.waitFrame], [.expired]]
            case .retries: [[.tailOK0, .tail0], [.tailOK1, .tail1]]
            case .phase: [[.phaseLate0, .phaseDeferred0], [.phaseLate1, .phaseDeferred1]]
            case .prezero: [[.displayHits], [.displayMisses]]
            }
        }

        /// H0 and H1 represent driver heads, independent of NSScreen order.
        public var pairs: [(h0: DisplayCounter, h1: DisplayCounter)] {
            switch self {
            case .retries: [(.tail0, .tail1), (.tailOK0, .tailOK1), (.tailBusy0, .tailBusy1),
                            (.tailExpired0, .tailExpired1), (.tailCancelled0, .tailCancelled1)]
            case .phase: [(.phaseChecks0, .phaseChecks1), (.phaseLate0, .phaseLate1), (.phaseDeferred0, .phaseDeferred1)]
            case .general, .prezero: []
            }
        }
    }
    public var group: Group {
        switch self {
        case .tail0, .tailOK0, .tailBusy0, .tailExpired0, .tailCancelled0,
             .tail1, .tailOK1, .tailBusy1, .tailExpired1, .tailCancelled1: return .retries
        case .phaseChecks0, .phaseLate0, .phaseDeferred0, .phaseChecks1, .phaseLate1, .phaseDeferred1,
             .referenceReady, .referenceChecks, .referenceExtra: return .phase
        case .primed, .primeHits, .displayHits, .displayMisses: return .prezero
        default: return .general
        }
    }
}

/// These sysctls describe the current policy, not monotonically increasing counters.
public struct DisplayPolicy: Equatable, Sendable {
    public enum Phase: String, Sendable { case off, observe, guardLate, unavailable }
    public enum Reference: Int32, Sendable {
        case inactive, sinkMismatch, policyMismatch, rasterMismatch, timingMismatch
        case bootTiming, requestedClock, calibratedClock
    }

    public var retry: Int32?
    public var phaseMask: Int32?
    public var referenceSource: Int32?
    public init() {}

    public var reference: Reference? { referenceSource.flatMap(Reference.init(rawValue:)) }

    public func phase(head: Int) -> Phase {
        guard let phaseMask, (0...1).contains(head) else { return .unavailable }
        guard (0...15).contains(phaseMask) else { return .off }
        // As in NvrmVblPhase::mode, conflicting guard and observe bits disable that head.
        switch (phaseMask >> head) & 5 {
        case 1: return .guardLate
        case 4: return .observe
        default: return .off
        }
    }

    var reportLines: [String] {
        var budget = ""
        switch retry {
        case 3: budget = " (12 attempts, 4 ms)"
        case 5: budget = " (up to 2 extra callbacks per head after 12 lock misses, 6 ms total)"
        default: break
        }
        let source = reference.map { String(describing: $0) } ?? "unavailable"
        return [
            "debug.nvaccel_iop_copy_retry=\(retry.map(String.init) ?? "unavailable")\(budget)",
            "debug.nvrmfb_vbl_phase_mask=\(phaseMask.map(String.init) ?? "unavailable") h0=\(phase(head: 0).rawValue) h1=\(phase(head: 1).rawValue)",
            "debug.nvrmfb_vbl_phase_reference_source_h0=\(referenceSource.map(String.init) ?? "unavailable") (\(source))",
            "reference_extra counts additional late callbacks identified by the reference."
        ]
    }
}

public struct CounterInterval: Equatable, Sendable {
    public private(set) var totals: [DisplayCounter: UInt64] = [:]
    public private(set) var changes: [DisplayCounter: UInt64] = [:]
    public private(set) var seconds: TimeInterval?
    public private(set) var policy = DisplayPolicy()
    private var timestamp: TimeInterval?
    private var generation: [LoadedKextInfo] = []

    public init() {}

    var reportLines: [String] {
        let elapsed = seconds.map { String(format: "%.3f s", $0) } ?? "pending"
        var lines = [
            "Driver counters (interval: \(elapsed))",
            "Wait thresholds overlap: >=4 ms, >=12 ms, >=16.667 ms (16ms counter).",
            "Expired copies can also count as skipped. These counters do not measure video drops.",
            "h0/h1 count completed copy flips by head, independently of display mode Hz."
        ]
        lines.append(contentsOf: policy.reportLines)
        for counter in DisplayCounter.allCases {
            let total = totals[counter].map(String.init) ?? "unavailable"
            let delta = changes[counter].map(String.init) ?? (totals[counter] == nil ? "unavailable" : "pending")
            lines.append("  debug.\(counter.rawValue): total=\(total) delta=\(delta)")
        }
        return lines
    }

    public mutating func record(_ sample: [DisplayCounter: UInt64], at now: TimeInterval,
                                kexts: [LoadedKextInfo], policy nextPolicy: DisplayPolicy = DisplayPolicy()) {
        let drivers = kexts.filter { ["com.nullmoth.NVAccel", "com.nullmoth.NVRM", "com.nullmoth.NVRMFB"].contains($0.bundleId) }
        defer {
            timestamp = now
            generation = drivers
            totals = sample
            policy = nextPolicy
        }

        // A backwards jump invalidates the whole interval, including counters
        // which may already have caught up since a reset.
        changes = [:]
        seconds = nil
        guard let timestamp, now > timestamp, drivers == generation, !drivers.isEmpty, policy == nextPolicy,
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

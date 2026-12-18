import Foundation

/// Display IDs and driver heads are different namespaces. Match only a unique
/// display identity on both sides. A missing serial is useful only for a unique model.
public struct FlowDisplay: Identifiable, Equatable, Sendable {
    public struct Identity: Equatable, Sendable {
        let vendor, product, serial: UInt32
        func matches(_ other: Self) -> Bool {
            vendor != 0 && product != 0 && vendor == other.vendor && product == other.product
                && (serial == 0 || other.serial == 0 || serial == other.serial)
        }
    }
    struct Output: Sendable {
        let identity: Identity
        let name: String
        let head: Int
        let registry: UInt64
        let gpu: UInt64?
        var privateCopyProvider: Bool? = nil
    }

    public let id: UInt32
    let identity: Identity
    public var name: String
    public let mode: String
    public let mirror: UInt32?
    public private(set) var head: Int?
    public private(set) var framebuffer: UInt64?
    fileprivate var privateCopyProvider: Bool?

    init(id: UInt32, identity: Identity, name: String, mode: String, mirror: UInt32?) {
        self.id = id
        self.identity = identity
        self.name = name
        self.mode = mode
        self.mirror = mirror
    }

    static func resolve(_ screens: [Self], outputs: [Output]) -> [Self] {
        // Driver counters are global. An identically numbered head on another
        // GPU must not be attributed to either display.
        guard Set(outputs.compactMap(\.gpu)).count <= 1 else { return screens }
        return screens.map { screen in
            var result = screen
            let matches = outputs.filter { screen.identity.matches($0.identity) }
            guard matches.count == 1, let output = matches.first, (0..<8).contains(output.head),
                  outputs.filter({ $0.head == output.head }).count == 1,
                  screens.filter({ $0.identity.matches(output.identity) }).count == 1 else { return result }
            result.head = output.head
            result.framebuffer = output.registry
            result.privateCopyProvider = output.privateCopyProvider
            if !output.name.isEmpty { result.name = output.name }
            return result
        }
    }
}

/// One snapshot, all heads, taken outside the graphics/UI update loop.
public struct FlowSnapshot: Sendable {
    let time: TimeInterval
    let trace: Int32?
    let metrics: [String: UInt64]
    public let displays: [FlowDisplay]
    var copyDisabled = false

    func difference(from previous: Self) -> FlowInterval? {
        let elapsed = time - previous.time
        guard elapsed > 0, elapsed <= 4, displays == previous.displays,
              trace == previous.trace, copyDisabled == previous.copyDisabled,
              metrics.keys == previous.metrics.keys else { return nil }
        var changes: [String: UInt64] = [:]
        for (key, value) in metrics {
            guard let old = previous.metrics[key], value >= old else { return nil }
            changes[key] = value - old
        }
        return FlowInterval(seconds: elapsed, changes: changes, tracing: trace == 1, copyDisabled: copyDisabled)
    }
}

public struct FlowInterval: Sendable {
    public let seconds: Double
    let changes: [String: UInt64]
    public let tracing: Bool
    var copyDisabled = false

    public var copyCount: UInt64? { changes["nvrmfb_copy_present_gpu_completed"] }
    public var copyMS: Double? {
        guard let count = copyCount, count > 0, let us = changes["nvrmfb_copy_present_gpu_us"] else { return nil }
        return Double(us) / Double(count) / 1000
    }
    public var latched: UInt64? { changes["nvrmfb_copy_present_latched"] }
    public var longWaits: UInt64? { changes[DisplayCounter.waitFrame.rawValue] }
    public var waits: UInt64? { changes[DisplayCounter.waits.rawValue] }
    public var timeouts: UInt64? { changes[DisplayCounter.timeouts.rawValue] }
    public var expired: UInt64? { changes[DisplayCounter.expired.rawValue] }
    public var marks: UInt64? { changes["nvaccel_surface_gpu_marks"] }

    public enum CopyActivity {
        case active, inactive, pathDisabled, unavailable
    }

    public func copyActivity(_ display: FlowDisplay) -> CopyActivity {
        guard let count = output(display)?.copies else { return .unavailable }
        if count > 0 { return .active }
        if copyDisabled || display.privateCopyProvider == false { return .pathDisabled }
        return .inactive
    }

    public func output(_ display: FlowDisplay) -> Output? {
        guard let h = display.head else { return nil }
        return Output(copies: changes["nvrmfb_copy_present_gpu_h\(h)"],
                      flips: changes["nvrmfb_copy_present_latched_h\(h)"],
                      late: changes["nvrmfb_vbl_phase_late_h\(h)"],
                      retries: tracing ? nil : changes["nvaccel_iop_copy_tail_h\(h)"])
    }

    public struct Output: Sendable {
        public let copies, flips, late, retries: UInt64?
    }
}

public struct FlowTimings: Sendable {
    /// All offsets for a matched first submission are relative to commit entry.
    public struct Command: Sendable {
        public let cpuReturn, accepted, observed: Double
    }
    public internal(set) var lastCommand: Command?
    public struct Measurement: Sendable {
        public private(set) var count = 0
        private var sum = 0.0
        public private(set) var peak = 0.0
        public var mean: Double? { count == 0 ? nil : sum / Double(count) }
        mutating func add(_ ms: Double) {
            count += 1
            sum += ms
            peak = max(peak, ms)
        }
    }

    public internal(set) var commit = Measurement()
    public internal(set) var binding = Measurement()
    public internal(set) var acceptance = Measurement()
    public internal(set) var completion = Measurement()
    public internal(set) var fence = Measurement()
    public init() {}
}

/// WindowServer's timestamps are Mach absolute ticks. CPU return and GPU
/// acceptance overlap; the UI must never add these observations into a frame time.
struct FlowTimingReader {
    private struct Event: Decodable {
        let eventMessage: String
        let processID: Int32
        let senderImageUUID: UUID
        let bootUUID: String?
    }
    private struct Part {
        var bound, entry, returned, accepted, completed: UInt64?
        var matched = false
        var countedBind = false
        var pairedSubmit: UInt64?
    }

    let pid: Int32
    let image: UUID
    let boot: UUID?
    let msPerTick: Double
    let notBefore: UInt64
    private var pending: [UInt64: Part] = [:]
    private var totals = FlowTimings()
    private var lastObserved: UInt64 = 0
    private var decoder = JSONDecoder()

    init(pid: Int32, image: UUID, boot: UUID?, msPerTick: Double, notBefore: UInt64 = 0) {
        self.pid = pid
        self.image = image
        self.boot = boot
        self.msPerTick = msPerTick
        self.notBefore = notBefore
    }

    mutating func read(_ line: Data, now: UInt64) {
        guard let event = try? decoder.decode(Event.self, from: line), event.processID == pid,
              event.senderImageUUID == image else { return }
        // Live log stream often emits an empty bootUUID. In that case only
        // accept events inside the current locally opened Mach time window.
        if let value = event.bootUUID, !value.isEmpty {
            guard let recorded = UUID(uuidString: value), recorded == boot else { return }
        }
        var fields: [Substring: Substring] = [:]
        for item in event.eventMessage.split(separator: " ") {
            guard let equals = item.firstIndex(of: "=") else { continue }
            let name = item[..<equals]
            guard fields[name] == nil else { return }
            fields[name] = item[item.index(after: equals)...]
        }
        func number(_ name: Substring) -> UInt64? { fields[name].flatMap { UInt64($0) } }
        func valid(_ tick: UInt64) -> Bool { tick > notBefore && tick <= now && Double(now - tick) * msPerTick < 2500 }
        guard number("pid") == UInt64(pid), let raw = fields["cb"], let cb = UInt64(raw, radix: 16), cb > 0 else { return }
        var part = pending[cb] ?? Part()
        switch fields["event"] {
        case "p010_submit":
            guard !part.countedBind, fields["bind"] == "handled",
                  let bound = number("bound_mach"), let entry = number("entry_mach"),
                  bound <= entry, valid(bound), valid(entry) else { return }
            totals.binding.add(Double(entry - bound) * msPerTick)
            part.countedBind = true
            part.pairedSubmit = entry
        case "p010_bind":
            guard fields["pair"] == nil, fields["bind"] == "handled", let time = number("t"), valid(time) else { return }
            // Two planes can share a command. Count one interval per command.
            part.bound = min(time, part.bound ?? time)
        case "cpu_wait":
            guard let begin = number("entry_mach"), let ret = number("commit_return_mach"),
                  let end = number("wait_end_mach"), begin > 0, begin <= ret, ret <= end, valid(end),
                  part.entry == nil else { return }
            totals.commit.add(Double(ret - begin) * msPerTick)
            part.entry = begin
            part.returned = ret
        case "gpu_wait":
            guard number("vk_result") == 0, let index = number("part"),
                  let accept = number("submit_accepted_mach"), let start = number("wait_begin_mach"),
                  let end = number("wait_end_mach"), let api = number("wait_api_ticks"),
                  accept > 0, accept <= start, start <= end, valid(end), api <= end - start,
                  index != 0 || part.accepted == nil else { return }
            totals.completion.add(Double(end - accept) * msPerTick)
            if let calls = number("calls"), calls > 0 { totals.fence.add(Double(api) * msPerTick) }
            guard index == 0 else { return }
            part.accepted = accept
            part.completed = end
        default: return
        }
        if !part.countedBind, let bound = part.bound, let entry = part.entry, entry >= bound, valid(bound) {
            totals.binding.add(Double(entry - bound) * msPerTick)
            part.countedBind = true
        }
        if !part.matched, let entry = part.entry, let ret = part.returned, let accept = part.accepted,
           let observed = part.completed, accept >= entry, valid(observed) {
            totals.acceptance.add(Double(accept - entry) * msPerTick)
            if observed > lastObserved {
                lastObserved = observed
                totals.lastCommand = .init(cpuReturn: Double(ret - entry) * msPerTick,
                                           accepted: Double(accept - entry) * msPerTick,
                                           observed: Double(observed - entry) * msPerTick)
            }
            part.matched = true
        }
        if pending.count >= 4096 { pending.removeAll(keepingCapacity: true) }
        pending[cb] = part
    }

    mutating func drain(now: UInt64) -> FlowTimings {
        pending = pending.filter { _, p in
            guard let t = p.pairedSubmit ?? p.accepted ?? p.entry ?? p.bound, t <= now else { return false }
            return Double(now - t) * msPerTick < 2500
        }
        defer { totals = FlowTimings() }
        return totals
    }
}

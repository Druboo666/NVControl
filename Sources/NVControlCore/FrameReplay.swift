import Foundation

/// Bounded, already-linked NMFRAME witness records. No joining of captures, no
/// correlation by proximity, no fallback from pipe number to physical head.
public struct FrameReplay: Sendable, Identifiable {
    public let id: String
    public let frame: UInt64
    public let pts: Double
    public let outputs: [Path]
    public let unavailable: Int
    public struct Path: Identifiable, Sendable {
        public var id: String { "\(head)-\(flip)" }
        public let head: Int
        public let flip: UInt64
        public let copy: String
        public let times: [Double]
        public let gpuDone: Double
        public let priorBindings: [Double]
    }

    public struct Stop: Equatable, Sendable {
        public let time: Double
        public let labels: [String]
    }

    public static func stops(for paths: [Path]) -> [Stop] {
        var byTime: [Double: [String]] = [:]
        for p in paths {
            for (i,t) in p.times.enumerated() where i > 0 {
                byTime[t, default: []].append("H\(p.head) · \(i)")
            }
            byTime[p.gpuDone, default: []].append("H\(p.head) · GPU")
            for t in p.priorBindings { byTime[t, default: []].append("H\(p.head) · ↳") }
        }
        return byTime.keys.sorted().map { Stop(time: $0, labels: byTime[$0] ?? []) }
    }

    public enum Invalid: Error { case invalidCapture }
    private struct Source: Decodable {
        let frame, session, pid, sid, seed, t: UInt64
        let pts: Int64
        let scale: Int
    }
    private struct Hop: Decodable {
        let pid, session, sid, seed, src, srcseed, bound, t, gpu_done, writer, submit_seq, pub: UInt64
    }
    private struct End: Decodable {
        let head: Int
        let t, flip, sid, writer, pipe: UInt64
        let head_space: String
        let route, op: String?
        let valid, copy_begin, copy_end: UInt64?
    }
    private struct Endpoint: Decodable {
        let status: String
        let head: Int
        let flip: UInt64
        let example_path: [Hop]
        let copy_begin, buffered_copy, copy_check, swap, latch: [End]

        func validated(source: Source, factor: Double) -> Path? {
            guard status == "linked" || status == "partial", head >= 0, head < 256, flip > 0,
                  example_path.count >= 2, example_path.count <= 64,
                  let app = example_path.first, let final = example_path.last,
                  app.src == source.sid, app.srcseed == source.seed, app.pid == source.pid,
                  app.bound >= source.t, app.session != 0, final.pid != app.pid,
                  example_path.allSatisfy({ $0.pub == 1 && $0.submit_seq > 0 && $0.bound <= $0.gpu_done && $0.gpu_done <= $0.t }),
                  example_path.dropFirst().allSatisfy({ $0.pid == final.pid && $0.session == final.session }),
                  final.session != 0 else { return nil }
            let ws = example_path[1]
            guard app.sid == ws.src, app.seed == ws.srcseed, app.t <= ws.bound else { return nil }
            for (a,b) in zip(example_path.dropFirst(),example_path.dropFirst(2)) {
                guard a.sid == b.src, a.submit_seq < b.submit_seq, a.gpu_done <= b.gpu_done else { return nil }
            }
            let evidence = [copy_begin,buffered_copy,copy_check,swap,latch]
            guard evidence.allSatisfy({ $0.count == 1 }), final.writer != 0,
                  evidence.joined().allSatisfy({ $0.head_space == "kms" && $0.head == head && $0.flip == flip &&
                      $0.sid == final.sid && $0.writer == final.writer && $0.pipe == swap[0].pipe }) else { return nil }
            let begin = copy_begin[0], end = buffered_copy[0], check = copy_check[0]
            guard [begin,end,check].allSatisfy({ $0.route == "buffered" && $0.op == end.op }),
                  let op = end.op, ["private_cpu_mapped_copy","private_gpu_vram_copy","private_vram_copy"].contains(op),
                  check.valid == 1, end.copy_begin == begin.t, end.copy_end == end.t,
                  check.copy_begin == begin.t, check.copy_end == end.t, check.t >= end.t, check.t <= latch[0].t else { return nil }
            let ticks = [source.t,app.t,ws.bound,final.t,begin.t,end.t,swap[0].t,latch[0].t]
            guard zip(ticks,ticks.dropFirst()).allSatisfy({ $0 <= $1 }),
                  ticks.last! > source.t else { return nil }
            let times = ticks.map { Double($0 - source.t) * factor }
            return Path(head: head, flip: flip, copy: op.contains("cpu") ? "CPU" : "GPU",
                        times: times, gpuDone: Double(final.gpu_done - source.t) * factor, priorBindings: [])
        }
    }
    private struct Witness: Decodable {
        let source: Source
        let heads: [Endpoint]
    }

    /// The legacy Intel witness format uses 1 ns Mach ticks. Other captures must
    /// explicitly supply their own timebase and be split by boot, GPU and topology.
    public static func decode(_ data: Data, numerator: UInt32 = 1, denominator: UInt32 = 1) throws -> [Self] {
        guard data.count <= 8_388_608, numerator > 0, denominator > 0 else { throw Invalid.invalidCapture }
        let witnesses = try JSONDecoder().decode([String: Witness].self, from: data)
        let factor = Double(numerator) / Double(denominator) / 1_000_000
        guard !witnesses.isEmpty, witnesses.count <= 4096 else { throw Invalid.invalidCapture }
        return try witnesses.map { key, entry in
            let source = entry.source
            guard source.scale > 0, source.t > 0, source.session > 0, entry.heads.count <= 128 else { throw Invalid.invalidCapture }
            let valid = entry.heads.compactMap { $0.validated(source: source, factor: factor) }
            guard Set(valid.map(\.id)).count == valid.count else { throw Invalid.invalidCapture }
            return Self(id: key, frame: source.frame, pts: Double(source.pts) / Double(source.scale),
                        outputs: valid.sorted { ($0.head,$0.flip) < ($1.head,$1.flip) },
                        unavailable: entry.heads.count - valid.count)
        }.sorted { ($0.frame,$0.id) < ($1.frame,$1.id) }
    }

    // Relative observations from the Dec 1 controlled dual-window capture.
    // Only the selected output paths were linked. Other desktop inputs are partial.
    public static let examples: [Self] = [
        Self(id: "15", frame: 15, pts: 1, outputs: [
            Path(head: 0, flip: 120, copy: "CPU", times: [0,6.256923,19.771241,25.733944,40.973107,46.18568,46.32694,50.648574], gpuDone: 25.688699, priorBindings: []),
            Path(head: 1, flip: 126, copy: "GPU", times: [0,6.346812,73.3215,78.276024,78.304115,78.600582,78.712779,145.452835], gpuDone: 78.228951, priorBindings: [25.005426,56.330178])
        ], unavailable: 0),
        Self(id: "7", frame: 7, pts: 112.0/240, outputs: [
            Path(head: 0, flip: 58, copy: "GPU", times: [0,8.360094,11.601395,17.553157,17.576466,18.656673,26.534148,43.315702], gpuDone: 17.505647, priorBindings: []),
            Path(head: 1, flip: 65, copy: "GPU", times: [0,8.653731,82.514311,88.498765,88.538573,88.818226,90.025562,138.290977], gpuDone: 88.450907, priorBindings: [16.873991,48.904467])
        ], unavailable: 0),
        Self(id: "14", frame: 14, pts: 224.0/240, outputs: [
            Path(head: 0, flip: 113, copy: "GPU", times: [0,12.951416,30.052892,35.978724,36.003809,37.058796,44.8973,61.494368], gpuDone: 35.917449, priorBindings: []),
            Path(head: 1, flip: 119, copy: "GPU", times: [0,13.244569,84.738779,91.33597,91.349899,91.629337,91.753037,137.497907], gpuDone: 91.260965, priorBindings: [34.999764,68.280586])
        ], unavailable: 0)
    ]
}

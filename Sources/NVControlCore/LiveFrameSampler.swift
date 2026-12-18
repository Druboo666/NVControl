import CoreGraphics
import Darwin
import Foundation
import IOKit
import IOKit.graphics

extension FlowDisplay {
    static func online() -> [Self] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        let screens = ids.prefix(Int(count)).map { id in
            let mode = CGDisplayCopyDisplayMode(id)
            let hz = mode?.refreshRate ?? 0
            let rate = hz > 0 ? String(format: " · %.2f Hz", hz) : ""
            let pixels = mode.map { "\($0.pixelWidth) × \($0.pixelHeight)" } ?? "—"
            let mirror = CGDisplayMirrorsDisplay(id)
            return Self(id: id, identity: Identity(vendor: CGDisplayVendorNumber(id), product: CGDisplayModelNumber(id),
                                                  serial: CGDisplaySerialNumber(id)),
                        name: "", mode: pixels + rate, mirror: mirror == kCGNullDirectDisplay ? nil : mirror)
        }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("NVRMNVDAFramebuffer"), &iterator) == 0
        else { return screens }
        defer { IOObjectRelease(iterator) }
        var outputs: [Output] = []
        while true {
            let fb = IOIteratorNext(iterator)
            guard fb != 0 else { break }
            defer { IOObjectRelease(fb) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(fb, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            var registry: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(fb, &registry) == KERN_SUCCESS,
                  let head = property("NVRMKMSHead") as? NSNumber,
                  let info = IODisplayCreateInfoDictionary(fb, IOOptionBits(kIODisplayOnlyPreferredName))?.takeRetainedValue() as? [String: Any],
                  let vendor = info["DisplayVendorID"] as? NSNumber, let product = info["DisplayProductID"] as? NSNumber else { continue }
            let identity = Identity(vendor: vendor.uint32Value, product: product.uint32Value,
                                    serial: (info["DisplaySerialNumber"] as? NSNumber)?.uint32Value ?? 0)
            let gpu = IORegistryEntrySearchCFProperty(fb, kIOServicePlane, "gpu-id" as CFString, kCFAllocatorDefault,
                                                     IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
            outputs.append(Output(identity: identity, name: property("NVRMDisplayProductName") as? String ?? "",
                                  head: head.intValue, registry: registry, gpu: (gpu as? NSNumber)?.uint64Value,
                                  privateCopyProvider: (property("NVRMBufferedCopyPresentVRAM") as? NSNumber)?.boolValue))
        }
        return resolve(screens, outputs: outputs)
    }
}

extension FlowSnapshot {
    static func read(displays: [FlowDisplay]) -> Self {
        var keys = ["nvaccel_surface_gpu_marks", "nvrmfb_copy_present_gpu_completed",
                    "nvrmfb_copy_present_gpu_us", "nvrmfb_copy_present_latched",
                    DisplayCounter.waitFrame.rawValue, DisplayCounter.waits.rawValue,
                    DisplayCounter.timeouts.rawValue, DisplayCounter.expired.rawValue]
        for h in Set(displays.compactMap(\.head)) {
            keys += ["nvrmfb_copy_present_gpu_h\(h)", "nvrmfb_copy_present_latched_h\(h)",
                     "nvrmfb_vbl_phase_late_h\(h)", "nvaccel_iop_copy_tail_h\(h)"]
        }
        var metrics: [String: UInt64] = [:]
        for key in keys { metrics[key] = SystemAccess.readSysctlUInt64("debug." + key) }
        let enabled = SystemAccess.readSysctlInt32("debug.nvrmfb_copy_present_gpu")
        let quarantined = SystemAccess.readSysctlUInt64("debug.nvrmfb_copy_present_gpu_quarantined")
        return Self(time: ProcessInfo.processInfo.systemUptime,
                    trace: SystemAccess.readSysctlInt32("debug.nvaccel_nmframe_trace"),
                    metrics: metrics, displays: displays,
                    copyDisabled: enabled == 0 || (quarantined ?? 0) > 0)
    }
}

/// Scoped to the foreground panel. Never changes a sysctl or a logging preference.
/// Decode only CPU/GPU timing records, retain bounded aggregates, discard raw messages.
private final class FlowLogStream: @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var reader: FlowTimingReader
    let pid: Int32
    let started: Date

    init?(server: WindowServerSession) {
        guard let uuid = try? S3KextInstaller.readMachOUUID(at: URL(fileURLWithPath: DriverSettings.metal)),
              let image = UUID(uuidString: uuid) else { return nil }
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom != 0 else { return nil }
        pid = server.pid
        started = server.started
        reader = FlowTimingReader(pid: pid, image: image, boot: VTDEvidenceReader.bootSession(),
                                  msPerTick: Double(timebase.numer) / Double(timebase.denom) / 1e6,
                                  notBefore: mach_absolute_time())
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = ["stream", "--level", "debug", "--style", "ndjson", "--predicate",
                             """
                             processID == \(pid) AND subsystem == "org.nullmoth.nvmtl" AND category == "compositor-wait" AND \
                             (eventMessage BEGINSWITH "event=cpu_wait " OR eventMessage BEGINSWITH "event=gpu_wait " OR \
                             eventMessage BEGINSWITH "event=p010_bind " OR eventMessage BEGINSWITH "event=p010_submit ")
                             """]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.qualityOfService = .utility
        do { try process.run() } catch { return nil }
        let input = pipe.fileHandleForReading
        DispatchQueue.global(qos: .utility).async { [weak self] in
            defer { try? input.close() }
            var buffer = Data()
            while true {
                let chunk = input.availableData
                guard !chunk.isEmpty, let self else { return }
                buffer.append(chunk)
                let now = mach_absolute_time()
                while let sep = buffer.firstIndex(of: 10) {
                    if buffer.distance(from: buffer.startIndex, to: sep) < 16384 {
                        self.lock.withLock { self.reader.read(buffer[..<sep], now: now) }
                    }
                    buffer.removeSubrange(...sep)
                }
                if buffer.count > 16384 { buffer.removeAll(keepingCapacity: false) }
            }
        }
    }
    var running: Bool { process.isRunning }
    func drain() -> FlowTimings { lock.withLock { reader.drain(now: mach_absolute_time()) } }
    func stop() { if process.isRunning { process.interrupt() } }
    deinit { stop() }
}

public struct FlowUpdate: Sendable {
    public let displays: [FlowDisplay]
    public let interval: FlowInterval?
    public let timings: FlowTimings
    public let time: Date
}

public actor LiveFrameSampler {
    private var log: FlowLogStream?
    private var previous: FlowSnapshot?
    private var tick = 0
    private var displays: [FlowDisplay] = []

    public init() {}

    public func sample(timings: Bool) -> FlowUpdate {
        if tick % 5 == 0 {
            displays = FlowDisplay.online()
            if let log, WindowServerSession.current(pid: log.pid)?.started != log.started {
                log.stop()
                self.log = nil
                previous = nil
            }
        }
        if !timings { stopLog() }
        if timings && tick % 15 == 0 && log?.running != true, let server = WindowServerSession.current() {
            log = FlowLogStream(server: server)
        }
        tick &+= 1
        let current = FlowSnapshot.read(displays: displays)
        let interval = previous.flatMap { current.difference(from: $0) }
        previous = current
        let measured = log?.drain() ?? FlowTimings()
        return FlowUpdate(displays: displays, interval: interval,
                          timings: interval == nil ? FlowTimings() : measured, time: .now)
    }

    private func stopLog() { log?.stop(); log = nil }
    public func stop() {
        stopLog()
        tick = 0
        previous = nil
    }
}

import AppKit
import NVControlCore
import SwiftUI
import UniformTypeIdentifiers

/// Only this small view ticks at animation cadence. Events, labels and diagnostics
/// refresh at the sampling rate. A moving stream means activity, not one frame.
struct FlowRibbon: View {
    let rate: Double?
    let running: Bool
    var tint = NVTheme.accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var origin = Date.now
    @State private var position: Double = 0

    var body: some View {
        let animate = running && !reduceMotion && (rate ?? 0) > 0
        TimelineView(.animation(minimumInterval: 1 / 24, paused: !animate)) { tick in
            let elapsed = position + (animate ? tick.date.timeIntervalSince(origin) : 0)
            Canvas { context, size in
                let w = size.width, mid = size.height / 2
                guard w > 0 else { return }
                let amount = min(1, max(0, rate ?? 0) / 90)
                let color = amount > 0 ? tint : NVTheme.textTertiary
                let count = amount > 0 ? 3 : 1
                let phase = elapsed * 3.4
                for layer in 0..<count {
                    let offset = Double(layer) * 2.1
                    func point(_ x: Double) -> CGPoint {
                        let wave = sin(x * 9 - phase + offset) * sin(x * .pi)
                        return CGPoint(x: x * w, y: mid + wave * (3 + amount * 3))
                    }
                    var path = Path()
                    path.move(to: point(0))
                    for i in 1...32 { path.addLine(to: point(Double(i) / 32)) }
                    context.stroke(path, with: .color(color.opacity(0.26 + amount * 0.19)),
                                   style: StrokeStyle(lineWidth: 1.4, dash: rate == nil ? [3, 5] : []))
                    if amount > 0 {
                        for i in 0..<2 {
                            let x = (elapsed * 0.53 + Double(layer) / 3 + Double(i) / 2).truncatingRemainder(dividingBy: 1)
                            let center = point(x)
                            let alpha = max(0, sin(.pi * x)) * (layer == 0 ? 1 : 0.62)
                            for radius: Double in [4.6, 1.7] {
                                let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                                context.fill(Path(ellipseIn: rect), with: .color(color.opacity(alpha * (radius > 2 ? 0.17 : 1))))
                            }
                        }
                    }
                }
            }
        }
        .onChange(of: animate) { old, new in
            let now = Date.now
            if old { position += now.timeIntervalSince(origin) }
            if new { origin = now }
        }
        .frame(height: 22)
        .accessibilityHidden(true)
    }
}

@MainActor @Observable
final class FrameFlowModel {
    // A diagnostic subscription enables additional work inside WindowServer.
    // Keep normal monitoring passive unless the user explicitly opts in.
    var timings = false
    var paused = false
    var archive = false
    var samples: [FlowUpdate] = []
    var selectedIndex: Int?
    var selected: UInt32?
    var comparison: UInt32?
    var generation = 0
    var update: FlowUpdate? {
        if let selectedIndex, samples.indices.contains(selectedIndex) { return samples[selectedIndex] }
        return samples.last
    }

    func reset() {
        samples.removeAll()
        selectedIndex = nil
        selected = nil
        comparison = nil
        generation += 1
    }

    func run() async {
        let sampler = LiveFrameSampler()
        while !Task.isCancelled {
            let result = await sampler.sample(timings: timings)
            guard !Task.isCancelled else { break }
            if let old = samples.last, old.displays != result.displays || result.interval == nil {
                samples.removeAll()
                selected = nil
                comparison = nil
            }
            samples.append(result)
            if samples.count > 60 { samples.removeFirst() }
            do { try await Task.sleep(for: .seconds(1)) } catch { break }
        }
        await sampler.stop()
    }
}

struct FrameFlowPanel: View {
    let model: FrameFlowModel
    let l: L10n
    let visible: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var stage: FlowStage = .copy

    private var enabled: Bool { visible && !model.archive && !model.paused }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(NVTheme.accent)
                Text(l.flowTitle)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                ProPillSelector(options: [("live", l.t("Trực tiếp", "Live flow")),
                                          ("archive", l.t("Phát lại", "Frame replay"))],
                                selection: Binding(get: { model.archive ? "archive" : "live" },
                                                   set: { model.archive = $0 == "archive" }))
                Spacer(minLength: 6)
                Button(l.t("Đóng", "Close")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            if model.archive {
                FrameReplayView(l: l, visible: visible)
            } else {
                liveControls
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        StageBoard(l: l, sample: model.update, active: enabled, detailed: model.timings, selection: $stage)
                        FlowDisplayList(l: l, model: model, active: enabled)
                        FlowAdvice(l: l, interval: model.update?.interval)
                    }
                    .padding(.bottom, 3)
                }
                .scrollBounceBehavior(.basedOnSize)
                timeBar
            }
        }
        .padding(18)
        .frame(width: 840, height: 562)
        .foregroundStyle(NVTheme.textPrimary)
        .background(NVTheme.canvasBg)
        .preferredColorScheme(.dark)
        .task(id: enabled ? model.generation : -1) {
            guard enabled else { return }
            model.samples.removeAll()
            model.selectedIndex = nil
            await model.run()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            model.reset()
        }
    }

    private var liveControls: some View {
        HStack(spacing: 10) {
            StatusPill(text: model.paused ? l.t("Đã dừng", "Paused") :
                        (model.update?.interval == nil ? l.flowPending : l.t("Đang lấy mẫu", "Sampling")),
                       tone: enabled && model.update?.interval != nil ? .positive : .neutral, icon: "circle.fill")
            Text(model.timings
                 ? l.t("Nhật ký tần suất cao có thể ảnh hưởng đến phát video. Không cộng các khoảng thời gian.",
                       "High-frequency logging may affect playback. Timings overlap.")
                 : l.t("Chỉ đọc bộ đếm. Bật đo chi tiết sẽ tăng tải ghi nhật ký.",
                       "Counters only. Detailed timing adds logging overhead."))
                .font(.system(size: 11.5))
                .foregroundStyle(model.timings ? NVTheme.warning : NVTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Toggle(l.t("Đo chi tiết", "Detailed timing"), isOn: Binding(
                get: { model.timings }, set: { model.timings = $0; stage = $0 ? .commit : .copy; model.reset() }
            ))
            .toggleStyle(.switch).controlSize(.mini).tint(NVTheme.accent)
            .disabled(model.paused)
            .help(l.t("Đọc nhật ký WindowServer khi mở cửa sổ này, có thể tăng tải CPU.",
                      "Reads WindowServer timing logs while open. May increase CPU use."))
            Button {
                model.paused.toggle()
                model.selectedIndex = model.paused ? model.samples.indices.last : nil
            } label: {
                Label(model.paused ? l.flowResume : l.flowPause, systemImage: model.paused ? "play.fill" : "pause.fill")
            }
            .disabled(model.samples.isEmpty && !model.paused)
        }
        .font(.system(size: 12))
    }

    private var timeBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock")
            if let current = model.update {
                Text(current.time.formatted(date: .omitted, time: .standard))
                Text(current.interval.map { String(format: "%.2f s", $0.seconds) } ?? "—")
            }
            let end = max(1, model.samples.count - 1)
            Slider(value: Binding(get: { Double(model.selectedIndex ?? end) }, set: {
                model.paused = true
                model.selectedIndex = min(end, max(0, Int($0.rounded())))
            }), in: 0...Double(end), step: 1)
            .disabled(model.samples.count < 2)
            .accessibilityLabel(l.t("Lịch sử mẫu", "Sample history"))
            .tint(NVTheme.accent)
            Text(l.t("\(model.samples.count) mẫu gần nhất", "\(model.samples.count) recent samples"))
        }
        .font(.system(size: 11.5).monospacedDigit())
        .foregroundStyle(NVTheme.textSecondary)
    }
}

private enum FlowStage: Int {
    case binding, commit, acceptance, completion, marks, waits, copy, flips

    var icon: String {
        switch self {
        case .marks: "square.stack.3d.up"
        case .waits: "timer"
        case .flips: "display"
        case .binding: "film"
        case .commit: "cpu"
        case .acceptance: "arrow.triangle.swap"
        case .completion: "memorychip"
        case .copy: "rectangle.on.rectangle"
        }
    }

    func name(_ l: L10n) -> String {
        switch self {
        case .marks: l.t("Đánh dấu đồng bộ", "Surface sync marks")
        case .waits: l.t("Chờ GPU", "GPU waits")
        case .flips: l.t("Đã xác nhận lật", "Confirmed flips")
        case .binding: l.t("Gắn P010 → gửi", "P010 bind → commit")
        case .commit: l.t("Gửi lệnh CPU", "CPU submission")
        case .acceptance: l.t("Hàng đợi nhận", "Queue acceptance")
        case .completion: l.t("Xác nhận GPU", "GPU completion")
        case .copy: l.t("Sao chép đệm GPU", "GPU buffer copy")
        }
    }

    func reading(_ sample: FlowUpdate?) -> (ms: Double?, count: Int?) {
        guard let sample, let interval = sample.interval else { return (nil, nil) }
        let t = sample.timings
        let metric: FlowTimings.Measurement
        switch self {
        case .marks: return (nil, interval.marks.map { Int(clamping: $0) })
        case .waits: return (nil, interval.waits.map { Int(clamping: $0) })
        case .flips: return (nil, interval.latched.map { Int(clamping: $0) })
        case .binding: metric = t.binding
        case .commit: metric = t.commit
        case .acceptance: metric = t.acceptance
        case .completion: metric = t.completion
        case .copy: return (interval.copyMS, interval.copyCount.map { Int(clamping: $0) })
        }
        return (metric.mean, metric.count > 0 ? metric.count : nil)
    }

    func detail(_ l: L10n, sample: FlowUpdate?) -> String {
        switch self {
        case .marks:
            return l.t("Dấu chờ và sẵn sàng của WindowServer. Một khung có thể có nhiều dấu.",
                       "WindowServer marks pending and ready surfaces. One frame can have multiple marks.")
        case .waits:
            return l.t("Số lần trình điều khiển chờ GPU hoàn thành ghép hình rồi mới tiếp tục.",
                       "Successful waits for the GPU to finish compositing before presentation.")
        case .flips:
            return l.t("Các lần lật bộ đệm được xác nhận trên mọi đầu ra. Không đo ánh sáng màn hình.",
                       "Buffered flips confirmed across outputs. Panel scanout is unmeasured.")
        case .binding:
            return l.t("Chỉ tính sự kiện kết cấu 10 bit được ghép: từ khi quan sát gắn P010 đến khi gửi cùng lệnh. Không đo thời gian gắn, giải mã, trạng thái giải mã phần cứng hay tốc độ khung hình.",
                       "Only matched 10-bit texture events: time from observed P010 binding to commit of the same command. Not binding or decode time, hardware decoding status, or video frame rate.")
        case .commit:
            return l.t("WindowServer gọi commit cho đến khi trả về. Bao gồm cả thời gian chờ trên luồng gọi.",
                       "WindowServer commit entry to return, including waits on the calling thread.")
        case .acceptance:
            return l.t("Từ lúc vào commit đến khi hàng đợi nhận phần đầu của cùng lệnh. Có thể trùng thời gian CPU.",
                       "Commit entry to acceptance of the first part of the same command. This overlaps CPU submission.")
        case .completion:
            let wait = l.ms(sample?.timings.fence.mean)
            return l.t("Từ lúc nhận đến khi quan sát hoàn thành. Chờ hàng rào trung bình \(wait).",
                       "Acceptance to observed completion. Mean fence wait \(wait).")
        case .copy:
            return l.t("Thời gian trung bình của các lần sao chép thành công trên đường bộ đệm GPU riêng. Số 0 không có nghĩa màn hình ngừng làm mới.",
                       "Mean time for successful copies on the dedicated GPU buffer path across all outputs. Zero does not mean the display stopped refreshing.")
        }
    }
}

private struct StageBoard: View {
    let l: L10n
    let sample: FlowUpdate?
    let active: Bool
    let detailed: Bool
    @Binding var selection: FlowStage
    private var stages: [FlowStage] {
        detailed ? [.binding,.commit,.acceptance,.completion,.copy] : [.marks,.waits,.copy,.flips]
    }

    var body: some View {
        ProCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(detailed ? l.t("Thời gian trung bình", "Mean interval timings")
                                  : l.t("Hoạt động theo giây · Thời gian sao chép trung bình", "Activity per second · Mean copy time"))
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text("WindowServer  ·  NVMTL  →  NVAccel  →  NVRMFB")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(NVTheme.textSecondary)
                }
                HStack(spacing: 8) {
                    ForEach(stages, id: \.rawValue) { stage in
                        stageButton(stage)
                    }
                }
                HStack(spacing: 0) {
                    ForEach(stages, id: \.rawValue) { stage in
                        let reading = stage.reading(sample)
                        let rate = reading.count.map { Double($0) / (sample?.interval?.seconds ?? 1) }
                        ZStack {
                            FlowRibbon(rate: rate, running: active)
                            Circle()
                                .fill(NVTheme.canvasBg)
                                .overlay(Circle().strokeBorder((rate ?? 0) > 0 ? NVTheme.accent : NVTheme.controlActive, lineWidth: 1.5))
                                .frame(width: 21, height: 21)
                            Image(systemName: stage.icon)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle((rate ?? 0) > 0 ? NVTheme.accent : NVTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .accessibilityHidden(true)
                Text(selection.detail(l, sample: sample))
                    .font(.system(size: 11.5))
                    .foregroundStyle(NVTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let command = sample?.timings.lastCommand {
                    HStack(spacing: 10) {
                        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                        Text(l.t("Phần đầu gần nhất · Từ lúc gọi commit", "Latest matched first part · From commit entry"))
                            .foregroundStyle(NVTheme.textSecondary)
                        Spacer(minLength: 2)
                        Text(l.t("Nhận \(l.ms(command.accepted))", "Accepted \(l.ms(command.accepted))"))
                        Text(l.t("CPU trả về \(l.ms(command.cpuReturn))", "CPU returned \(l.ms(command.cpuReturn))"))
                        Text(l.t("Xác nhận \(l.ms(command.observed))", "Confirmed \(l.ms(command.observed))"))
                    }
                    .monospacedDigit()
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(NVTheme.textPrimary)
                }
            }
        }
    }

    private func stageButton(_ stage: FlowStage) -> some View {
        let reading = stage.reading(sample)
        let rate = reading.count.map { Double($0) / (sample?.interval?.seconds ?? 1) }
        let showsRate = !detailed && stage != .copy
        let notSampled = stage == .binding && reading.ms == nil
        let value = notSampled ? l.t("Chưa lấy được mẫu", "Not sampled")
            : (showsRate ? rate.map { String(format: "%.1f /s", $0) } ?? "—" : l.ms(reading.ms))
        return Button {
            selection = stage
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Text(stage.name(l)).font(.system(size: 12, weight: .medium))
                        .lineLimit(1).minimumScaleFactor(0.75)
                    Spacer()
                    if stage != .binding && stage != stages.last { Image(systemName: "arrow.right").foregroundStyle(NVTheme.textSecondary).accessibilityHidden(true) }
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value)
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 0)
                    if let count = reading.count, !showsRate { Text("×\(count)").font(.caption2).foregroundStyle(NVTheme.textSecondary) }
                }
                .monospacedDigit()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selection == stage ? NVTheme.accentSoft : NVTheme.canvasBg, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selection == stage ? NVTheme.accent.opacity(0.45) : NVTheme.hairline))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(stage.name(l))
        .accessibilityValue(!showsRate && reading.count != nil ? value + " · ×" + String(reading.count ?? 0) : value)
        .accessibilityAddTraits(selection == stage ? .isSelected : [])
    }
}

private struct FlowDisplayList: View {
    let l: L10n
    let model: FrameFlowModel
    let active: Bool

    private var displays: [FlowDisplay] { model.update?.displays ?? [] }
    private var visible: [FlowDisplay] {
        guard let selected = model.selected else { return displays }
        return displays.filter { $0.id == selected || $0.id == model.comparison }
    }
    private func name(_ d: FlowDisplay) -> String {
        let label = d.name.isEmpty ? l.t("Màn hình", "Display") + " " + String(d.id, radix: 16) : d.name
        return label + (d.head.map { " · H\($0)" } ?? "")
    }

    var body: some View {
        VStack(spacing: 7) {
            HStack {
                Label(l.t("Đầu ra màn hình", "Display outputs") + "  ·  \(displays.count)", systemImage: "display.2")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(NVTheme.textSecondary)
                Spacer()
                if displays.count > 1 {
                    Picker(l.t("Màn hình", "Display"), selection: Binding<UInt32?>(
                        get: { model.selected }, set: { model.selected = $0; model.comparison = nil }
                    )) {
                        Text(l.t("Tất cả màn hình", "All displays")).tag(UInt32?.none)
                        ForEach(displays) { Text(name($0)).tag(Optional($0.id)) }
                    }
                    .labelsHidden().controlSize(.small).frame(maxWidth: 175)
                    if let selected = model.selected {
                        Picker(l.t("So sánh", "Compare"), selection: Binding(
                            get: { model.comparison }, set: { model.comparison = $0 }
                        )) {
                            Text(l.t("So sánh", "Compare")).tag(UInt32?.none)
                            ForEach(displays.filter { $0.id != selected }) { Text(name($0)).tag(Optional($0.id)) }
                        }
                        .labelsHidden().controlSize(.small).frame(maxWidth: 175)
                    }
                }
            }
            .padding(.horizontal, 4)
            if displays.isEmpty {
                Text(model.update == nil ? l.flowPending : l.flowMissing).foregroundStyle(NVTheme.textSecondary)
            }
            ForEach(visible) { display in
                outputRow(display)
            }
        }
    }

    private func outputRow(_ d: FlowDisplay) -> some View {
        let interval = model.update?.interval
        let out = interval?.output(d)
        let seconds = interval?.seconds ?? 1
        let frequency = out?.flips.map { Double($0) / seconds }
        return ProCard(padding: 11) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(name(d)).font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(2).help(name(d))
                    Text(d.mode).font(.system(size: 11).monospacedDigit()).foregroundStyle(NVTheme.textSecondary)
                }
                .frame(width: 184, alignment: .leading)
                if d.mirror != nil { Image(systemName: "rectangle.on.rectangle").help(l.t("Phản chiếu", "Mirrored")) }
                if d.head == nil {
                    Spacer()
                    StatusPill(text: l.t("Chưa khớp đầu ra", "Output not mapped"))
                } else {
                    let copyStatus = copyActivityHelp(interval?.copyActivity(d))
                    rate(l.t("Sao chép đệm GPU", "GPU buffer copy"), out?.copies.map { Double($0) / seconds })
                        .help(copyStatus)
                        .accessibilityElement(children: .combine)
                        .accessibilityHint(copyStatus)
                    FlowRibbon(rate: frequency, running: active, tint: .cyan)
                    rate(l.t("Đã xác nhận lật", "Confirmed flips"), frequency)
                    Divider().frame(height: 26)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(l.t("Đến muộn", "Late callbacks") + "  " + (out?.late.map(String.init) ?? "—"))
                        Text(l.t("Thử lại bổ sung", "Extra retries") + "  " + (out?.retries.map(String.init) ?? "—"))
                    }
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(NVTheme.textSecondary)
                    .frame(minWidth: 104, alignment: .leading)
                }
            }
        }
    }

    private func copyActivityHelp(_ activity: FlowInterval.CopyActivity?) -> String {
        switch activity {
        case .active: l.t("Có bản sao GPU trên đầu ra này.", "Private GPU copies observed on this output.")
        case .inactive: l.t("Không có bản sao GPU mới trong mẫu này.", "No private GPU copies during this sample.")
        case .pathDisabled: l.t("Đường sao chép GPU riêng không được bật cho đầu ra này.", "Private GPU copy path not enabled for this output.")
        case .unavailable, nil: l.t("Không có bộ đếm sao chép GPU cho mẫu này.", "GPU copy counter unavailable for this sample.")
        }
    }

    private func rate(_ name: String, _ number: Double?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.system(size: 11)).foregroundStyle(NVTheme.textSecondary)
            Text(number.map { String(format: "%.1f /s", $0) } ?? "—")
                .font(.system(size: 13, weight: .medium, design: .rounded).monospacedDigit())
        }
        .frame(width: 110, alignment: .leading)
    }
}

private struct FlowAdvice: View {
    let l: L10n
    let interval: FlowInterval?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                StatusPill(text: "GPU ≥ 16.67 ms  " + value(interval?.longWaits))
                StatusPill(text: l.t("Hết giờ GPU", "Timeouts") + "  " + value(interval?.timeouts))
                StatusPill(text: l.t("Sao chép hết hạn", "Expired copies") + "  " + value(interval?.expired))
                Spacer()
            }
            Text(advice)
                .font(.system(size: 11.5))
                .foregroundStyle(NVTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }

    private func value(_ n: UInt64?) -> String { n.map { "+\($0)" } ?? "—" }
    private var advice: String {
        guard let interval else { return l.flowPending }
        if interval.tracing { return l.t("Truy vết đang bật. Đường thử lại bị tắt.", "Frame tracing is active. Copy retries are suspended.") }
        if (interval.timeouts ?? 0) > 0 || (interval.longWaits ?? 0) > 0 || (interval.expired ?? 0) > 0 {
            return l.t("So sánh cùng đoạn video và kiểm tra số khung bị mất trong trình phát.",
                       "Replay the same segment and check player drops. These counters can overlap.")
        }
        return l.t("Dòng chảy biểu thị hoạt động. Dấu gạch ngang là thiếu mẫu.",
                   "Flow indicates activity, not individual frames. A dash means no measurement.")
    }
}

extension L10n {
    var flowTitle: String { t("Đường đi của khung hình", "Frame flow") }
    var flowPending: String { t("Chờ lấy mẫu", "Awaiting sample") }
    var flowMissing: String { t("Không khả dụng", "Reading unavailable") }
    var flowPause: String { t("Tạm dừng", "Pause") }
    var flowResume: String { t("Tiếp tục", "Resume") }
    func ms(_ value: Double?) -> String { value.map { String(format: "%.3f ms", $0) } ?? "—" }
}

import NVControlCore
import SwiftUI
import UniformTypeIdentifiers

struct FrameReplayView: View {
    let l: L10n
    let visible: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frames = FrameReplay.examples
    @State private var selectedFrame = "15"
    @State private var first: String?
    @State private var second: String?
    @State private var anchor = Date.now
    @State private var offset = 0.0
    @State private var playing = false
    @State private var detail: String?
    @State private var importing = false
    @State private var imported = false
    @State private var fileError = false

    private var frame: FrameReplay { frames.first { $0.id == selectedFrame } ?? frames[0] }
    private var paths: [FrameReplay.Path] {
        guard let first else { return frame.outputs }
        return frame.outputs.filter { $0.id == first || $0.id == second }
    }
    private var duration: Double { paths.compactMap { $0.times.last }.max() ?? 0 }
    private func cursor(_ date: Date) -> Double {
        guard playing, duration > 0 else { return offset }
        return (offset + max(0, date.timeIntervalSince(anchor)) * 1000 / 80).truncatingRemainder(dividingBy: duration)
    }
    private func seek(_ value: Double, text: String? = nil) {
        playing = false
        offset = min(duration, max(0, value))
        detail = text
    }
    private func toggle() {
        if playing { seek(cursor(.now)) }
        else {
            if offset >= duration { offset = 0 }
            detail = nil
            anchor = .now
            playing = true
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                StatusPill(text: imported ? l.t("Bản ghi đã nhập", "Imported recording") :
                            l.t("Mẫu lịch sử", "Historical example"), tone: .warning, icon: "clock")
                if !imported {
                    Text(l.t("01/12 · Hai cửa sổ · 15 fps · Hai màn hình 60 Hz", "Dec 1 · Dual window · 15 fps · Two 60 Hz displays"))
                }
                Spacer()
                if imported {
                    Button(l.t("Mẫu", "Example")) { replace(FrameReplay.examples, isFile: false) }
                }
                Button(l.t("Nhập JSON…", "Import JSON…")) { seek(cursor(.now)); importing = true }
            }
            HStack {
                Picker("PTS", selection: $selectedFrame) {
                    ForEach(frames) { f in
                        Text("#\(f.frame) · \(String(format: "%.3f", f.pts)) s").tag(f.id)
                    }
                }.frame(width: 195)
                if frame.outputs.count > 1 {
                    Picker(l.t("Màn hình", "Display"), selection: $first) {
                        Text(l.t("Tất cả màn hình", "All displays")).tag(String?.none)
                        ForEach(frame.outputs) { p in Text("H\(p.head) · #\(p.flip)").tag(Optional(p.id)) }
                    }.frame(width: 178)
                    if let first {
                        Picker(l.t("So sánh", "Compare"), selection: $second) {
                            Text("—").tag(String?.none)
                            ForEach(frame.outputs.filter { $0.id != first }) { p in Text("H\(p.head) · #\(p.flip)").tag(Optional(p.id)) }
                        }.frame(width: 165)
                    }
                }
                Spacer()
                if frame.unavailable > 0 {
                    Text("\(l.flowMissing) × \(frame.unavailable)").foregroundStyle(NVTheme.warning)
                }
            }
            .controlSize(.small)
            playback
            Text(detail ?? l.t("Chọn giai đoạn để dừng ở điểm giữa. Khoảng cách giữa các sự kiện không thể hiện thời gian xử lý riêng.",
                               "Select a stage to pause at its midpoint. Intervals include work and waiting."))
                .fixedSize(horizontal: false, vertical: true)
            Text(l.t("Liên kết một phần. PTS định vị nguồn. Mốc cuối là CPU quan sát lật, không đo ánh sáng màn hình.",
                     "Partial correlation · PTS locates the source. The last observation is CPU latch confirmation. Panel scanout is unmeasured."))
                .font(.system(size: 11)).foregroundStyle(NVTheme.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12))
        .onAppear { playing = !reduceMotion && visible && duration > 0; anchor = .now }
        .onChange(of: visible) { _, shown in if !shown { seek(cursor(.now)) } }
        .onChange(of: reduceMotion) { _, reduced in if reduced { seek(cursor(.now)) } }
        .onChange(of: selectedFrame) { _, _ in first = nil; second = nil; seek(0) }
        .onChange(of: first) { _, _ in second = nil; seek(0) }
        .onChange(of: second) { _, _ in seek(0) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            Task {
                do {
                    let loaded = try await Task.detached(priority: .utility) {
                        let acquired = url.startAccessingSecurityScopedResource()
                        defer { if acquired { url.stopAccessingSecurityScopedResource() } }
                        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                              size <= 8_388_608 else { throw FrameReplay.Invalid.invalidCapture }
                        return try FrameReplay.decode(Data(contentsOf: url, options: .mappedIfSafe))
                    }.value
                    replace(loaded, isFile: true)
                } catch { fileError = true }
            }
        }
        .alert(l.t("Không đọc được bản ghi NMFRAME đã ghép.", "Cannot read this linked NMFRAME recording."),
               isPresented: $fileError) { Button("OK") {} }
    }

    private func replace(_ new: [FrameReplay], isFile: Bool) {
        frames = new
        selectedFrame = new[0].id
        first = nil
        second = nil
        imported = isFile
        seek(0)
    }

    private var playback: some View {
        let outputs = paths
        let end = duration
        let stops = FrameReplay.stops(for: outputs)
        return TimelineView(.animation(minimumInterval: 1 / 24, paused: !playing || !visible)) { tick in
            let time = cursor(tick.date)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Button { toggle() } label: {
                        Label(playing ? l.flowPause : l.flowResume, systemImage: playing ? "pause.fill" : "play.fill")
                    }
                    Button(l.t("Điểm tiếp theo", "Next handoff")) {
                        let next = stops.first { $0.time > time }
                        seek(next?.time ?? 0, text: next?.labels.joined(separator: "  /  "))
                    }
                    Slider(value: Binding(get: { time }, set: { seek($0) }), in: 0...max(0.001, end))
                        .tint(NVTheme.accent)
                        .accessibilityLabel(l.t("Thời gian phát lại", "Replay time"))
                    Text(String(format: "%.2f / %.2f ms  ·  1/80×", time, end)).monospacedDigit()
                }
                .disabled(outputs.isEmpty)
                ScrollView {
                    if outputs.isEmpty { Text(l.flowMissing).padding(32) }
                    LazyVStack(spacing: 10) {
                        ForEach(stride(from: 0, to: outputs.count, by: 2).map { Array(outputs[$0..<min($0 + 2, outputs.count)]) },
                                id: \.first?.id) { pair in
                            playbackTable(pair, time: time)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private var stageNames: [String] {
        [l.t("Lớp video", "Video layer"), l.t("Chuyển lớp", "Layer handoff"),
         l.t("Ghép màn hình", "Desktop composition"), l.t("Chuyển đầu ra", "Output handoff"),
         l.t("Sao chép hiển thị", "Display copies"), l.t("Nhận yêu cầu lật", "Flip acceptance"),
         l.t("CPU xác nhận", "CPU latch observation")]
    }

    private func playbackTable(_ pair: [FrameReplay.Path], time: Double) -> some View {
        let names = stageNames
        return ProCard(padding: 11) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                GridRow {
                    Text("ms").foregroundStyle(NVTheme.textSecondary)
                    ForEach(pair) { p in
                        Text("H\(p.head) · #\(p.flip)   \(l.ms(p.times[7]))").fontWeight(.semibold)
                    }
                }
                ForEach(0..<7) { index in
                    GridRow {
                        Text("\(index+1)  \(names[index])").font(.system(size: 11.5, weight: .medium))
                            .frame(width: 158, alignment: .leading)
                        ForEach(pair) { p in playbackCell(p, index, names[index], time) }
                    }
                }
            }
        }
    }

    private func playbackCell(_ path: FrameReplay.Path, _ i: Int, _ name: String, _ now: Double) -> some View {
        let begin = path.times[i], end = path.times[i+1]
        let fraction = min(1, max(0, (now - begin) / max(0.000001, end - begin)))
        let active = now >= begin && now < end
        let color = [1,3,5,6].contains(i) ? NVTheme.warning : NVTheme.accent
        let labels = ["P010 → Metal", "→ WindowServer", "WindowServer + GPU", "→ NVAccel", path.copy, "→ NVKMS", "→ CPU"]
        return Button {
            var note = "H\(path.head) · \(name)    \(l.ms(begin)) → \(l.ms(end))"
            if i == 2 { note += "   ·   GPU ✓ \(l.ms(path.gpuDone))" }
            if i == 1 && !path.priorBindings.isEmpty {
                note += "   ·   " + l.t("Đã liên kết trước", "Earlier bindings") + "  " + path.priorBindings.map { l.ms($0) }.joined(separator: " / ")
            }
            seek((begin+end)/2, text: note)
        } label: {
            HStack {
                Text(labels[i]).foregroundStyle(active ? color : NVTheme.textSecondary)
                Spacer(minLength: 4)
                Text(String(format: "%.3f", end-begin)).fontWeight(.medium).monospacedDigit()
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background {
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 5)
                        .fill(color.opacity(active ? 0.21 : 0.08))
                        .frame(width: geo.size.width * fraction)
                    if active {
                        Capsule().fill(color).frame(width: 9, height: 3)
                            .offset(x: (geo.size.width-9) * fraction, y: geo.size.height-4)
                    }
                }
            }
            .background(NVTheme.canvasBg, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

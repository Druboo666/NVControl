import NVControlCore
import SwiftUI

private typealias CounterGroup = DisplayCounter.Group

struct DisplayDiagnosticsCard: View {
    let viewModel: AppViewModel
    @State private var details: CounterGroup?

    private var l: L10n { viewModel.l10n }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "chart.bar")
                Text(l.counterTitle).font(.system(size: 12.5, weight: .semibold))
                Spacer(minLength: 4)
                Text(l.t("Mức tăng", "Delta") + "  ·  " + l.period(viewModel.counterInterval))
                    .monospacedDigit()
            }
            .font(.system(size: 11.5))
            .foregroundStyle(NVTheme.textSecondary)
            .padding(.horizontal, 4)
            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow { tile(.general); tile(.retries) }
                GridRow { tile(.phase); tile(.prezero) }
            }
        }
        .sheet(item: $details) { group in
            CounterDetailsSheet(viewModel: viewModel, initial: group)
        }
    }

    private func tile(_ group: CounterGroup) -> some View {
        CounterTile(group: group, interval: viewModel.counterInterval, l: l) {
            details = group
        }
    }
}

private struct CounterTile: View {
    let group: CounterGroup
    let interval: CounterInterval
    let l: L10n
    let show: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: show) {
            ProCard(padding: 14, isHighlighted: hovered) {
                VStack(alignment: .leading, spacing: 11) {
                    HStack(spacing: 7) {
                        Image(systemName: group.icon)
                            .foregroundStyle(NVTheme.accent)
                        Text(l.title(group))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(NVTheme.textPrimary)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(hovered ? NVTheme.accent : NVTheme.textSecondary)
                    }
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(group.highlights, id: \.self) { counters in
                            if let first = counters.first {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(l.highlightTitle(first))
                                        .font(.system(size: 11))
                                        .foregroundStyle(NVTheme.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                                        ForEach(counters, id: \.self) { counter in
                                            if counter != first {
                                                Text("/").foregroundStyle(NVTheme.textTertiary)
                                            }
                                            CounterDelta(counter: counter, interval: interval, l: l, prominent: true)
                                        }
                                    }
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                    let totals = counters.map { interval.totals[$0]?.formatted() ?? l.noReading }
                                    Text(l.t("Tổng cộng", "Cumulative") + "  " + totals.joined(separator: " / "))
                                        .foregroundStyle(NVTheme.textSecondary)
                                        .font(.system(size: 11))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .monospacedDigit()
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityHint(l.t("Xem tất cả bộ đếm trong nhóm", "View all counters in this group"))
    }
}

private struct CounterDelta: View {
    let counter: DisplayCounter
    let interval: CounterInterval
    let l: L10n
    var prominent = false

    var body: some View {
        if let delta = interval.changes[counter] {
            Text(delta == 0 && !prominent ? "0" : "+" + delta.formatted())
                .font(.system(size: prominent ? 16 : 11.5, weight: prominent ? .semibold : .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(delta == 0 ? (prominent ? NVTheme.textPrimary : NVTheme.textSecondary) : counter.tint)
        } else {
            Text(interval.totals[counter] == nil ? l.noReading : l.waiting)
                .font(.system(size: 11))
                .foregroundStyle(NVTheme.textSecondary)
        }
    }
}

private struct CounterDetailsSheet: View {
    let viewModel: AppViewModel
    @State private var group: CounterGroup
    @Environment(\.dismiss) private var dismiss
    private var l: L10n { viewModel.l10n }

    init(viewModel: AppViewModel, initial: CounterGroup) {
        self.viewModel = viewModel
        // The tapped tile chooses the initial page. Navigation stays local to this sheet.
        _group = State(initialValue: initial)
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "chart.bar")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(NVTheme.accent)
                    .frame(width: 34, height: 34)
                    .background(NVTheme.accentSoft, in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 3) {
                    Text(l.counterTitle)
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                    if !viewModel.displayModeDescriptions.isEmpty {
                        Text(viewModel.displayModeDescriptions.joined(separator: "   ·   "))
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(NVTheme.textSecondary)
                    }
                }
                Spacer()
                Button(l.t("Đóng", "Close")) { dismiss() }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 8) {
                ProPillSelector(options: CounterGroup.allCases.map { ($0.rawValue, l.shortTitle($0)) },
                                selection: Binding(get: { group.rawValue }, set: { group = CounterGroup(rawValue: $0) ?? group }))
                Spacer(minLength: 4)
                StatusPill(text: l.period(viewModel.counterInterval), icon: "clock")
            }
            ScrollView {
                DisplayCounterTable(interval: viewModel.counterInterval, l: l, group: group)
                    .id(group)
            }
        }
        .padding(20)
        .frame(width: 780, height: 514)
        .background(NVTheme.canvasBg)
        .foregroundStyle(NVTheme.textPrimary)
        .preferredColorScheme(.dark)
    }
}

private struct DisplayCounterTable: View {
    let interval: CounterInterval
    let l: L10n
    let group: CounterGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch group {
            case .general:
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 12) {
                        table(l.t("Chờ GPU", "GPU waits"), [.waits, .wait4, .wait12, .waitFrame, .timeouts])
                        table(l.t("Lật khung hình", "Display flips"), [.latchTimeouts, .head0, .head1])
                    }
                    table(l.t("Sao chép hiển thị", "Display copies"),
                          [.expired, .skipped, .limit, .firstLate, .rearmLate, .deadline, .overlap, .rejected])
                }
                Text(l.t("Bộ đếm hết hạn và bỏ qua có thể trùng nhau. Cả hai đều không đo số khung hình video bị mất.",
                         "Expired and skipped copies can overlap. Neither counts dropped video frames."))
                    .foregroundStyle(NVTheme.textSecondary)
            case .retries:
                LabeledContent(l.t("Chế độ thử lại", "Retry policy"), value: retry)
                    .help("debug.nvaccel_iop_copy_retry")
                pairedTable
            case .phase:
                let mask = interval.policy.phaseMask.map(String.init) ?? l.noReading
                LabeledContent(l.t("Mặt nạ pha VBL · \(mask)", "VBL phase mask · \(mask)"),
                               value: "H0 \(phase(0))  ·  H1 \(phase(1))")
                    .help("debug.nvrmfb_vbl_phase_mask")
                pairedTable
                LabeledContent(l.t("Nguồn tham chiếu H0", "H0 reference source"), value: reference)
                    .help("debug.nvrmfb_vbl_phase_reference_source_h0")
                table(nil, [.referenceReady, .referenceChecks, .referenceExtra])
            case .prezero:
                table(l.title(group), [.primed, .primeHits, .displayHits, .displayMisses])
            }
        }
        .font(.system(size: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .monospacedDigit()
    }

    private var cumulative: String { l.t("Tổng cộng", "Cumulative") }
    private var delta: String { l.t("Mức tăng", "Delta") }

    private func table(_ title: String?, _ rows: [DisplayCounter]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { sectionTitle(title) }
            ProCard(padding: 0) {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text(l.t("Bộ đếm", "Counter")).frame(maxWidth: .infinity, alignment: .leading)
                        Text(cumulative).frame(width: 94, alignment: .trailing)
                        Text(delta).frame(width: 76, alignment: .trailing)
                    }
                    .modifier(CounterHeader())
                    ForEach(rows, id: \.self) { row in
                        HStack(spacing: 8) {
                            Text(l.counterName(row))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                            values(row)
                        }
                        .modifier(CounterRow())
                        .help("debug." + row.rawValue)
                    }
                }
            }
        }
    }

    private var pairedTable: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle(l.title(group))
            ProCard(padding: 0) {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text(l.t("Bộ đếm", "Counter")).frame(maxWidth: .infinity, alignment: .leading)
                        Text("H0 · \(cumulative)").frame(width: 94, alignment: .trailing)
                        Text("H0 · \(delta)").frame(width: 76, alignment: .trailing)
                        Divider()
                        Text("H1 · \(cumulative)").frame(width: 94, alignment: .trailing)
                        Text("H1 · \(delta)").frame(width: 76, alignment: .trailing)
                    }
                    .modifier(CounterHeader())
                    ForEach(group.pairs, id: \.h0) { pair in
                        HStack(spacing: 8) {
                            Text(l.counterName(pair.h0, includeHead: false))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            values(pair.h0)
                            Divider()
                            values(pair.h1)
                        }
                        .modifier(CounterRow())
                        .help("debug.\(pair.h0.rawValue)\ndebug.\(pair.h1.rawValue)")
                    }
                }
            }
        }
    }

    @ViewBuilder private func values(_ counter: DisplayCounter) -> some View {
        Text(interval.totals[counter]?.formatted() ?? l.noReading)
            .foregroundStyle(interval.totals[counter] == nil ? NVTheme.textSecondary : NVTheme.textPrimary)
            .frame(width: 94, alignment: .trailing)
        CounterDelta(counter: counter, interval: interval, l: l)
            .frame(width: 76, alignment: .trailing)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(NVTheme.textSecondary)
            .padding(.leading, 4)
    }

    private var retry: String {
        guard let retry = interval.policy.retry else { return l.noReading }
        switch retry {
        case 3: return l.t("3 · 12 lần trong 4 ms", "3 · 12 attempts within 4 ms")
        case 5: return l.t("5 · Tối đa 2 lần thêm sau 12 lần, tổng 6 ms mỗi đầu ra",
                           "5 · Up to 2 more after 12 misses, 6 ms total per head")
        default: return String(retry)
        }
    }

    private func phase(_ head: Int) -> String {
        switch interval.policy.phase(head: head) {
        case .off: return l.t("Tắt", "Off")
        case .observe: return l.t("Chỉ quan sát", "Observe only")
        case .guardLate: return l.t("Xử lý", "Guard late callbacks")
        case .unavailable: return l.noReading
        }
    }

    private var reference: String {
        guard let source = interval.policy.referenceSource else { return l.noReading }
        let label: String
        switch interval.policy.reference {
        case .inactive: label = l.t("Chưa kích hoạt", "Inactive")
        case .sinkMismatch: label = l.t("Màn hình không khớp", "Display mismatch")
        case .policyMismatch: label = l.t("Chính sách không khớp", "Policy mismatch")
        case .rasterMismatch: label = l.t("Quét không khớp", "Raster mismatch")
        case .timingMismatch: label = l.t("Thời gian không khớp", "Timing mismatch")
        case .bootTiming: label = l.t("Thời gian khởi động", "Boot timing")
        case .requestedClock: label = l.t("Khớp xung yêu cầu", "Requested clock matched")
        case .calibratedClock: label = l.t("Khớp xung đã hiệu chuẩn", "Calibrated clock matched")
        case nil: label = l.noReading
        }
        return "\(source) · \(label)"
    }

}

private struct CounterHeader: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(NVTheme.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(NVTheme.surfaceElevated)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12))
    }
}

private struct CounterRow: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .overlay(alignment: .top) {
                Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.horizontal, 12)
            }
    }
}

private extension CounterGroup {
    var icon: String {
        switch self {
        case .general: "timer"
        case .retries: "arrow.triangle.2.circlepath"
        case .phase: "waveform.path.ecg"
        case .prezero: "memorychip"
        }
    }
}

private extension DisplayCounter {
    var tint: Color {
        switch self {
        case .waits, .wait4, .head0, .head1, .tailOK0, .tailOK1, .phaseChecks0,
             .phaseChecks1, .referenceChecks, .referenceReady, .primed, .primeHits, .displayHits:
            NVTheme.accent
        case .tail0, .tail1, .phaseDeferred0, .phaseDeferred1, .displayMisses:
            NVTheme.textPrimary
        default:
            NVTheme.warning
        }
    }
}

private extension L10n {
    var counterTitle: String { t("Bộ đếm GPU và màn hình", "GPU and display counters") }
    var noReading: String { t("Không khả dụng", "Reading unavailable") }
    var waiting: String { t("Chờ lấy mẫu", "Awaiting sample") }

    func period(_ interval: CounterInterval) -> String {
        guard let seconds = interval.seconds else { return interval.totals.isEmpty ? noReading : waiting }
        let time = String(format: "%.1f", seconds)
        return t("Trong \(time) giây", "Last \(time) s")
    }

    func title(_ group: CounterGroup) -> String {
        switch group {
        case .general: t("Chờ GPU và sao chép hiển thị", "GPU waits and display copies")
        case .retries: t("Lượt thử lại bổ sung theo đầu ra", "Extra retries by head")
        case .phase: t("Pha VBL theo đầu ra", "VBL phase by head")
        case .prezero: t("Bộ nhớ VRAM đã xóa sẵn", "VRAM pre-zero pool")
        }
    }

    func shortTitle(_ group: CounterGroup) -> String {
        switch group {
        case .general: t("Chờ và sao chép", "Waits and copies")
        case .retries: t("Thử lại bổ sung", "Extra retries")
        case .phase: t("Pha VBL", "VBL phase")
        case .prezero: t("Xóa sẵn VRAM", "VRAM pre-zero")
        }
    }

    func highlightTitle(_ first: DisplayCounter) -> String {
        switch first {
        case .tailOK0, .tailOK1:
            let head = first == .tailOK0 ? 0 : 1
            return t("H\(head) · Thành công / nhận", "H\(head) · Succeeded / admitted")
        case .phaseLate0, .phaseLate1:
            let head = first == .phaseLate0 ? 0 : 1
            return t("H\(head) · Muộn / hoãn", "H\(head) · Late / deferred")
        default:
            return counterName(first)
        }
    }

    func counterName(_ counter: DisplayCounter, includeHead: Bool = true) -> String {
        let wait = t("Chờ GPU", "GPU waits")
        let head = includeHead ? (counter.rawValue.hasSuffix("_h0") ? "H0 · " : "H1 · ") : ""
        switch counter {
        case .waits: return wait
        case .wait4: return "\(wait) ≥ 4 ms"
        case .wait12: return "\(wait) ≥ 12 ms"
        case .waitFrame: return "\(wait) ≥ 16.667 ms"
        case .timeouts: return t("Hết giờ GPU", "Timeouts")
        case .expired: return t("Sao chép hết hạn", "Expired copies")
        case .skipped: return t("Sao chép bị bỏ qua", "Skipped copies")
        case .limit: return t("Giới hạn thử lại", "Retry limit")
        case .firstLate: return t("Lần gọi đầu muộn", "Late first callback")
        case .rearmLate: return t("Lần gọi lại muộn", "Late retry callback")
        case .deadline: return t("Quá hạn lập lịch", "Scheduling deadline")
        case .overlap: return t("Sao chép chồng lấn", "Overlapping copies")
        case .rejected: return t("Sao chép bị từ chối", "Rejected copies")
        case .latchTimeouts: return t("Hết giờ chốt khung", "Flip latch timeouts")
        case .head0, .head1:
            let number = counter == .head0 ? 0 : 1
            return t("H\(number) · Lật khung đã xác nhận", "H\(number) · Completed copy flips")
        case .tail0, .tail1: return head + t("Vào lượt bổ sung", "Extra retries admitted")
        case .tailOK0, .tailOK1: return head + t("Được chấp nhận", "Retry accepted")
        case .tailBusy0, .tailBusy1: return head + t("Bộ đệm bận", "Framebuffer busy")
        case .tailExpired0, .tailExpired1: return head + t("Hết thời hạn", "Retry expired")
        case .tailCancelled0, .tailCancelled1: return head + t("Đã hủy", "Retry cancelled")
        case .phaseChecks0, .phaseChecks1: return head + t("Kiểm tra pha", "Phase checks")
        case .phaseLate0, .phaseLate1: return head + t("Đến muộn", "Late callbacks")
        case .phaseDeferred0, .phaseDeferred1: return head + t("Đã hoãn", "Deferred callbacks")
        case .referenceReady: return t("H0 · Có tham chiếu", "H0 · Reference available")
        case .referenceChecks: return t("H0 · Đã so sánh", "H0 · Reference comparisons")
        case .referenceExtra: return t("H0 · Phát hiện thêm lượt đến muộn", "H0 · Additional late callbacks")
        case .primed: return t("Khối chuẩn bị trước", "Spares prepared")
        case .primeHits: return t("Dùng khối chuẩn bị trước", "Prepared spare hits")
        case .displayHits: return t("Đúng kích thước màn hình", "Display-size hits")
        case .displayMisses: return t("Thiếu khối đúng kích thước", "Display-size misses")
        }
    }
}

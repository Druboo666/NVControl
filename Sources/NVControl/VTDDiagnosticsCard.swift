import NVControlCore
import SwiftUI

struct VTDDiagnosticsCard: View {
    let viewModel: AppViewModel
    private var l: L10n { viewModel.l10n }

    var body: some View {
        ProCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                statusRow("cpu", l.t("Dịch vụ AppleVTD", "AppleVTD service"), serviceStatus,
                          positive: viewModel.vtd?.service == .detected)
                statusRow("arrow.triangle.swap", l.t("Ánh xạ DMA · Trình điều khiển NVRM", "DMA remapping · NVRM driver"),
                          dmaStatus, positive: dmaEnabled)
                    .help(dmaHelp)
                Divider()
                DisclosureGroup(l.t("Chính sách WindowServer", "WindowServer policies")) {
                    if let diagnostics = viewModel.vtd {
                        policies(diagnostics)
                        if let batch = diagnostics.readyBatch {
                            Text(l.t("Lô sẵn sàng · Tiến trình đã nhận \(batch.accepted) lần khi ghi mẫu · Độ sâu \(batch.depth)",
                                     "Ready batch · Process total at sample \(batch.accepted) · Depth \(batch.depth)"))
                                .font(.system(size: 11.5).monospacedDigit())
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 6)
                        }
                        if let date = diagnostics.sampledAt {
                            let stamp = date.formatted(date: .omitted, time: .standard)
                            Text(l.t("Mẫu kết thúc lúc \(stamp). Trình điều khiển chỉ ghi một số sự kiện. Không có bản ghi không có nghĩa tính năng đã tắt. Bấm Làm mới để kiểm tra lại.",
                                     "Sample ended at \(stamp). The driver logs selected events. No record does not mean a feature is off. Click Refresh to check again."))
                                .font(.system(size: 11.5))
                                .foregroundStyle(NVTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        Text(loading)
                    }
                }
                DisclosureGroup(l.t("NVK · Chờ một hàng rào nhị phân", "NVK · Single binary fence wait")) {
                    if let diagnostics = viewModel.vtd {
                        fenceDetails(diagnostics)
                    } else {
                        Text(loading)
                    }
                }
                DisclosureGroup(l.t("Chờ GPU và sao chép hiển thị", "GPU waits and display copies")) {
                    DisplayCounterTable(interval: viewModel.counterInterval,
                                        modes: viewModel.displayModeDescriptions, l: l)
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(NVTheme.textPrimary)
            .tint(NVTheme.accent)
        }
    }

    private func statusRow(_ icon: String, _ title: String, _ value: String, positive: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).frame(width: 16).foregroundStyle(NVTheme.textSecondary)
            Text(title)
            Spacer(minLength: 4)
            Text(value)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .foregroundStyle(positive ? NVTheme.accent : NVTheme.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var loading: String { l.t("Đang đọc…", "Reading…") }
    private var unknown: String { l.t("Không rõ", "unknown") }
    private var failed: String { l.t("Lỗi đọc", "Read failed") }

    private var serviceStatus: String {
        switch viewModel.vtd?.service {
        case .detected: return l.t("Đã phát hiện", "Detected")
        case .absent: return l.t("Không phát hiện", "Not detected")
        case .unreadable: return failed
        case nil: return loading
        }
    }

    private var dmaEnabled: Bool {
        if case .enabled = viewModel.vtd?.dma { return true }
        return false
    }

    private var dmaHelp: String {
        guard case let .enabled(system, device) = viewModel.vtd?.dma else { return dmaStatus }
        let s = system ? 1 : 0
        let d = device ? 1 : 0
        return l.t("Đã bật · Hệ thống \(s) / Thiết bị \(d)", "Enabled · System \(s) / Device \(d)")
    }

    private var dmaStatus: String {
        switch viewModel.vtd?.dma {
        case .enabled(true, false):
            return l.t("Đã bật · Bộ ánh xạ hệ thống", "Enabled · System mapper")
        case .enabled(false, true):
            return l.t("Đã bật · Bộ ánh xạ thiết bị", "Enabled · Device mapper")
        case .enabled(true, true):
            return l.t("Đã bật · Bộ ánh xạ hệ thống và thiết bị", "Enabled · System and device mappers")
        case .enabled(false, false): return unknown
        case .identity: return l.t("Ánh xạ đồng nhất", "Identity mapping")
        case .conflicting: return l.t("Không rõ · Nhật ký mâu thuẫn", "Unknown · Conflicting records")
        case .unreadable: return l.t("Không rõ · Không đọc được nhật ký", "Unknown · Log unavailable")
        case .unknown: return unknown
        case nil: return loading
        }
    }

    private func policies(_ diagnostics: VTDDiagnostics) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 9) {
            GridRow {
                Text("NVMTL")
                Text(l.t("Tệp", "Config file"))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(l.t("Điều kiện AppleVTD", "AppleVTD condition"))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(l.t("Nhật ký 2 phút", "Log sample · 2 min"))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(NVTheme.textSecondary)
            ForEach(diagnostics.policies, id: \.key) { policy in
                GridRow {
                    Text(policy.key.rawValue)
                        .monospaced()
                        .fixedSize()
                        .textSelection(.enabled)
                    Text(policy.value ?? (diagnostics.configReadable ? "—" : failed))
                    Text(condition(policy.condition))
                        .help(policy.blockedBy.map { l.t("Kiểm tra \($0)", "Check \($0)") } ?? condition(policy.condition))
                    Text(activity(policy.activity))
                }
            }
        }
        .font(.system(size: 11.5))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 10)
    }

    private func condition(_ condition: VTDDiagnostics.Condition) -> String {
        switch condition {
        case .match: return l.t("Đáp ứng", "Matched")
        case .mismatch: return l.t("Không đáp ứng", "Unmatched")
        case .unknown: return unknown
        case .notRequested: return "—"
        case .optionNotDetected: return l.t("Không thấy tùy chọn", "Option not detected")
        }
    }

    private func activity(_ activity: VTDDiagnostics.Activity) -> String {
        switch activity {
        case .queued: return l.t("Đã xếp hàng", "Queued")
        case .completed: return l.t("Đã sao chép", "Copy completed")
        case .ready: return l.t("Luồng sẵn sàng", "Thread ready")
        case .assisted: return l.t("Đã hỗ trợ", "Assisted")
        case .accepted: return l.t("Đã nhận lệnh kế tiếp", "Adjacent submit accepted")
        case .batchAccepted: return l.t("Đã nhận lô sẵn sàng", "Ready batch accepted")
        case .noRecord: return l.t("Không có bản ghi", "No matching record")
        case .unavailable: return l.t("Không thể đọc nhật ký", "Log unavailable")
        case .unknown: return unknown
        }
    }

    private func fenceDetails(_ diagnostics: VTDDiagnostics) -> some View {
        let fence = diagnostics.fence
        return VStack(alignment: .leading, spacing: 8) {
            LabeledContent {
                Text(fence.value ?? (diagnostics.configReadable ? "—" : failed))
                    .textSelection(.enabled)
            } label: {
                Text(NVKFenceDiagnostics.key).monospaced().textSelection(.enabled)
            }
            LabeledContent(l.t("Điều kiện cho WindowServer", "WindowServer condition"),
                           value: fenceCondition(fence.condition))
            LabeledContent(l.t("Tiến trình WindowServer hiện tại", "Current WindowServer process"),
                           value: fenceActivity(fence.activity))
            Text(l.t("Trên hàng đợi đồ họa, NVK chỉ ghi lần gọi chờ có thời hạn thành công đầu tiên cho mỗi tiến trình. Lệnh có thể trả về ngay.",
                     "For a single binary fence on a graphics queue, NVK logs only the first successful timed wait call per process. It can return immediately."))
                .foregroundStyle(NVTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11.5))
        .padding(.top, 10)
    }

    private func fenceCondition(_ state: NVKFenceDiagnostics.Condition) -> String {
        switch state {
        case .defaultOff: return l.t("Tắt theo mặc định", "Off by default")
        case .matched: return condition(.match)
        case .serviceAbsent: return l.t("Không phát hiện AppleVTD", "AppleVTD not detected")
        case .otherProcess: return l.t("Chọn tiến trình khác", "Another process selected")
        case .eventWaitDisabled: return "NVRM_EVENT_WAIT=0"
        case .optionNotDetected: return condition(.optionNotDetected)
        case .unknown: return unknown
        }
    }

    private func fenceActivity(_ state: NVKFenceDiagnostics.Activity) -> String {
        switch state {
        case .called: return l.t("Đã gọi chờ có thời hạn", "Timed wait called")
        case .noRecord: return activity(.noRecord)
        case .stale: return l.t("Bản ghi đã cũ", "Stale record")
        case .otherProcess: return l.t("Bản ghi từ tiến trình khác", "Record from another process")
        case .unverified: return l.t("Không thể xác minh", "Unverified")
        case .unavailable: return activity(.unavailable)
        }
    }
}

private struct DisplayCounterTable: View {
    let interval: CounterInterval
    let modes: [String]
    let l: L10n

    private var duration: String {
        guard let seconds = interval.seconds else { return l.t("Chưa đủ mẫu", "Insufficient samples") }
        let time = String(format: "%.1f", seconds)
        return l.t("Trong \(time) giây", "Last \(time) s")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 6) {
                GridRow {
                    Text(l.t("Bộ đếm", "Counter")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(l.t("Tổng cộng", "Cumulative"))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .gridColumnAlignment(.trailing)
                    Text(duration)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .gridColumnAlignment(.trailing)
                }
                .foregroundStyle(NVTheme.textSecondary)
                ForEach(DisplayCounter.allCases, id: \.self) { counter in
                    GridRow {
                        Text(name(counter)).help("debug." + counter.rawValue)
                        Text(interval.totals[counter].map(String.init) ?? "—")
                        Text(interval.changes[counter].map(String.init) ?? "—")
                    }
                }
            }
            .monospacedDigit()
            if !modes.isEmpty {
                Text(modes.joined(separator: "   ·   "))
            }
            Text(l.t("Bộ đếm hết hạn và bỏ qua có thể trùng nhau. Cả hai đều không đo số khung hình video bị mất.",
                     "Expired and skipped copies can overlap. Neither counts dropped video frames."))
                .foregroundStyle(NVTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11.5))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 10)
    }

    private func name(_ counter: DisplayCounter) -> String {
        let wait = l.t("Chờ GPU", "GPU waits")
        switch counter {
        case .waits: return wait
        case .wait4: return "\(wait) ≥ 4 ms"
        case .wait12: return "\(wait) ≥ 12 ms"
        case .waitFrame: return "\(wait) ≥ 16.667 ms"
        case .timeouts: return l.t("Hết giờ GPU", "Timeouts")
        case .expired: return l.t("Sao chép hết hạn", "Expired copies")
        case .skipped: return l.t("Sao chép bị bỏ qua", "Skipped copies")
        case .limit: return l.t("Giới hạn thử lại", "Retry limit")
        case .firstLate: return l.t("Lần gọi đầu muộn", "Late first callback")
        case .rearmLate: return l.t("Lần gọi lại muộn", "Late retry callback")
        case .deadline: return l.t("Quá hạn lập lịch", "Scheduling deadline")
        case .overlap: return l.t("Sao chép chồng lấn", "Overlapping copies")
        case .rejected: return l.t("Sao chép bị từ chối", "Rejected copies")
        case .latchTimeouts: return l.t("Hết giờ chốt khung", "Flip latch timeouts")
        case .head0, .head1:
            let head = counter == .head0 ? 0 : 1
            return l.t("H\(head) · Lật khung đã xác nhận", "H\(head) · Completed copy flips")
        }
    }
}

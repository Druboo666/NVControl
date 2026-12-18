import NVControlCore
import SwiftUI

private extension L10n {
    var unavailableReading: String { t("Không khả dụng", "Reading unavailable") }
    var pendingReading: String { t("Chờ lấy mẫu", "Awaiting sample") }

    func capability(_ supported: Bool?) -> String {
        guard let supported else { return unavailableReading }
        return supported ? t("Có", "Present") : t("Không thấy", "Not detected")
    }
}

struct VTDDiagnosticsCard: View {
    let viewModel: AppViewModel
    private var l: L10n { viewModel.l10n }

    var body: some View {
        VStack(spacing: 18) {
            ProGroupCard(title: l.t("AppleVTD và DMA", "AppleVTD and DMA"), icon: "cpu") {
                VStack(spacing: 0) {
                    statusRow(l.t("Dịch vụ AppleVTD", "AppleVTD service"), serviceStatus,
                              positive: viewModel.vtd?.service == .detected)
                    policyDivider
                    statusRow(l.t("Ánh xạ DMA · Trình điều khiển NVRM", "DMA remapping · NVRM driver"),
                              dmaStatus, positive: dmaEnabled)
                        .help(dmaHelp)
                }
            }
            WindowServerPolicyCard(viewModel: viewModel)
            DisplayDiagnosticsCard(viewModel: viewModel)
        }
    }

    private func statusRow(_ title: String, _ value: String, positive: Bool) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(NVTheme.textPrimary)
            Spacer(minLength: 4)
            StatusPill(text: value, tone: positive ? .positive : .neutral)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private var loading: String { l.pendingReading }

    private var serviceStatus: String {
        switch viewModel.vtd?.service {
        case .detected: return l.t("Đã phát hiện", "Detected")
        case .absent: return l.t("Không phát hiện", "Not detected")
        case .unreadable: return l.unavailableReading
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
        case .enabled(false, false): return l.unavailableReading
        case .identity: return l.t("Ánh xạ đồng nhất", "Identity mapping")
        case .conflicting: return l.t("Không rõ · Nhật ký mâu thuẫn", "Unknown · Conflicting records")
        case .unreadable, .unknown: return l.unavailableReading
        case nil: return loading
        }
    }
}

@MainActor private var policyDivider: some View {
    Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
}

private struct WindowServerPolicyCard: View {
    let viewModel: AppViewModel
    private var l: L10n { viewModel.l10n }

    var body: some View {
        ProGroupCard(title: l.t("Chính sách WindowServer", "WindowServer policies"), icon: "slider.horizontal.3") {
            VStack(alignment: .leading, spacing: 0) {
                VTDGroupRow(viewModel: viewModel)
                policyDivider
                StutterTroubleshootingRows(viewModel: viewModel)
                policyDivider
                DisclosureGroup(l.t("Điều kiện và hoạt động", "Conditions and runtime records")) {
                    if let diagnostics = viewModel.vtd {
                        records(diagnostics)
                    } else {
                        Text(l.pendingReading).foregroundStyle(NVTheme.textSecondary).padding(16)
                    }
                }
                .tint(NVTheme.accent)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(NVTheme.textPrimary)
        }
    }

    private func records(_ diagnostics: VTDDiagnostics) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let launch = diagnostics.launch {
                let service = launch.service == 1 ? l.t("Đã phát hiện", "Detected") :
                    (launch.service == 0 ? l.t("Không phát hiện", "Not detected") : l.flowMissing)
                let configured = launch.configured.nonzeroBitCount
                let supplied = launch.supplied.nonzeroBitCount
                Text(l.t("AppleVTD khi khởi động · \(service) · Cấu hình \(configured) · Tự bổ sung \(supplied)",
                         "AppleVTD at launch · \(service) · Configured \(configured) · Supplied \(supplied)"))
                    .help("configured=\(launch.configured) supplied=\(launch.supplied) readable=\(launch.readable ? 1 : 0)")
            } else if viewModel.driver?.automaticVTDKeys.isEmpty == false {
                LabeledContent("WindowServer · AppleVTD", value: l.flowMissing)
            }
            policies(diagnostics)
            if viewModel.driver?.reservedTailSupported == true || diagnostics.reservedTail != nil {
                LabeledContent(DriverSettings.reservedTail, value: diagnostics.reservedTail ?? (diagnostics.reservedTailAutomatic ? l.autoVTD : "—"))
                    .font(.system(size: 11.5, design: .monospaced))
            }
            if let count = diagnostics.fifthDirectCount {
                Text(l.t("P010 · Lần truyền trực tiếp thứ năm · Tổng của tiến trình khi lấy mẫu \(count)",
                         "P010 fifth direct transfer · Process total at sample \(count)"))
                    .monospacedDigit()
            }
            if let batch = diagnostics.readyBatch {
                Text(l.t("Lô sẵn sàng · Tiến trình đã nhận \(batch.accepted) lần khi ghi mẫu · Độ sâu \(batch.depth)",
                         "Ready batch · Process total at sample \(batch.accepted) · Depth \(batch.depth)"))
                    .monospacedDigit()
            }
            if let date = diagnostics.sampledAt {
                let stamp = date.formatted(date: .omitted, time: .standard)
                Text(l.t("Mẫu kết thúc lúc \(stamp). Trình điều khiển chỉ ghi một số sự kiện. Không có bản ghi không có nghĩa tính năng đã tắt. Bấm Làm mới để kiểm tra lại.",
                         "Sample ended at \(stamp). The driver logs selected events. No record does not mean a feature is off. Click Refresh to check again."))
                    .foregroundStyle(NVTheme.textSecondary)
            }
            Rectangle().fill(NVTheme.hairline).frame(height: 1)
            Text(l.t("NVK · Chờ một hàng rào nhị phân", "NVK · Single binary fence wait"))
                .font(.system(size: 13, weight: .medium))
            fenceDetails(diagnostics)
        }
        .font(.system(size: 11.5))
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
    }

    private func policies(_ diagnostics: VTDDiagnostics) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 9) {
            GridRow {
                Text("NVMTL")
                Text(l.t("Hỗ trợ", "Capability"))
                Text(l.t("Tệp", "Config file"))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(l.t("Điều kiện", "Conditions"))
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
                    Text(l.capability(policy.supported))
                    Text(policy.value.map { $0.isEmpty ? "\"\"" : $0 } ?? (policy.automatic ? l.autoVTD : diagnostics.configReadable ? "—" : l.unavailableReading))
                    Text(condition(policy.condition))
                        .help(policy.blockedBy.map(l.policyRequirement) ?? condition(policy.condition))
                    Text(activity(policy.activity))
                }
            }
        }
        .font(.system(size: 11.5))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func condition(_ condition: VTDDiagnostics.Condition) -> String {
        switch condition {
        case .match: return l.t("Đáp ứng", "Matched")
        case .mismatch: return l.t("Không đáp ứng", "Unmatched")
        case .unknown: return l.unavailableReading
        case .notRequested: return "—"
        case .optionNotDetected: return l.t("Không thấy tùy chọn", "Option not detected")
        }
    }

    private func activity(_ activity: VTDDiagnostics.Activity) -> String {
        switch activity {
        case .queued: return l.t("Đã xếp hàng", "Queued")
        case .fifthDirect: return l.t("Truyền trực tiếp thứ năm", "Fifth direct transfer")
        case .completed: return l.t("Đã sao chép", "Copy completed")
        case .ready: return l.t("Luồng sẵn sàng", "Thread ready")
        case .wakeRequested: return l.t("Đã yêu cầu đánh thức sớm", "Early wake requested")
        case .assisted: return l.t("Đã hỗ trợ", "Assisted")
        case .accepted: return l.t("Đã nhận lệnh kế tiếp", "Adjacent submit accepted")
        case .batchAccepted: return l.t("Đã nhận lô sẵn sàng", "Ready batch accepted")
        case .paired: return l.t("Đã ghép lệnh gọi lại", "Paired callback")
        case .noRecord: return l.t("Không có bản ghi", "No matching record")
        case .unavailable, .unknown: return l.unavailableReading
        }
    }

    private func fenceDetails(_ diagnostics: VTDDiagnostics) -> some View {
        let fence = diagnostics.fence
        return VStack(alignment: .leading, spacing: 8) {
            LabeledContent(l.t("Hỗ trợ chờ / dùng lại bộ đếm", "Wait / counter reuse capability"),
                           value: "\(l.capability(fence.waitSupported)) / \(l.capability(fence.reuseSupported))")
            LabeledContent {
                Text(fence.value ?? (fence.automatic ? l.autoVTD : diagnostics.configReadable ? "—" : l.unavailableReading))
                    .textSelection(.enabled)
            } label: {
                Text(NVKFenceDiagnostics.key).monospaced().textSelection(.enabled)
            }
            LabeledContent(l.t("Điều kiện cho WindowServer", "WindowServer condition"),
                           value: fenceCondition(fence.condition))
            LabeledContent(l.t("WindowServer · Gọi chờ có thời hạn", "WindowServer · Timed wait"),
                           value: fenceActivity(fence.activity))
            LabeledContent(l.t("WindowServer · Dùng lại bộ đếm sự kiện", "WindowServer · Event count reuse"),
                           value: fenceActivity(fence.reuse))
            Text(l.t("Trên hàng đợi đồ họa, NVK chỉ ghi lần gọi chờ có thời hạn thành công đầu tiên cho mỗi tiến trình. Lệnh có thể trả về ngay.",
                     "For a single binary fence on a graphics queue, NVK logs only the first successful timed wait call per process. It can return immediately."))
                .foregroundStyle(NVTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11.5))
    }

    private func fenceCondition(_ state: NVKFenceDiagnostics.Condition) -> String {
        switch state {
        case .off: return l.t("Tắt", "Off")
        case .defaultOff: return l.t("Tắt theo mặc định", "Off by default")
        case .matched: return condition(.match)
        case .serviceAbsent: return l.t("Không phát hiện AppleVTD", "AppleVTD not detected")
        case .otherProcess: return l.t("Chọn tiến trình khác", "Another process selected")
        case .eventWaitDisabled: return "NVRM_EVENT_WAIT=0"
        case .optionNotDetected: return condition(.optionNotDetected)
        case .unknown: return l.unavailableReading
        }
    }

    private func fenceActivity(_ state: NVKFenceDiagnostics.Activity) -> String {
        switch state {
        case .called: return l.t("Đã gọi chờ có thời hạn", "Timed wait called")
        case .reused: return l.t("Đã dùng lại", "Reused")
        case .noRecord: return activity(.noRecord)
        case .stale: return l.t("Bản ghi đã cũ", "Stale record")
        case .otherProcess: return l.t("Bản ghi từ tiến trình khác", "Record from another process")
        case .unverified: return l.unavailableReading
        case .unavailable: return activity(.unavailable)
        }
    }
}

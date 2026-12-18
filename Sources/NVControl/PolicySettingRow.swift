import NVControlCore
import SwiftUI

extension L10n {
    var autoVTD: String { t("Tự động · AppleVTD", "Auto · AppleVTD") }

    func policyRequirement(_ key: String) -> String {
        if key == "NVMTL_SURFIN_UPLOAD" {
            return t("NVMTL_SURFIN_UPLOAD=cpu vô hiệu hóa việc nhập IOSurface.",
                     "NVMTL_SURFIN_UPLOAD=cpu disables IOSurface import.")
        }
        let required = switch key {
        case "NVMTL_P010_MAPPING_PROFILE": "\(key)=dual-pool-ring"
        case "NVMTL_P010_ASYNC": "\(key)=1"
        default: key
        }
        return t("Kiểm tra \(required)", "Check \(required)")
    }
}

struct VTDGroupRow: View {
    let viewModel: AppViewModel
    private var l: L10n { viewModel.l10n }

    private func modeLabel(_ mode: VTDGroupMode) -> String {
        switch mode {
        case .automatic: l.t("Theo lúc khởi động", "Follow startup")
        case .disabled: l.t("Tắt", "Off")
        case .custom: l.t("Tùy chỉnh", "Custom policy")
        case .driverDefault: l.t("Mặc định trình điều khiển", "Driver Default")
        case .unavailable: l.t("Không khả dụng", "Reading unavailable")
        }
    }

    var body: some View {
        if let driver = viewModel.driver {
            let draft = viewModel.currentPlan?.newConfText ?? viewModel.rawConfText
            let mode = driver.vtdMode(in: draft)
            let editable = driver.groupIDs
            let manual = editable.filter { key in
                guard let value = driver.windowServerValue(key, in: draft) else { return false }
                return value != "applevtd"
            }
            let blockers = Set(DriverCatalog.vtdGroup.compactMap {
                editable.contains($0.id) ? $0.windowServerBlocker(in: draft, driver: driver) : nil
            })
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text(l.t("Tối ưu AppleVTD tự động", "Automatic AppleVTD optimization"))
                        .font(.system(size: 13, weight: .medium))
                    StatusPill(text: modeLabel(mode), tone: mode == .custom ? .warning : .neutral)
                    if mode == .automatic {
                        switch viewModel.vtd?.service {
                        case .detected: StatusPill(text: l.t("Đáp ứng", "Matched"), tone: .positive)
                        case .absent: StatusPill(text: l.t("Không phát hiện AppleVTD", "AppleVTD not detected"))
                        case .unreadable, nil: StatusPill(text: l.flowMissing)
                        }
                    }
                    Spacer()
                    if !editable.isEmpty {
                        ProPillSelector(options: [("auto", l.t("Tự động", "Auto")), ("off", l.t("Tắt", "Off"))],
                                        selection: Binding(get: {
                            mode == .automatic ? "auto" : mode == .disabled ? "off" : ""
                        }, set: { viewModel.stageVTDGroup(automatic: $0 == "auto") }))
                        .disabled(!editable.allSatisfy(viewModel.canEdit))
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(l.t("Tối ưu AppleVTD tự động", "Automatic AppleVTD optimization"))
                    }
                }
                let count = editable.count
                let overrides = manual.count
                Text(l.t("\(count)/8 tùy chọn · \(overrides) ghi đè · Đăng nhập lại sau khi lưu",
                         "\(count)/8 editable · \(overrides) overrides · Log out and back in after saving"))
                    .foregroundStyle(NVTheme.textSecondary)
                if driver.automaticVTDKeys.isEmpty && !editable.isEmpty {
                    Text(l.t("Phiên bản này cần giá trị applevtd rõ ràng.", "This driver needs explicit applevtd selectors."))
                        .foregroundStyle(NVTheme.textSecondary)
                }
                if [VTDPolicy.p010, .surface].contains(where: { $0.isGlobalOverride(driver.windowServerValue($0.rawValue, in: draft)) }) {
                    Text(l.t("Giá trị 1 áp dụng cho mọi tiến trình, không cần AppleVTD.",
                             "Value 1 applies to all processes without requiring AppleVTD."))
                        .foregroundStyle(NVTheme.warning)
                }
                ForEach(blockers.sorted(), id: \.self) { key in
                    Text(l.policyRequirement(key)).foregroundStyle(NVTheme.warning)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
    }
}

struct StutterTroubleshootingRows: View {
    let viewModel: AppViewModel
    private var l: L10n { viewModel.l10n }

    var body: some View {
        DisclosureGroup(l.t("Khắc phục giật hình", "Stutter troubleshooting")) {
            VStack(alignment: .leading, spacing: 12) {
                if let driver = viewModel.driver {
                    let proposed = viewModel.currentPlan?.newConfText ?? viewModel.rawConfText
                    ForEach(DriverCatalog.stutterControls) { descriptor in
                        row(descriptor, driver: driver, proposed: proposed)
                    }
                    Text(l.t("Chỉ đổi một mục mỗi lần. Bấm Áp dụng rồi đăng xuất và đăng nhập lại.",
                             "Change one option at a time. Apply, then log out and back in."))
                        .foregroundStyle(NVTheme.textSecondary)
                } else {
                    Text(l.t("Đang đọc cấu hình trình điều khiển", "Reading driver settings"))
                        .foregroundStyle(NVTheme.textSecondary)
                }
            }
            .padding(.top, 10)
        }
        .tint(NVTheme.accent)
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private func row(_ descriptor: SettingDescriptor, driver: DriverSettings, proposed: String) -> some View {
        let id = descriptor.id
        let draftOverride = viewModel.value(for: id)
        let configured = driver.windowServerValue(id, in: proposed)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title(id))
                Spacer()
                ProPillSelector(options: [("default", l.t("Mặc định trình điều khiển", "Driver Default")),
                                           ("0", l.t("Tắt", "Off"))],
                                selection: Binding(get: { draftOverride ?? "default" }, set: { option in
                                    viewModel.setValue(option == "0" ? "0" : nil, for: id)
                                }))
                    .disabled(!viewModel.canEdit(id))
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(title(id))
            }
            if !driver.supportedIDs.contains(id) {
                Text(l.t("Không thể chỉnh tùy chọn này cho trình điều khiển hoặc cấu hình hiện tại.",
                         "Not editable with the current driver or configuration."))
                    .foregroundStyle(NVTheme.textSecondary)
            } else {
                let value = configured.map { $0.isEmpty ? "\"\"" : $0 } ?? "—"
                Text(l.t("Giá trị cấu hình: \(value)", "Configured value: \(value)"))
                    .foregroundStyle(NVTheme.textSecondary)
                if draftOverride != nil && draftOverride != "0" {
                    Text(l.t("Ghi đè tùy chỉnh", "Custom override"))
                        .foregroundStyle(NVTheme.warning)
                }
                if id == DriverCatalog.readySubmitKey && configured == "0" {
                    Text(l.t("Tạm dừng lượt gửi liền kề, lô sẵn sàng và gọi lại ghép cặp.",
                             "Also blocks adjacent submissions, ready batches and paired callbacks."))
                        .foregroundStyle(NVTheme.textSecondary)
                }
                if id == VTDPolicy.sweep.rawValue,
                   let blocker = descriptor.windowServerBlocker(in: proposed, driver: driver) {
                    Text(l.policyRequirement(blocker)).foregroundStyle(NVTheme.textSecondary)
                }
            }
        }
        .help(descriptor.key)
    }

    private func title(_ id: String) -> String {
        switch id {
        case DriverCatalog.readySubmitKey:
            l.t("Gửi trực tiếp khi hàng đợi sẵn sàng", "Ready queue submission")
        case DriverCatalog.singleSurfaceKey:
            l.t("Bàn giao một bề mặt", "Single-surface handoff")
        default:
            l.t("Giữ ánh xạ P010 đang hoạt động", "P010 active sweep")
        }
    }
}

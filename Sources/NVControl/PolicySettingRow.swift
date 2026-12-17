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

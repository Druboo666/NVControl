import NVControlCore
import SwiftUI

extension L10n {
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

struct PolicySettingRow: View {
    let descriptor: SettingDescriptor
    let viewModel: AppViewModel
    @State private var hovered = false

    private var l: L10n { viewModel.l10n }
    private var title: String { l.settingTitle(descriptor) }
    private var draft: String? { viewModel.value(for: descriptor.id) }
    private var pending: Bool { draft != viewModel.savedValues[descriptor.id] }
    private var choices: [EnumOption] {
        if case let .choice(options) = descriptor.kind { return options }
        return []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    label.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 4)
                    control
                }
                VStack(alignment: .leading, spacing: 8) {
                    label
                    control
                }
            }
            if let driver = viewModel.driver {
                details(driver)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(hovered ? Color.white.opacity(0.022) : Color.clear)
        .onHover { hovered = $0 }
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(pending ? NVTheme.accent : NVTheme.textPrimary)
            Text(descriptor.key)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(NVTheme.textSecondary)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder private var control: some View {
        if let driver = viewModel.driver {
            if driver.supportedIDs.contains(descriptor.id) {
                let inherit = "__default__"
                ProPillSelector(
                    options: [(inherit, l.t("Mặc định", "default"))] + choices.map {
                        ($0.value, l.optionLabel(descriptor, $0))
                    },
                    selection: Binding(
                        get: { draft ?? inherit },
                        set: { viewModel.setValue($0 == inherit ? nil : $0, for: descriptor.id) }
                    )
                )
                .disabled(!viewModel.canEdit(descriptor.id))
                .accessibilityElement(children: .contain)
                .accessibilityLabel(title)
            } else {
                StatusPill(text: l.t("Không khả dụng", "Reading unavailable"))
            }
        } else {
            ProgressView().controlSize(.small)
        }
    }

    @ViewBuilder private func details(_ driver: DriverSettings) -> some View {
        let saved = driver.configured[descriptor.id]
        let effective = viewModel.configuredDraft(for: descriptor.id)
        if VTDPolicy(rawValue: descriptor.key)?.isGlobalOverride(effective) == true {
            Text(l.t("Giá trị 1 áp dụng cho mọi tiến trình, không cần AppleVTD.",
                     "Value 1 applies to all processes without requiring AppleVTD."))
                .foregroundStyle(NVTheme.warning)
        }
        if pending {
            let before = l.reviewValue(saved, for: descriptor)
            let after = l.reviewValue(effective, for: descriptor)
            Text(l.t("Đã lưu \(before) · Chưa lưu \(after)", "Saved \(before) · Unsaved \(after)"))
                .foregroundStyle(NVTheme.warning)
        } else if let saved, draft != saved || !choices.contains(where: { $0.value == saved }) || !driver.supportedIDs.contains(descriptor.id) {
            Text(l.t("Trong cấu hình driver · \(saved)", "Driver configuration · \(saved)"))
                .foregroundStyle(NVTheme.textSecondary)
        }
        if driver.supportedIDs.contains(descriptor.id) {
            let conf = viewModel.currentPlan?.newConfText ?? viewModel.rawConfText
            if let key = descriptor.windowServerBlocker(in: conf) {
                Text(l.policyRequirement(key))
                    .foregroundStyle(NVTheme.warning)
            } else if effective == "applevtd", viewModel.vtd?.service == .absent {
                Text(l.t("Không phát hiện AppleVTD", "AppleVTD not detected"))
                    .foregroundStyle(NVTheme.warning)
            }
        }
    }
}

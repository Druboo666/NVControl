import NVControlCore
import SwiftUI

struct DisplayView: View {
    @Bindable var viewModel: AppViewModel
    private var l: L10n { viewModel.l10n }

    private var hdrSettings: [SettingDescriptor] {
        ["hdr", "10bit", "vrr", "startup-hz"].compactMap { DriverCatalog.byId[$0] }
    }

    private var colorSettings: [SettingDescriptor] {
        ["bpc", "format", "range"].compactMap { DriverCatalog.byId[$0] }
    }

    private var scalingSettings: [SettingDescriptor] {
        ["hidpi", "surround", "edp-backlight"].compactMap { DriverCatalog.byId[$0] }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                connectedDisplaysSection
                VRRControl(l: l)
                liveColorToneCard

                ProGroupCard(title: l.t("HDR & Tần số quét (Boot-args · Cần khởi động lại)", "HDR & Refresh Rate (Boot-args · Reboot Required)"), icon: "sparkles.tv") {
                    settingsList(hdrSettings)
                }

                ProGroupCard(title: l.t("Tín hiệu & Không gian màu (Boot-args · Cần khởi động lại)", "Color Output Signal (Boot-args · Reboot Required)"), icon: "paintpalette") {
                    settingsList(colorSettings)
                }

                ProGroupCard(title: l.t("Độ phân giải, HiDPI & Laptop (Boot-args · Cần khởi động lại)", "Scaling, HiDPI & Laptop Panel (Boot-args · Reboot Required)"), icon: "aspectratio") {
                    settingsList(scalingSettings)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, viewModel.hasPendingChanges ? 84 : 24)
        }
    }

    // MARK: - Live Resolution & Refresh Rate Switcher (No Reboot!)

    private var connectedDisplaysSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(viewModel.displays) { d in
                ProCard(padding: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 14) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(NVTheme.canvasBg)
                                    .frame(width: 64, height: 42)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 1.2)
                                    )
                                Text("\(d.refreshHz)Hz")
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .foregroundStyle(NVTheme.textPrimary)
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Text(d.name)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(NVTheme.textPrimary)
                                    StatusPill(text: l.t("Đổi ngay · Không reboot", "Live · No Reboot"), tone: .positive)
                                }
                                Text("\(d.pixelWidth) × \(d.pixelHeight) px  ·  \(l.t("Hiển thị", "Looks like")) \(d.logicalResolution)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(NVTheme.textSecondary)
                            }

                            Spacer()

                            HStack(spacing: 6) {
                                if d.scaleFactor >= 2.0 {
                                    StatusPill(text: "HiDPI \(Int(d.scaleFactor))×", tone: .neutral)
                                }
                                StatusPill(
                                    text: d.supportsEDR ? String(format: "HDR %.1f×", d.maxEDRHeadroom) : "SDR",
                                    tone: .neutral
                                )
                            }
                        }

                        if !d.availableModes.isEmpty {
                            Rectangle().fill(NVTheme.hairline).frame(height: 1)

                            let currentMode = d.availableModes.first(where: \.isCurrent) ?? d.availableModes[0]
                            let uniqueRes: [DisplayModeOption] = {
                                var seen = Set<String>()
                                return d.availableModes.filter { m in
                                    let k = "\(m.width)x\(m.height)-\(m.isHiDPI)"
                                    if seen.contains(k) { return false }
                                    seen.insert(k)
                                    return true
                                }
                            }()
                            let ratesForCurrent = d.availableModes.filter {
                                $0.width == currentMode.width && $0.height == currentMode.height && $0.isHiDPI == currentMode.isHiDPI
                            }

                            HStack(spacing: 12) {
                                HStack(spacing: 6) {
                                    Text(l.t("Độ phân giải:", "Resolution:"))
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(NVTheme.textSecondary)
                                    Picker("", selection: Binding(
                                        get: { "\(currentMode.width)x\(currentMode.height)-\(currentMode.isHiDPI)" },
                                        set: { chosenKey in
                                            if let match = d.availableModes.first(where: {
                                                "\($0.width)x\($0.height)-\($0.isHiDPI)" == chosenKey && $0.refreshHz == currentMode.refreshHz
                                            }) ?? d.availableModes.first(where: {
                                                "\($0.width)x\($0.height)-\($0.isHiDPI)" == chosenKey
                                            }) {
                                                viewModel.applyLiveDisplayMode(displayID: d.displayID, option: match)
                                            }
                                        }
                                    )) {
                                        ForEach(uniqueRes.prefix(14)) { m in
                                            Text(m.resolutionLabel).tag("\(m.width)x\(m.height)-\(m.isHiDPI)")
                                        }
                                    }
                                    .labelsHidden()
                                    .frame(width: 210)
                                }

                                Spacer()

                                if ratesForCurrent.count > 1 {
                                    HStack(spacing: 4) {
                                        Text(l.t("Tần số quét:", "Refresh:"))
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(NVTheme.textSecondary)
                                        ForEach(ratesForCurrent) { rm in
                                            Button {
                                                viewModel.applyLiveDisplayMode(displayID: d.displayID, option: rm)
                                            } label: {
                                                Text("\(rm.refreshHz) Hz")
                                                    .font(.system(size: 11, weight: rm.isCurrent ? .semibold : .regular, design: .rounded))
                                                    .foregroundStyle(rm.isCurrent ? NVTheme.textPrimary : NVTheme.textSecondary)
                                                    .padding(.horizontal, 9)
                                                    .padding(.vertical, 4)
                                                    .background(
                                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                            .fill(rm.isCurrent ? NVTheme.controlActive : NVTheme.canvasBg)
                                                    )
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                            .strokeBorder(rm.isCurrent ? NVTheme.accent.opacity(0.6) : NVTheme.hairline, lineWidth: 1)
                                                    )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Live Hardware LUT Color & Gamma (No Reboot, No Admin!)

    private var liveColorToneCard: some View {
        ProCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(l.t("Gamma, Độ tương phản & Nhiệt màu trực tiếp", "Live Gamma, Contrast & Color Temperature"))
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(NVTheme.textPrimary)
                            StatusPill(text: l.t("Áp dụng ngay · Không reboot", "Instant · No Reboot"), tone: .positive)
                        }
                        Text(l.t("Chỉnh trực tiếp bảng LUT phần cứng màn hình theo thời gian thực (không cần mật khẩu, không cần khởi động lại).", "Adjusts hardware display LUT in real time (no password, no reboot required)."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(NVTheme.textSecondary)
                    }
                    Spacer()
                    Button {
                        viewModel.resetLiveColorTone()
                    } label: {
                        Text(l.t("Khôi phục mặc định", "Reset"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(NVTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.liveColorTone.isNeutral)
                }

                HStack(spacing: 18) {
                    toneSlider(
                        label: "Gamma",
                        valueText: String(format: "%.2f", viewModel.liveColorTone.gamma),
                        value: Binding(
                            get: { viewModel.liveColorTone.gamma },
                            set: { v in
                                var next = viewModel.liveColorTone
                                next.gamma = v
                                viewModel.updateLiveColorTone(next)
                            }
                        ),
                        range: 0.70...1.50
                    )

                    toneSlider(
                        label: l.t("Tương phản", "Contrast"),
                        valueText: "\(Int((viewModel.liveColorTone.contrast * 100).rounded()))%",
                        value: Binding(
                            get: { viewModel.liveColorTone.contrast },
                            set: { v in
                                var next = viewModel.liveColorTone
                                next.contrast = v
                                viewModel.updateLiveColorTone(next)
                            }
                        ),
                        range: 0.75...1.35
                    )

                    toneSlider(
                        label: l.t("Nhiệt màu", "Warmth"),
                        valueText: viewModel.liveColorTone.warmth == 0
                            ? l.t("Trung tính", "Neutral")
                            : (viewModel.liveColorTone.warmth > 0
                               ? l.t("Ấm +\(Int((viewModel.liveColorTone.warmth * 100).rounded()))", "Warm +\(Int((viewModel.liveColorTone.warmth * 100).rounded()))")
                               : l.t("Lạnh \(Int((viewModel.liveColorTone.warmth * 100).rounded()))", "Cool \(Int((viewModel.liveColorTone.warmth * 100).rounded()))")),
                        value: Binding(
                            get: { viewModel.liveColorTone.warmth },
                            set: { v in
                                var next = viewModel.liveColorTone
                                next.warmth = v
                                viewModel.updateLiveColorTone(next)
                            }
                        ),
                        range: -0.25...0.25
                    )
                }
            }
        }
    }

    private func toneSlider(label: String, valueText: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(NVTheme.textSecondary)
                Spacer()
                Text(valueText)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(NVTheme.textPrimary)
            }
            Slider(value: value, in: range)
                .tint(NVTheme.accent)
        }
        .frame(maxWidth: .infinity)
    }

    private func settingsList(_ items: [SettingDescriptor]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, desc in
                ProSettingRow(descriptor: desc, viewModel: viewModel)
                if idx < items.count - 1 {
                    Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
                }
            }
        }
    }
}

struct ProSettingRow: View {
    let descriptor: SettingDescriptor
    @Bindable var viewModel: AppViewModel
    @State private var hovered: Bool = false

    private var l: L10n { viewModel.l10n }
    private var currentValue: String? { viewModel.value(for: descriptor.id) }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(l.settingTitle(descriptor))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(NVTheme.textPrimary)
                    EffectTag(effect: descriptor.effect, l10n: l)
                }
                Text(l.settingSubtitle(descriptor))
                    .font(.system(size: 11.5))
                    .foregroundStyle(NVTheme.textSecondary)
                if let driver = viewModel.driver {
                    let saved = driver.configured[descriptor.id]
                    let pending = currentValue != viewModel.savedValues[descriptor.id]
                    if pending || (saved != nil && (currentValue != saved || !driver.supportedIDs.contains(descriptor.id))) {
                        let previous = l.reviewValue(saved, for: descriptor)
                        let next = l.reviewValue(viewModel.configuredDraft(for: descriptor.id), for: descriptor)
                        Text(pending
                             ? l.t("Đã lưu \(previous) · Chưa lưu \(next)", "Saved \(previous) · Unsaved \(next)")
                             : l.t("Trong cấu hình driver · \(previous)", "Driver configuration · \(previous)"))
                            .font(.caption)
                            .foregroundStyle(pending ? NVTheme.warning : NVTheme.textSecondary)
                    }
                }
                if let note = l.settingArchNote(descriptor) {
                    Text(note)
                        .font(.system(size: 10.5))
                        .foregroundStyle(NVTheme.textTertiary)
                        .padding(.top, 1)
                }
            }

            Spacer(minLength: 16)

            if viewModel.driver == nil {
                ProgressView().controlSize(.small)
            } else if viewModel.driver?.supportedIDs.contains(descriptor.id) != true {
                Text(l.unavailable)
                    .font(.caption)
                    .foregroundStyle(NVTheme.textSecondary)
            } else {
                controlView
                    .disabled(!viewModel.canEdit(descriptor.id))
                    .accessibilityLabel(l.settingTitle(descriptor))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(hovered ? Color.white.opacity(0.022) : Color.clear)
        .onHover { hovered = $0 }
    }

    @ViewBuilder
    private var controlView: some View {
        switch descriptor.kind {
        case .toggle:
            if descriptor.storage == .bootArg || descriptor.storage == .bootArgFlag {
                ProPillSelector(
                    options: [
                        ("__off__", l.t("Tắt", "Off")),
                        ("1", l.t("Bật", "On"))
                    ],
                    selection: Binding(
                        get: { currentValue == "1" ? "1" : "__off__" },
                        set: { viewModel.setValue($0 == "1" ? "1" : nil, for: descriptor.id) }
                    )
                )
            } else {
                ProPillSelector(
                    options: [
                        ("__default__", l.t("Mặc định", "Auto")),
                        ("0", l.t("Tắt", "Off")),
                        ("1", l.t("Bật", "On"))
                    ],
                    selection: Binding(
                        get: { currentValue ?? "__default__" },
                        set: { viewModel.setValue($0 == "__default__" ? nil : $0, for: descriptor.id) }
                    )
                )
            }

        case let .choice(options):
            if options.count <= 3 {
                let items: [(id: String, label: String)] = options.map { opt in
                    let short: String
                    if opt.value == "apps" { short = l.t("Ứng dụng", "Apps") }
                    else if opt.value == "0" && (descriptor.id == "shared-vram" || descriptor.id == "hazard" || descriptor.id == "pretranslate") { short = l.t("Tắt", "Off") }
                    else if opt.value == "1" && descriptor.id == "local-map-sysmem" { short = "RAM" }
                    else if opt.value == "0" && descriptor.id == "local-map-sysmem" { short = l.t("Tất cả", "All") }
                    else if opt.value == "1" && (descriptor.id == "shared-vram" || descriptor.id == "hazard" || descriptor.id == "pretranslate") { short = l.t("Tất cả", "All") }
                    else { short = l.optionLabel(descriptor, opt) }
                    return (opt.value, short)
                }
                ProPillSelector(
                    options: [("__default__", l.t("Mặc định", "Auto"))] + items,
                    selection: Binding(
                        get: { currentValue ?? "__default__" },
                        set: { viewModel.setValue($0 == "__default__" ? nil : $0, for: descriptor.id) }
                    )
                )
            } else {
                Picker("", selection: Binding(
                    get: { currentValue ?? "__default__" },
                    set: { viewModel.setValue($0 == "__default__" ? nil : $0, for: descriptor.id) }
                )) {
                    Text(l.t("Mặc định (\(l.defaultDesc(descriptor)))", "Default (\(l.defaultDesc(descriptor)))")).tag("__default__")
                    ForEach(options) { opt in
                        Text(l.optionLabel(descriptor, opt)).tag(opt.value)
                    }
                }
                .labelsHidden()
                .frame(width: 190)
            }

        case let .integer(minVal, maxVal, step, unit):
            HStack(spacing: 8) {
                if let str = currentValue, let num = Int(str) {
                    Stepper(
                        value: Binding(
                            get: { num },
                            set: { viewModel.setValue("\($0)", for: descriptor.id) }
                        ),
                        in: minVal...maxVal,
                        step: step
                    ) {
                        Text("\(num) \(l.settingUnit(unit))")
                            .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(NVTheme.textPrimary)
                            .frame(minWidth: 74, alignment: .trailing)
                    }
                    Button {
                        viewModel.setValue(nil, for: descriptor.id)
                    } label: {
                        Image(systemName: "arrow.uturn.backward.circle")
                            .foregroundStyle(NVTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help(l.t("Về mặc định", "Reset to default"))
                } else {
                    Text(viewModel.driver?.inherited[descriptor.id].map { l.reviewValue($0, for: descriptor) } ?? l.defaultDesc(descriptor))
                        .font(.system(size: 11.5))
                        .foregroundStyle(NVTheme.textTertiary)
                    Button {
                        if let inherited = viewModel.driver?.inherited[descriptor.id],
                           let number = Int(inherited), (minVal...maxVal).contains(number) {
                            viewModel.setValue(inherited, for: descriptor.id)
                            return
                        }
                        let initial: Int
                        switch descriptor.id {
                        case "shared-vram-budget": initial = 512
                        case "vram-headroom": initial = 768
                        case "ws-rt-gate": initial = 5120
                        case "startup-hz": initial = 144
                        case "queue-depth": initial = 8
                        case "shader-cache-mb": initial = 2048
                        case "wired-cap": initial = 8192
                        case "pipeline-threads": initial = 8
                        case "pretranslate-threads": initial = 4
                        default: initial = max(minVal, 1)
                        }
                        viewModel.setValue("\(initial)", for: descriptor.id)
                    } label: {
                        Text(l.t("Tùy chỉnh", "Custom"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(NVTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }

        case .fpsMap, .cardMap, .csvList:
            Text(currentValue ?? l.defaultDesc(descriptor))
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(NVTheme.textSecondary)
        }
    }
}

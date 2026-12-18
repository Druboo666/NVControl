import NVControlCore
import SwiftUI

struct DashboardView: View {
    @Bindable var viewModel: AppViewModel
    @State private var showDlssSetupPopover: Bool = false
    private var l: L10n { viewModel.l10n }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                gpuHeroCard
                gaugesRow
                liveChartAndMemoryRow
                PerformancePresetsView(viewModel: viewModel)
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, viewModel.hasPendingChanges ? 84 : 24)
        }
    }

    // MARK: - Clean Hero Card

    private var gpuHeroCard: some View {
        ProCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text(viewModel.gpuInfo.displayName)
                                .font(.system(size: 17, weight: .semibold, design: .rounded))
                                .foregroundStyle(NVTheme.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            DashboardHeroPStatePill(viewModel: viewModel)
                        }

                        DashboardHeroSummaryLine(viewModel: viewModel)
                    }

                    Spacer(minLength: 10)

                    DashboardHealthBadge(viewModel: viewModel)
                }

                HStack(spacing: 8) {
                    StatusPill(text: l.archLabel(viewModel.gpuInfo.architecture), tone: .neutral)

                    if let nvrm = viewModel.loadedKexts.first(where: { $0.bundleId == "com.nullmoth.NVRM" }) {
                        StatusPill(text: "NVRM v\(nvrm.version) · \(nvrm.uuid.prefix(8))", tone: .neutral)
                    }

                    if !viewModel.gpuInfo.hasTensorCores {
                        StatusPill(text: l.t("GTX · Không có Tensor/RT", "GTX · No Tensor/RT"), tone: .neutral)
                    } else if viewModel.gpuInfo.dlssInstalled {
                        let ver = viewModel.gpuInfo.dlssVersion.map { " \($0)" } ?? ""
                        StatusPill(text: "NGX DLSS 4\(ver)", tone: .positive, icon: "sparkles")
                    } else if viewModel.gpuInfo.metalDetected {
                        Button {
                            showDlssSetupPopover.toggle()
                        } label: {
                            StatusPill(
                                text: l.t("Chưa cài NGX DLSS · Xem cách bật", "NGX DLSS Not Installed · How to Enable"),
                                tone: .warning,
                                icon: "arrow.down.circle"
                            )
                        }
                        .buttonStyle(.plain)
                        .popover(isPresented: $showDlssSetupPopover, arrowEdge: .bottom) {
                            dlssSetupPopover
                        }
                    }

                    if viewModel.gpuInfo.supportsRaytracing {
                        StatusPill(text: l.t("Ray Tracing BVH", "BVH Ray Tracing"), tone: .neutral, icon: "rays")
                    }

                    Spacer(minLength: 4)
                }

                Rectangle().fill(NVTheme.hairline).frame(height: 1)

                HStack(spacing: 10) {
                    Text(l.t("Kiểm thử trực tiếp DLSS 4 & Ray Tracing:", "Live Hardware Verification:"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(NVTheme.textSecondary)
                        .lineLimit(1)

                    Spacer()

                    Button {
                        viewModel.openGPUDemo(mode: .dlssSplit)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 11, weight: .semibold))
                            Text(l.t("Test DLSS 4", "Test DLSS 4"))
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(NVTheme.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(NVTheme.accentSoft, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(NVTheme.accent.opacity(0.35), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)

                    Button {
                        viewModel.openGPUDemo(mode: .rtNative)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "rays")
                                .font(.system(size: 11, weight: .medium))
                            Text(l.t("Test Ray Tracing", "Test Ray Tracing"))
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(NVTheme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(NVTheme.hairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
                .disabled(!viewModel.gpuInfo.metalDetected)
            }
        }
    }

    private var smArchHint: String {
        switch viewModel.gpuInfo.architecture {
        case .turing: return "sm_75"
        case .ampere: return "sm_86"
        case .ada: return "sm_89"
        case .blackwell: return "sm_120"
        case .hopper: return "sm_90"
        case .unknown: return "sm_xx"
        }
    }

    private var dlssSetupPopover: some View {
        let cmd = "sudo ./install.sh --dlss=yes"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .foregroundStyle(NVTheme.accent)
                Text(l.t("Card có hỗ trợ DLSS 4 (Chưa cài gói NGX)", "GPU Supports DLSS 4 (NGX Runtime Not Installed)"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NVTheme.textPrimary)
            }

            Text(l.t(
                "GPU \(viewModel.gpuInfo.shortDisplayName) (\(smArchHint)) có đầy đủ nhân Tensor Core chạy DLSS 4. Khi cài driver mặc định bước tải ~750 MB NVIDIA NGX bị bỏ qua ([y/N]).",
                "\(viewModel.gpuInfo.shortDisplayName) (\(smArchHint)) has Tensor Cores and fully supports DLSS 4. The upstream driver installer skips the optional ~750 MB NVIDIA NGX download by default ([y/N])."
            ))
            .font(.system(size: 11.5))
            .foregroundStyle(NVTheme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)

            Text(l.t(
                "Mở Terminal trong thư mục bộ cài driver (pkgroot) rồi chạy:",
                "Run this in Terminal inside your extracted driver installer folder (pkgroot):"
            ))
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(NVTheme.textPrimary)

            HStack(spacing: 8) {
                Text(cmd)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(NVTheme.accent)
                    .textSelection(.enabled)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(cmd, forType: .string)
                    showDlssSetupPopover = false
                    viewModel.showToast(
                        l.t("Đã sao chép lệnh cài DLSS 4: \(cmd)", "Copied DLSS 4 install command: \(cmd)"),
                        isError: false
                    )
                } label: {
                    Text(l.t("Sao chép", "Copy"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(NVTheme.accent, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(8)
            .background(NVTheme.canvasBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))

            Text(l.t(
                "Lưu ý: Game Windows qua Wine/CrossOver dùng mục riêng (nvk-runtime install-dlss). Thư mục /Library/NullMoth/dlss dùng cho MetalFX DLSS gốc trên macOS.",
                "Note: Wine/CrossOver games use nvk-runtime install-dlss separately. /Library/NullMoth/dlss enables native macOS MetalFX DLSS 4."
            ))
            .font(.system(size: 10.5))
            .foregroundStyle(NVTheme.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 400)
        .background(NVTheme.surface)
    }

    private func heroSpec(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(NVTheme.textSecondary)
            .lineLimit(1)
    }

    // MARK: - 3 Clean Monochrome + Status Gauges

    private var gaugesRow: some View {
        ProCard(padding: 18) {
            HStack(spacing: 12) {
                let temp = viewModel.smi.temperatureC ?? 0
                let tempTint: Color = temp >= 88 ? NVTheme.danger : (temp >= 78 ? NVTheme.warning : NVTheme.accent)
                let tempSub = viewModel.smi.fanRPM.map {
                    $0 > 0 ? l.t("Quạt \($0) RPM", "Fan \($0) RPM") : l.t("Quạt 0 RPM / EC", "Fan 0 RPM / EC")
                } ?? (viewModel.smi.source == .iokit
                    ? l.t("Cảm biến IOKit", "IOKit Thermal")
                    : l.t("Cảm biến RUSD", "RUSD Thermal"))
                RadialGaugeView(
                    title: l.t("Nhiệt độ GPU", "GPU Temperature"),
                    valueText: viewModel.smi.temperatureC.map { String(format: "%.0f°", $0) } ?? "—",
                    unitText: "°C",
                    subText: viewModel.smi.temperatureC == nil ? "—" : tempSub,
                    progress: min(max((temp - 20) / 75.0, 0), 1),
                    tint: tempTint
                )

                verticalDivider

                let power = viewModel.smi.powerW ?? 0
                let limit = viewModel.smi.powerLimitEnforcedW ?? 0
                RadialGaugeView(
                    title: l.t("Công suất điện", "Power Draw"),
                    valueText: viewModel.smi.powerW.map { String(format: "%.1f", $0) } ?? "—",
                    unitText: viewModel.smi.powerLimitEnforcedW.map { String(format: "/ %.0f W", $0) } ?? "W",
                    subText: viewModel.smi.pstate.map { l.t("Trạng thái \($0)", "P-State \($0)") } ?? l.t("Điện năng tức thời", "Instant Power"),
                    subTextHelp: viewModel.smi.pstate.map(l.pstateHelp),
                    progress: limit > 0 ? min(max(power / limit, 0), 1) : 0,
                    tint: Color.white.opacity(0.75)
                )

                verticalDivider

                let util = Double(viewModel.smi.gpuUtilPct ?? 0)
                let utilSub: String = {
                    let memory = viewModel.smi.memoryUtilPct.map { l.t("Bộ nhớ \($0)%", "Mem \($0)%") }
                    if let clk = viewModel.smi.graphicsClockMHz {
                        return "\(clk) MHz" + (memory.map { " · \($0)" } ?? "")
                    }
                    if let memory { return memory }
                    return l.t("Mức sử dụng", "Utilization")
                }()
                RadialGaugeView(
                    title: l.t("Tải nhân GPU", "GPU Core Load"),
                    valueText: viewModel.smi.gpuUtilPct.map { "\($0)" } ?? "—",
                    unitText: "%",
                    subText: utilSub,
                    progress: min(max(util / 100.0, 0), 1),
                    tint: NVTheme.accent
                )

                verticalDivider

                VStack(alignment: .leading, spacing: 9) {
                    Text(l.t("Xung nhịp & Bộ mã hóa", "Clocks & Engines"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(NVTheme.textSecondary)

                    compactKV(l.t("Nhân đồ họa", "Graphics"), viewModel.smi.graphicsClockMHz.map { "\($0) MHz" } ?? "—")
                    compactKV(l.t("Bộ nhớ VRAM", "Memory"), viewModel.smi.memoryClockMHz.map { "\($0) MHz" } ?? "—")
                    let mediaText: String = {
                        if viewModel.smi.nvencUtilPct == nil && viewModel.smi.nvdecUtilPct == nil {
                            return "—"
                        }
                        let enc = viewModel.smi.nvencUtilPct.map { "\($0)%" } ?? "—"
                        let dec = viewModel.smi.nvdecUtilPct.map { "\($0)%" } ?? "—"
                        return "\(enc) / \(dec)"
                    }()
                    compactKV("NVENC / NVDEC", mediaText)

                    HStack(spacing: 4) {
                        let reasons = viewModel.smi.decodedThrottleReasons
                        if reasons.isEmpty {
                            let statusLabel: String = {
                                switch viewModel.smi.source {
                                case .rusd: return viewModel.smi.throttleMask == 0 ? l.t("Không nghẽn", "No Throttle") : "—"
                                case .iokit: return l.t("Cảm biến IOKit", "IOKit Live")
                                case .none: return "—"
                                }
                            }()
                            StatusPill(text: statusLabel, tone: .neutral)
                        } else {
                            ForEach(reasons.prefix(2)) { r in
                                StatusPill(text: r.label, tone: r.isWarning ? .warning : .neutral)
                            }
                        }
                    }
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 8)
            }
        }
    }

    private var verticalDivider: some View {
        Rectangle()
            .fill(NVTheme.hairline)
            .frame(width: 1, height: 102)
    }

    private func compactKV(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(NVTheme.textSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 11.5, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(NVTheme.textPrimary)
        }
    }

    // MARK: - Chart & Memory Health

    private var liveChartAndMemoryRow: some View {
        HStack(alignment: .top, spacing: 14) {
            ProCard(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                        Text(l.t("Biểu đồ GPU", "Telemetry"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(NVTheme.textPrimary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 4)
                        ProPillSelector(
                            options: [
                                ("temp", l.t("Nhiệt", "Temp")),
                                ("power", l.t("Điện", "Power")),
                                ("util", "GPU %"),
                                ("wired", l.t("RAM Wired", "Wired"))
                            ],
                            selection: Binding(
                                get: { viewModel.selectedChart.rawValue },
                                set: { viewModel.selectedChart = ChartMetric(rawValue: $0) ?? .temp }
                            )
                        )
                    }

                    switch viewModel.selectedChart {
                    case .temp:
                        SmoothAreaChart(values: viewModel.history.map(\.tempC), minVal: 25, maxVal: 95, tint: NVTheme.accent, unit: "°C")
                    case .power:
                        SmoothAreaChart(values: viewModel.history.map(\.powerW), minVal: 0, maxVal: max(viewModel.smi.powerLimitEnforcedW ?? 110, 40), tint: Color.white.opacity(0.75), unit: "W")
                    case .util:
                        SmoothAreaChart(values: viewModel.history.map(\.gpuUtilPct), minVal: 0, maxVal: 100, tint: NVTheme.accent, unit: "%")
                    case .wired:
                        SmoothAreaChart(values: viewModel.history.map(\.wiredMiB), minVal: 0, maxVal: max(viewModel.kernel.capWiredMiB, 1024), tint: Color.white.opacity(0.75), unit: "MiB")
                    }
                }
            }
            .frame(maxWidth: .infinity)

            ProCard(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(l.t("Bộ nhớ & Sức khỏe Kernel", "Memory & Kernel Health"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(NVTheme.textPrimary)

                    // The counter covers only NVRMFB's BAR1 mappings, so its limit is the budget, not the card's VRAM.
                    let vramCap = viewModel.kernel.vramBudgetMiB
                    CapacityMeterBar(
                        title: l.t("VRAM đã ánh xạ (NVRMFB)", "Mapped VRAM (NVRMFB)"),
                        valueLabel: !viewModel.kernel.hasVRAMReading ? "—" : vramCap > 0
                            ? String(format: "%.0f / %.0f MiB", viewModel.kernel.vramMappedMiB, vramCap)
                            : String(format: "%.0f MiB", viewModel.kernel.vramMappedMiB),
                        fraction: vramCap > 0 ? viewModel.kernel.vramMappedMiB / vramCap : 0,
                        peakFraction: nil,
                        tint: Color.white.opacity(0.65)
                    )
                    .help(l.t("VRAM mà trình điều khiển màn hình đã ánh xạ qua BAR1 cho cửa sổ và màn hình nền, so với giới hạn của trình điều khiển. Không phải tổng VRAM đang dùng của card.",
                              "VRAM the display driver has mapped through BAR1 for windows and the desktop, against the driver's limit. Not the card's total VRAM use."))

                    let wiredCap = viewModel.kernel.capWiredMiB
                    CapacityMeterBar(
                        title: l.t("RAM Wired của NVRM (vạch trắng = đỉnh)", "NVRM Wired RAM (white = peak)"),
                        valueLabel: !viewModel.kernel.hasWiredReading ? "—" : wiredCap > 0
                            ? String(format: "%.0f / %.0f MiB", viewModel.kernel.wiredMiB, wiredCap)
                            : String(format: "%.0f MiB", viewModel.kernel.wiredMiB),
                        fraction: wiredCap > 0 ? viewModel.kernel.wiredMiB / wiredCap : 0,
                        peakFraction: wiredCap > 0 && viewModel.kernel.hasWiredReading ? viewModel.kernel.peakWiredMiB / wiredCap : nil,
                        tint: NVTheme.accent
                    )

                    Rectangle().fill(NVTheme.hairline).frame(height: 1)

                    HStack(spacing: 8) {
                        healthBadge(
                            title: l.t("Độ trễ Flip TB", "Avg Flip"),
                            value: viewModel.kernel.flipCount > 0 ? String(format: "%.0f µs", viewModel.kernel.avgFlipUs) : "—",
                            warning: viewModel.kernel.avgFlipUs >= 2000
                        )
                        healthBadge(
                            title: l.t("GPU Timeouts", "Timeouts"),
                            value: viewModel.kernel.hasHealthReadings ? "\(viewModel.kernel.surfaceGpuTimeouts)" : "—",
                            warning: viewModel.kernel.surfaceGpuTimeouts > 0
                        )
                        healthBadge(
                            title: "Swap",
                            value: viewModel.kernel.hasSwapReading ? String(format: "%.0f M", viewModel.kernel.swapUsedMB) : "—",
                            warning: viewModel.kernel.swapUsedMB >= 128
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func healthBadge(title: String, value: String, warning: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(NVTheme.textTertiary)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(warning ? NVTheme.warning : NVTheme.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(NVTheme.canvasBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
    }
}

struct PerformancePresetsView: View {
    @Bindable var viewModel: AppViewModel
    private var l: L10n { viewModel.l10n }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if viewModel.driver == nil {
                ProgressView().controlSize(.small)
            } else if viewModel.driver?.conf == nil || viewModel.driver?.supportedIDs.isEmpty == true {
                Text(l.unavailable).foregroundStyle(NVTheme.warning)
            }
            Text(l.t("Chọn cấu hình rồi bấm Xem & Áp dụng để lưu. Bấm lại cấu hình đã chọn để về mặc định.",
                     "Choose a preset, then Review & Apply to save. Click the selected preset again to restore defaults."))
                .font(.callout)
                .foregroundStyle(NVTheme.textSecondary)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(viewModel.presets) { preset in
                    let active = viewModel.matchesPreset(preset)
                    let staged = active && preset.values.keys.contains { viewModel.savedValues[$0] != viewModel.value(for: $0) }
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            viewModel.applyPreset(preset)
                        }
                    } label: {
                        ProCard(padding: 14, isHighlighted: active) {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: preset.icon)
                                    .font(.system(size: 14.5, weight: .medium))
                                    .foregroundStyle(active ? NVTheme.accent : NVTheme.textSecondary)
                                    .frame(width: 32, height: 32)
                                    .background(
                                        active ? NVTheme.accentSoft : NVTheme.surfaceElevated,
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    )
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(l.presetName(preset))
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(NVTheme.textPrimary)
                                        Spacer()
                                        if active {
                                            StatusPill(
                                                text: staged ? l.t("Chưa lưu", "Unsaved") : l.t("Đã lưu", "Saved"),
                                                tone: staged ? .warning : .positive
                                            )
                                        }
                                    }
                                    Text(l.presetSubtitle(preset))
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(NVTheme.textSecondary)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
                            .contentShape(Rectangle())
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .disabled(!viewModel.canSelect(preset) || (active && preset.id == "safe-stock"))
                    .help(viewModel.canSelect(preset) ? l.presetSubtitle(preset) : l.unavailable)
                }
            }
        }
    }
}

private struct DashboardHeroPStatePill: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        if let ps = viewModel.smi.pstate {
            StatusPill(text: ps, tone: .neutral)
                .help(viewModel.l10n.pstateHelp(ps))
        }
    }
}

private struct DashboardHeroSummaryLine: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        let l = viewModel.l10n
        let details: String = {
            var parts: [String] = []
            if let chip = viewModel.gpuInfo.chipCodename {
                parts.append(chip)
            }
            // Physical VRAM and Metal's per-app working set are different numbers: label each.
            if viewModel.gpuInfo.totalVramMB > 0 {
                parts.append("\(viewModel.gpuInfo.totalVramMB) MB VRAM")
            }
            if viewModel.gpuInfo.recommendedVramMB > 0 {
                parts.append("Metal \(viewModel.gpuInfo.recommendedVramMB) MB")
            }
            if let limit = viewModel.smi.powerLimitEnforcedW {
                parts.append(String(format: "%.0f W TGP", limit))
            }
            if viewModel.kernel.tgpPresent {
                parts.append(
                    viewModel.kernel.tgpStateOn
                        ? l.t("TGP Boost Bật (\(viewModel.kernel.tgpOnAC ? "Nguồn AC" : "Pin"))",
                              "TGP Boost On (\(viewModel.kernel.tgpOnAC ? "AC" : "Battery"))")
                        : l.t("TGP Chờ", "TGP Idle")
                )
            }
            return parts.joined(separator: "  ·  ")
        }()

        let bar = viewModel.gpuInfo.bar1
        let summary = l.bar1Summary(bar)
        let barText = Text(summary).foregroundStyle(bar.runtimeState == .active ? NVTheme.accent : NVTheme.textSecondary)
        let metalHelp = l.t("Metal = recommendedMaxWorkingSetSize: mức bộ nhớ Metal khuyến nghị cho một ứng dụng, không phải tổng VRAM",
                            "Metal = recommendedMaxWorkingSetSize: the memory Metal recommends one app stay within, not the card's total VRAM")
        let barHelp = bar.maximumLabel.map { l.t("BAR1 tối đa \($0)", "Maximum BAR1 window \($0)") }

        let showMapping = viewModel.gpuInfo.nvrmRegistryID != nil || !summary.isEmpty
            || bar.addressLabel != nil || bar.above4G != nil
        VStack(alignment: .leading, spacing: 3) {
            if !details.isEmpty {
                Text(details)
            }
            if showMapping {
                let mapping = Text(l.bar1Mapping(bar)).monospacedDigit()
                ViewThatFits(in: .horizontal) {
                    if !summary.isEmpty {
                        Text("\(barText)  ·  \(mapping)").fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        if !summary.isEmpty { barText }
                        mapping
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .font(.system(size: 11.5))
        .foregroundStyle(NVTheme.textSecondary)
        .help([metalHelp, barHelp, showMapping ? l.bar1MappingHelp : nil].compactMap { $0 }.joined(separator: "\n"))
    }
}

private struct DashboardHealthBadge: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        let l = viewModel.l10n
        let timeouts = viewModel.kernel.surfaceGpuTimeouts
        let waits = max(viewModel.kernel.surfaceGpuWaits, 1)
        let timeoutRatePct = Double(timeouts) / Double(waits) * 100.0
        let refused = viewModel.kernel.refusedWiredAllocs
        let healthy = refused == 0 && (timeouts < 20 || timeoutRatePct < 0.05)
        let healthTooltip = l.t(
            "Surface GPU Timeouts: \(timeouts) / \(viewModel.kernel.surfaceGpuWaits) lượt chờ (\(String(format: "%.4f", timeoutRatePct))%) · Từ chối Wired RAM: \(refused)",
            "Surface GPU Timeouts: \(timeouts) / \(viewModel.kernel.surfaceGpuWaits) waits (\(String(format: "%.4f", timeoutRatePct))%) · Refused Wired RAM: \(refused)"
        )
        let telemetryLabel: String = {
            switch viewModel.smi.source {
            case .rusd:
                return l.t("Cảm biến RUSD đang chạy", "Live RUSD Telemetry")
            case .iokit:
                return l.t("Cảm biến IOKit NVAccel", "Live IOKit Telemetry")
            case .none:
                return viewModel.smiPath == nil
                    ? l.t("Chế độ kernel sysctl", "Kernel sysctl mode")
                    : l.t("Đang đồng bộ cảm biến…", "Syncing telemetry…")
            }
        }()

        VStack(alignment: .trailing, spacing: 5) {
            if viewModel.kernel.hasHealthReadings {
                StatusPill(
                    text: healthy ? l.t("Driver ổn định", "Driver Healthy") : l.t("Cần kiểm tra", "Check Health"),
                    tone: healthy ? .positive : .warning,
                    icon: healthy ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                )
                .help(healthTooltip)
            }
            if viewModel.kernel.hasWiredReading || viewModel.smi.available || viewModel.smiPath != nil {
                Text(telemetryLabel)
                    .font(.system(size: 10.5))
                    .foregroundStyle(NVTheme.textTertiary)
                    .lineLimit(1)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

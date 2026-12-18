import AppKit
import NVControlCore
import SwiftUI

struct MenuBarPopoverView: View {
    @Bindable var viewModel: AppViewModel
    let onAction: (String) -> Void
    private let gameModeActive = FileManager.default.fileExists(atPath: NullMothGameModeStatus.activeMarkerPath)
    @State private var copied = false

    private var l: L10n { viewModel.l10n }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(viewModel.gpuInfo.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NVTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(viewModel.gpuInfo.displayName)
                    Text(l.archLabel(viewModel.gpuInfo.architecture))
                        .font(.system(size: 10.5))
                        .foregroundStyle(NVTheme.textSecondary)
                }
                Spacer()
                if gameModeActive {
                    Image(systemName: "gamecontroller.fill").foregroundStyle(NVTheme.accent)
                        .help(l.t("NullMoth Game Mode: Đang hoạt động", "NullMoth Game Mode: Active"))
                }
                Group {
                    if let state = viewModel.smi.pstate {
                        StatusPill(text: state, tone: .neutral).help(l.pstateHelp(state))
                    } else {
                        StatusPill(text: "—", tone: .neutral)
                    }
                }
                .frame(minWidth: 38)
                Button {
                    let lines = [viewModel.gpuInfo.displayName, "\(coreTitle)  \(temperatureText)",
                                 loadText, loadSubtitle, instantPower] + rows.map { "\($0.title)  \($0.value)" }
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").frame(width: 22, height: 24)
                }
                .help(l.t("Sao chép số đo", "Copy readings"))
                .accessibilityLabel(l.t("Sao chép số đo", "Copy readings"))
                .buttonStyle(.plain)
                .foregroundStyle(copied ? NVTheme.accent : NVTheme.textSecondary)
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            }

            HStack(spacing: 10) {
                let temp = viewModel.smi.temperatureC ?? 0
                let tempTint: Color = temp >= 88 ? NVTheme.danger : (temp >= 78 ? NVTheme.warning : NVTheme.accent)
                RadialGaugeView(
                    title: coreTitle,
                    valueText: viewModel.smi.temperatureC.map { degrees($0) + "°" } ?? "—",
                    unitText: temperatureUnit.symbol,
                    subText: instantPower,
                    progress: min(max((temp - 20) / 75.0, 0), 1),
                    tint: tempTint,
                    size: 84
                )
                .minimumScaleFactor(0.8)

                Rectangle().fill(NVTheme.hairline).frame(width: 1, height: 80)

                let util = Double(viewModel.smi.gpuUtilPct ?? 0)
                RadialGaugeView(
                    title: l.t("Tải GPU", "GPU Load"),
                    valueText: viewModel.smi.gpuUtilPct.map { "\($0)" } ?? "—",
                    unitText: "%",
                    subText: loadSubtitle,
                    progress: min(max(util / 100.0, 0), 1),
                    tint: Color.white.opacity(0.75),
                    size: 84
                )
                .minimumScaleFactor(0.8)
            }
            .padding(.vertical, 8)
            .background(NVTheme.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))

            VStack(spacing: 8) {
                ForEach(rows) { row in
                    HStack(spacing: 8) {
                        Image(systemName: row.symbol)
                            .foregroundStyle(NVTheme.textTertiary)
                            .frame(width: 14)
                            .accessibilityHidden(true)
                        Text(row.title).foregroundStyle(NVTheme.textSecondary)
                        Spacer(minLength: 0)
                        Text(row.value)
                            .fontWeight(.medium)
                            .monospacedDigit()
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(row.tint)
                    }
                    .font(.system(size: 11))
                    .accessibilityElement(children: .combine)
                }
                if !rows.isEmpty { Rectangle().fill(NVTheme.hairline).frame(height: 1) }
                let wiredCap = viewModel.kernel.capWiredMiB
                let wired = viewModel.kernel.wiredMiB
                let hasLimit = wiredCap > 0 && viewModel.kernel.hasWiredReading
                CapacityMeterBar(
                    title: l.t("RAM Wired NVRM", "NVRM Wired RAM"),
                    valueLabel: hasLimit ? String(format: "%.0f / %.0f MiB", wired, wiredCap)
                        : viewModel.kernel.hasWiredReading ? String(format: "%.0f MiB", wired) : "—",
                    fraction: hasLimit ? wired / wiredCap : 0,
                    peakFraction: hasLimit ? viewModel.kernel.peakWiredMiB / wiredCap : nil,
                    tint: NVTheme.accent
                )
                HStack {
                    Text(l.t("Swap hệ thống", "System Swap"))
                        .font(.system(size: 11))
                        .foregroundStyle(NVTheme.textSecondary)
                    Spacer()
                    Text(viewModel.kernel.hasSwapReading ? String(format: "%.1f MiB", viewModel.kernel.swapUsedMB) : "—")
                        .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(viewModel.kernel.swapUsedMB >= 128 ? NVTheme.warning : NVTheme.textSecondary)
                }
            }
            .padding(11)
            .background(NVTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))

            VStack(alignment: .leading, spacing: 6) {
                Text(l.t("Cấu hình nhanh", "Quick Presets"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(NVTheme.textSecondary)
                HStack(spacing: 6) {
                    ForEach(viewModel.presets.prefix(3)) { preset in
                        let active = viewModel.matchesPreset(preset)
                        Button {
                            onAction(preset.id)
                        } label: {
                            Text(shortPresetLabel(preset))
                                .font(.system(size: 11, weight: active ? .semibold : .regular))
                                .foregroundStyle(active ? NVTheme.textPrimary : NVTheme.textSecondary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(active ? NVTheme.controlActive : NVTheme.surface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(active ? NVTheme.accent.opacity(0.6) : NVTheme.hairline, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.driver != nil && !viewModel.canSelect(preset))
                        .help(l.t("Xem lại thay đổi trước khi áp dụng", "Review changes before applying"))
                    }
                }
            }

            HStack(spacing: 6) {
                testButton("dlss", title: l.t("Thử DLSS 4", "Test DLSS 4"), icon: "sparkles")
                testButton("rt", title: l.t("Thử dò tia", "Test Ray Tracing"), icon: "rays")
            }

            Rectangle().fill(NVTheme.hairline).frame(height: 1)

            HStack {
                Button(action: { onAction("open") }) {
                    Text(l.t("Mở bảng điều khiển…", "Open NVControl…"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.black.opacity(0.85))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(NVTheme.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .keyboardShortcut("o", modifiers: .command)
                Spacer()
                if viewModel.menuSensors.usesSMC {
                    Text("+ SMC").font(.caption2).foregroundStyle(NVTheme.textSecondary)
                }
                Button(l.t("Thoát", "Quit")) { onAction("quit") }
                    .keyboardShortcut("q", modifiers: .command)
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(NVTheme.textSecondary)
            }
        }
        .padding(14)
        .frame(width: MenuPanel.width)
        .background(NVTheme.canvasBg)
        .preferredColorScheme(.dark)
    }

    private func testButton(_ action: String, title: String, icon: String) -> some View {
        Button { onAction(action) } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(action == "dlss" ? NVTheme.accent : NVTheme.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(NVTheme.surface, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(NVTheme.hairline))
        }
        .buttonStyle(.plain)
        .help(title)
    }

    private var temperatureUnit: UnitTemperature { UnitTemperature(forLocale: .autoupdatingCurrent) }
    private var coreTitle: String { l.t("Nhiệt độ lõi", "Core temperature") }
    private var instantPower: String { l.t("Công suất tức thời", "Instant Power") + "  " + powerText }
    private func degrees(_ value: Double) -> String {
        let reading = Measurement(value: value, unit: UnitTemperature.celsius).converted(to: temperatureUnit)
        return String(format: "%.0f", reading.value)
    }
    private var temperatureText: String {
        viewModel.smi.temperatureC.map { degrees($0) + " " + temperatureUnit.symbol } ?? "—"
    }
    private var powerText: String { viewModel.smi.powerW.map { String(format: "%.1f W", $0) } ?? "—" }
    private var loadText: String { viewModel.smi.gpuUtilPct.map { "GPU \($0)%" } ?? "GPU —" }
    private var loadSubtitle: String {
        if let mhz = viewModel.smi.graphicsClockMHz {
            return l.t("Xung lõi", "Core clock") + "  \(mhz) MHz"
        }
        return viewModel.smi.memoryUtilPct.map { l.t("Bộ nhớ \($0)%", "Mem \($0)%") } ?? "—"
    }

    private struct Row: Identifiable {
        let title: String
        let symbol: String
        let value: String
        var tint = NVTheme.textPrimary
        var id: String { symbol }
    }

    private var rows: [Row] {
        let sensors = viewModel.menuSensors
        let smi = viewModel.smi
        let vram = sensors.usedMiB.flatMap { used in
            sensors.totalMiB.map { "\(used) / \($0) MiB" }
        }
        let clock = smi.memoryClockMHz.map { "\($0) MHz" }
        let temp = sensors.memoryTemperature.map { degrees(Double($0)) + " " + temperatureUnit.symbol }
        var limit = "—"
        if let cap = smi.powerLimitEnforcedW, cap > 0 {
            limit = String(format: "%.0f W", cap)
            if let requested = smi.powerLimitRequestedW, requested > cap {
                limit += String(format: " ← %.0f W", requested)
            }
        }
        let fans = sensors.fanReadings
        let rpm = fans.map { fan in
            let prefix = fans.count > 1 || fan.id > 0 ? "#\(fan.id + 1) " : ""
            let stopped = fan.rpm == 0 && !sensors.fans.isEmpty
            return prefix + (stopped ? l.t("Dừng", "Stopped") : "\(fan.rpm) RPM")
        }.joined(separator: "  ·  ")
        func pct(_ value: Int?) -> String { value.map { "\($0)%" } ?? "—" }
        let watts = sensors.averagePowerW.map { String(format: "%.1f W", $0) }
        // Keep the rows in the same slots even when a sensor misses an update.
        return [
            Row(title: l.t("VRAM đang dùng", "VRAM in use"), symbol: "memorychip", value: vram ?? "—"),
            Row(title: l.t("Nhiệt độ VRAM", "VRAM temperature"), symbol: "thermometer.medium",
                value: temp ?? l.t("Không có dữ liệu", "Not reported"),
                tint: temp == nil ? NVTheme.textSecondary : NVTheme.textPrimary),
            Row(title: l.t("Xung bộ nhớ", "Memory clock"), symbol: "waveform.path.ecg", value: clock ?? "—"),
            Row(title: l.t("Giới hạn công suất", "Power limit"), symbol: "bolt", value: limit),
            Row(title: l.t("Công suất trung bình", "Average GPU power"), symbol: "bolt.circle", value: watts ?? "—"),
            Row(title: l.t("Quạt GPU", "GPU fans"), symbol: "fan", value: rpm.isEmpty ? "—" : rpm),
            Row(title: "PCIe", symbol: "point.3.connected.trianglepath.dotted", value: sensors.link ?? "—"),
            Row(title: "NVENC / NVDEC", symbol: "film", value: "\(pct(smi.nvencUtilPct)) / \(pct(smi.nvdecUtilPct))")
        ]
    }

    private func shortPresetLabel(_ preset: PerformancePreset) -> String {
        switch preset.id {
        case "balanced-apps": return l.t("Cân bằng", "Balanced")
        case "max-gaming": return l.t("Chơi game", "Gaming")
        case "low-latency": return l.t("Độ trễ thấp", "Low Lag")
        default: return l.presetName(preset)
        }
    }
}

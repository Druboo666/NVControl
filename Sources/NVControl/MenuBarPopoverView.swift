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
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(viewModel.gpuInfo.displayName)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(NVTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(viewModel.gpuInfo.displayName)
                    Text(l.archLabel(viewModel.gpuInfo.architecture)
                         + (viewModel.menuSensors.usesSMC ? " · SMCNvidiaGPU" : ""))
                        .font(.system(size: 10.5))
                        .foregroundStyle(NVTheme.textSecondary)
                }
                Spacer(minLength: 2)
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
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(width: 26, height: 24)
                }
                .help(l.t("Sao chép số đo", "Copy readings"))
                .accessibilityLabel(l.t("Sao chép số đo", "Copy readings"))
                .buttonStyle(PanelActionStyle(selected: copied))
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            }

            HStack(spacing: 4) {
                let temp = viewModel.smi.temperatureC ?? 0
                let tempTint: Color = temp >= 88 ? NVTheme.danger : (temp >= 78 ? NVTheme.warning : NVTheme.accent)
                RadialGaugeView(
                    title: coreTitle,
                    valueText: viewModel.smi.temperatureC.map { degrees($0) + "°" } ?? "—",
                    unitText: temperatureUnit.symbol,
                    subText: instantPower,
                    progress: min(max((temp - 20) / 75.0, 0), 1),
                    tint: tempTint,
                    size: 74
                )
                .minimumScaleFactor(0.8)

                Rectangle().fill(NVTheme.hairline).frame(width: 1, height: 72)

                let util = Double(viewModel.smi.gpuUtilPct ?? 0)
                RadialGaugeView(
                    title: l.t("Tải GPU", "GPU Load"),
                    valueText: viewModel.smi.gpuUtilPct.map { "\($0)" } ?? "—",
                    unitText: "%",
                    subText: loadSubtitle,
                    progress: min(max(util / 100.0, 0), 1),
                    tint: Color.white.opacity(0.75),
                    size: 74
                )
                .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            .panelSurface()

            VStack(spacing: 5) {
                ForEach(rows) { row in
                    if row.startsGroup { Divider().padding(.vertical, 2) }
                    HStack(spacing: 8) {
                        Image(systemName: row.symbol)
                            .foregroundStyle(NVTheme.textSecondary)
                            .frame(width: 14)
                            .accessibilityHidden(true)
                        Text(row.title).foregroundStyle(Color.white.opacity(0.68))
                        Spacer(minLength: 0)
                        Text(row.value)
                            .fontWeight(.medium)
                            .monospacedDigit()
                            .minimumScaleFactor(0.9)
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(row.tint)
                    }
                    .font(.system(size: 11.5))
                    .frame(minHeight: 15)
                    .accessibilityElement(children: .combine)
                }
                Divider().padding(.vertical, 2)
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
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .panelSurface()

            VRRControl(l: l, compact: true)

            VStack(alignment: .leading, spacing: 6) {
                Label(l.t("Cấu hình nhanh", "Quick Presets"), systemImage: "slider.horizontal.3")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(NVTheme.textSecondary)
                    .padding(.leading, 3)
                HStack(spacing: 3) {
                    ForEach(viewModel.presets.prefix(3)) { preset in
                        let active = viewModel.matchesPreset(preset)
                        Button {
                            onAction(preset.id)
                        } label: {
                            Label(shortPresetLabel(preset), systemImage: preset.icon)
                                .font(.system(size: 11, weight: active ? .semibold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity, minHeight: 24)
                        }
                        .buttonStyle(PanelActionStyle(selected: active, grouped: true))
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .disabled(viewModel.driver != nil && !viewModel.canSelect(preset))
                        .help(l.t("Xem lại thay đổi trước khi áp dụng", "Review changes before applying"))
                    }
                }
                .padding(3)
                .panelSurface()
            }

            HStack(spacing: 6) {
                testButton("dlss", title: l.t("Thử DLSS 4", "Test DLSS 4"), icon: "sparkles")
                testButton("rt", title: l.t("Thử dò tia", "Test Ray Tracing"), icon: "rays")
            }

            Rectangle().fill(NVTheme.hairline).frame(height: 1)

            HStack(spacing: 8) {
                Button(action: { onAction("open") }) {
                    Label(l.t("Mở bảng điều khiển…", "Open NVControl…"), systemImage: "macwindow")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                }
                .buttonStyle(PanelActionStyle(selected: true))
                .keyboardShortcut("o", modifiers: .command)
                Spacer()
                Button { onAction("quit") } label: {
                    Label(l.t("Thoát", "Quit"), systemImage: "power")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                }
                .keyboardShortcut("q", modifiers: .command)
                .buttonStyle(PanelActionStyle(grouped: true))
            }
        }
        .padding(12)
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
                .frame(maxWidth: .infinity, minHeight: 26)
        }
        .buttonStyle(PanelActionStyle())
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
        var startsGroup = false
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
        let allStopped = fans.count > 1 && !sensors.fans.isEmpty && fans.allSatisfy { $0.rpm == 0 }
        let rpm = allStopped ? "\(fans.count) × " + l.t("Dừng", "Stopped")
            : fans.count > 2 ? fans.map { String($0.rpm) }.joined(separator: " · ") + " RPM" : fans.map { fan in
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
            Row(title: l.t("Giới hạn công suất", "Power limit"), symbol: "bolt", value: limit, startsGroup: true),
            Row(title: l.t("Công suất trung bình", "Average GPU power"), symbol: "bolt.circle", value: watts ?? "—"),
            Row(title: l.t("Quạt GPU", "GPU fans"), symbol: "fan", value: rpm.isEmpty ? "—" : rpm),
            Row(title: "PCIe", symbol: "point.3.connected.trianglepath.dotted", value: sensors.link ?? "—", startsGroup: true),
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

extension View {
    func panelSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return background(NVTheme.surface, in: shape)
            .overlay(shape.strokeBorder(NVTheme.hairline))
    }
}

private struct PanelActionStyle: ButtonStyle {
    var selected = false
    var grouped = false
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        let active = hovered && enabled
        let fill = selected ? NVTheme.accentSoft : (grouped ? Color.clear : NVTheme.surface)
        configuration.label
            .foregroundStyle(selected ? NVTheme.accent : active ? NVTheme.textPrimary : Color.white.opacity(0.72))
            .background(fill, in: shape)
            .background(Color.white.opacity(configuration.isPressed ? 0.14 : active ? 0.07 : 0), in: shape)
            .overlay(shape.strokeBorder(grouped ? Color.clear : NVTheme.hairline))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.45)
            .onHover { hovered = $0 }
    }
}

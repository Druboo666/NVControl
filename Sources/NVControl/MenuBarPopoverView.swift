import AppKit
import NVControlCore
import SwiftUI

struct MenuBarPopoverView: View {
    @Bindable var viewModel: AppViewModel
    let onOpenMain: () -> Void
    let onQuit: () -> Void

    private var l: L10n { viewModel.l10n }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(viewModel.gpuInfo.shortDisplayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NVTheme.textPrimary)
                        .lineLimit(1)
                    Text(l.archLabel(viewModel.gpuInfo.architecture))
                        .font(.system(size: 10.5))
                        .foregroundStyle(NVTheme.textSecondary)
                }
                Spacer()
                if let ps = viewModel.smi.pstate {
                    StatusPill(text: ps, tone: .neutral)
                }
            }

            HStack(spacing: 10) {
                let temp = viewModel.smi.temperatureC ?? 0
                let tempTint: Color = temp >= 88 ? NVTheme.danger : (temp >= 78 ? NVTheme.warning : NVTheme.accent)
                RadialGaugeView(
                    title: l.t("Nhiệt độ", "Temp"),
                    valueText: viewModel.smi.temperatureC.map { String(format: "%.0f°", $0) } ?? "—",
                    unitText: "°C",
                    subText: viewModel.smi.powerW.map { String(format: "%.1f W", $0) }
                        ?? (viewModel.smi.source == .iokit ? "IOKit" : "—"),
                    progress: min(max((temp - 20) / 75.0, 0), 1),
                    tint: tempTint,
                    size: 84
                )

                Rectangle().fill(NVTheme.hairline).frame(width: 1, height: 80)

                let util = Double(viewModel.smi.gpuUtilPct ?? 0)
                RadialGaugeView(
                    title: l.t("Tải GPU", "GPU Load"),
                    valueText: viewModel.smi.gpuUtilPct.map { "\($0)" } ?? "—",
                    unitText: "%",
                    subText: viewModel.smi.graphicsClockMHz.map { "\($0) MHz" }
                        ?? viewModel.smi.memoryUtilPct.map { l.t("Bộ nhớ \($0)%", "Mem \($0)%") }
                        ?? "—",
                    progress: min(max(util / 100.0, 0), 1),
                    tint: Color.white.opacity(0.75),
                    size: 84
                )
            }
            .padding(.vertical, 8)
            .background(NVTheme.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))

            VStack(spacing: 8) {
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
                            viewModel.applyPreset(preset)
                            onOpenMain()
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
                        .disabled(!viewModel.canSelect(preset))
                    }
                }
            }

            Rectangle().fill(NVTheme.hairline).frame(height: 1)

            HStack {
                Button(action: onOpenMain) {
                    Text(l.t("Mở bảng điều khiển…", "Open NVControl…"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(NVTheme.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                Spacer()
                Button(l.t("Thoát", "Quit"), action: onQuit)
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(NVTheme.textSecondary)
            }
        }
        .padding(14)
        .frame(width: 336)
        .background(NVTheme.canvasBg)
        .preferredColorScheme(.dark)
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

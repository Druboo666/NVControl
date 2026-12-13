import AppKit
import Foundation
import NVControlCore
import SwiftUI
import UniformTypeIdentifiers

struct BenchmarkTelemetryPoint: Codable, Sendable {
    let elapsedSec: Double
    let fps: Double
    let frameMs: Double
    let tempC: Double?
    let clockMHz: Int?
    let powerW: Double?
    let gpuUtilPct: Int?
}

struct BenchmarkRunReport: Codable, Sendable {
    let timestamp: String
    let sceneTitle: String
    let modeTitle: String
    let isNativeRT: Bool
    let isStressTest: Bool
    let score: Int
    let gradeLabel: String
    let avgFps: Double
    let onePercentLowFps: Double
    let zeroPointOnePercentLowFps: Double
    let peakFps: Double
    let avgFrameMs: Double
    let peakMrays: Double
    let totalTriangles: Int
    let gpuName: String
    let scalerName: String
    let durationSec: Double
    let stressLoopsCompleted: Int
    let stressLoopsTarget: Int
    let stressStabilityPct: Double? // worstLoopFps / bestLoopFps * 100 (3DMark standard: >=97% PASS)
    let stressBestLoopFps: Double?
    let stressWorstLoopFps: Double?
    let previousCompareFps: Double?
    let previousCompareLabel: String?
    let telemetry: [BenchmarkTelemetryPoint]

    var peakTempC: Double? { telemetry.compactMap(\.tempC).max() }
    var peakClockMHz: Int? { telemetry.compactMap(\.clockMHz).max() }
    var avgClockMHz: Int? {
        let vals = telemetry.compactMap(\.clockMHz)
        guard !vals.isEmpty else { return nil }
        return vals.reduce(0, +) / vals.count
    }
    var peakPowerW: Double? { telemetry.compactMap(\.powerW).max() }
    var avgGpuUtilPct: Int? {
        let vals = telemetry.compactMap(\.gpuUtilPct)
        guard !vals.isEmpty else { return nil }
        return vals.reduce(0, +) / vals.count
    }
}

struct BenchmarkResultView: View {
    static let panelWidth: CGFloat = 820

    let report: BenchmarkRunReport
    var l10n: L10n
    let onCompareAlternate: () -> Void
    let onRunStressTest: () -> Void
    let onClose: () -> Void

    var preferredHeight: CGFloat { report.isStressTest ? 635 : 575 }

    private func t(_ vi: String, _ en: LocalizedText) -> String { l10n.t(vi, en) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerSection
                if report.isStressTest, let stab = report.stressStabilityPct {
                    stressVerdictBanner(stabilityPct: stab)
                }
                kpiGrid
                telemetryChartsGrid
                footerActions
            }
            .padding(20)
            .frame(width: Self.panelWidth)
            .frame(minHeight: preferredHeight)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color(red: 0.067, green: 0.075, blue: 0.088))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(red: 0.463, green: 0.725, blue: 0.0).opacity(0.38), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .preferredColorScheme(.dark)
    }

    // MARK: - 3DMark-Style Score Header

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(report.isStressTest
                         ? t("KẾT QUẢ STRESS TEST 20 VÒNG", "20-LOOP STRESS TEST RESULT")
                         : t("KẾT QUẢ BENCHMARK ĐỒ HỌA", "GRAPHICS BENCHMARK RESULT"))
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1.0)
                        .foregroundStyle(Color(red: 0.463, green: 0.725, blue: 0.0))

                    Text(l10n.catalog(report.gradeLabel))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color(red: 0.463, green: 0.725, blue: 0.0).opacity(0.24), in: Capsule())
                }

                let modeTitle = report.isNativeRT
                    ? t("RT Gốc 1440×810 (Native)", "Native 1440×810 RT")
                    : l10n.catalog(report.modeTitle)
                Text("\(report.sceneTitle)  ·  \(modeTitle)")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.95))

                let triangles = report.totalTriangles.formatted()
                let geometry = t("\(triangles) tam giác BVH", "\(triangles) BVH tris")
                Text("\(report.gpuName)  ·  \(geometry)  ·  \(l10n.catalog(report.scalerName))")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.58))
                    .lineLimit(1)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(report.score.formatted())
                    .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color(red: 0.463, green: 0.725, blue: 0.0))
                if let prevFps = report.previousCompareFps, prevFps > 0.1, let prevLabel = report.previousCompareLabel {
                    let ratio = report.avgFps / prevFps
                    let factor = String(format: "%.2f", ratio)
                    let previous = l10n.catalog(prevLabel)
                    Text(t("\(factor)× so với \(previous)", "\(factor)× vs \(previous)"))
                        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(ratio >= 1.0 ? Color(red: 0.463, green: 0.725, blue: 0.0) : Color.white.opacity(0.65))
                } else {
                    Text(t("ĐIỂM ĐỒ HỌA (GRAPHICS SCORE)", "GRAPHICS SCORE"))
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(Color.white.opacity(0.52))
                }
            }
        }
    }

    // MARK: - 3DMark Stress Test Stability Verdict

    private func stressVerdictBanner(stabilityPct: Double) -> some View {
        let passed = stabilityPct >= 97.0
        let tint: Color = passed
            ? Color(red: 0.463, green: 0.725, blue: 0.0)
            : Color(red: 0.94, green: 0.62, blue: 0.14)
        return HStack(spacing: 12) {
            Image(systemName: passed ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(passed
                     ? l10n.format("ĐẠT CHUẨN ỔN ĐỊNH — %.1f%% (Ngưỡng 3DMark ≥ 97.0%%)",
                                   "PASSED — %.1f%% Frame Rate Stability (Threshold ≥ 97.0%%)", stabilityPct)
                     : l10n.format("CHƯA ĐẠT — %.1f%% (Phát hiện giảm xung nhiệt/điện < 97.0%%)",
                                   "NOT PASSED — %.1f%% Stability (Thermal/Power Throttling < 97.0%%)", stabilityPct))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                let best = report.stressBestLoopFps ?? report.avgFps
                let worst = report.stressWorstLoopFps ?? report.avgFps
                Text(String(format: t("Đã chạy %d/%d vòng  ·  Vòng nhanh nhất: %.1f FPS  ·  Vòng chậm nhất: %.1f FPS",
                                      "Completed %d/%d loops  ·  Best Loop: %.1f FPS  ·  Worst Loop: %.1f FPS"),
                            report.stressLoopsCompleted, report.stressLoopsTarget, best, worst))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.68))
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(0.35), lineWidth: 1))
    }

    // MARK: - 4 KPI Summary Tiles

    private var kpiGrid: some View {
        HStack(spacing: 10) {
            kpiTile(
                title: t("TỐC ĐỘ KHUNG HÌNH", "FRAME RATE"),
                primary: String(format: "%.1f FPS", report.avgFps),
                sub: l10n.format("1%% thấp: %.1f  ·  0.1%%: %.1f", "1%% Low: %.1f  ·  0.1%%: %.1f",
                                 report.onePercentLowFps, report.zeroPointOnePercentLowFps)
            )
            kpiTile(
                title: t("ĐỘ TRỄ & DÒ TIA", "FRAME TIME & RT"),
                primary: String(format: "%.1f MRays/s", report.peakMrays),
                sub: String(format: t("TB %.2f ms  ·  Đỉnh %.0f FPS", "Avg %.2f ms  ·  Peak %.0f FPS"), report.avgFrameMs, report.peakFps)
            )
            kpiTile(
                title: t("NHIỆT ĐỘ & XUNG GPU", "TEMP & BOOST CLOCK"),
                primary: report.peakTempC.map { String(format: "%.0f °C", $0) } ?? "—",
                sub: report.peakClockMHz.map { String(format: t("Đỉnh %d MHz  ·  TB %d MHz", "Peak %d MHz  ·  Avg %d MHz"), $0, report.avgClockMHz ?? $0) }
                    ?? (report.peakTempC != nil
                        ? t("Cảm biến IOKit NVAccel", "IOKit NVAccel sensor")
                        : t("Không có cảm biến GPU", "GPU sensor unavailable"))
            )
            kpiTile(
                title: t("CÔNG SUẤT & TẢI GPU", "POWER & GPU LOAD"),
                primary: report.peakPowerW.map { String(format: "%.1f W", $0) } ?? "—",
                sub: report.avgGpuUtilPct.map { String(format: t("Tải GPU TB: %d%%  ·  %.0fs", "Avg Load: %d%%  ·  %.0fs"), $0, report.durationSec) }
                    ?? String(format: t("Thời lượng đo: %.1f giây", "Run duration: %.1fs"), report.durationSec)
            )
        }
    }

    private func kpiTile(title: String, primary: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(Color.white.opacity(0.48))
            Text(primary)
                .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
            Text(sub)
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.62))
                .lineLimit(1)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.105, green: 0.118, blue: 0.138), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }

    // MARK: - 4 Synchronized 3DMark Hardware Monitoring Charts

    private var telemetryChartsGrid: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                telemetryChartCard(
                    title: t("Biểu đồ FPS theo thời gian", "Frame Rate (FPS)"),
                    unit: "FPS",
                    values: report.telemetry.map(\.fps),
                    accent: Color(red: 0.463, green: 0.725, blue: 0.0),
                    minFloor: 0
                )
                telemetryChartCard(
                    title: t("Nhiệt độ GPU (°C)", "GPU Temperature (°C)"),
                    unit: "°C",
                    values: report.telemetry.compactMap(\.tempC),
                    accent: Color(red: 0.94, green: 0.54, blue: 0.18),
                    minFloor: 30
                )
            }
            HStack(spacing: 10) {
                telemetryChartCard(
                    title: t("Xung nhịp nhân GPU (MHz)", "GPU Graphics Clock (MHz)"),
                    unit: "MHz",
                    values: report.telemetry.compactMap { $0.clockMHz.map(Double.init) },
                    accent: Color(red: 0.25, green: 0.78, blue: 0.96),
                    minFloor: 0
                )
                telemetryChartCard(
                    title: t("Công suất tiêu thụ (W)", "GPU Power Draw (W)"),
                    unit: "W",
                    values: report.telemetry.compactMap(\.powerW),
                    accent: Color.white.opacity(0.82),
                    minFloor: 0
                )
            }
        }
    }

    private func telemetryChartCard(
        title: String,
        unit: String,
        values: [Double],
        accent: Color,
        minFloor: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.82))
                Spacer()
                if let lo = values.min(), let hi = values.max() {
                    Text(String(format: "%.0f–%.0f %@", lo, hi, unit))
                        .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.55))
                } else {
                    Text("—")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.white.opacity(0.35))
                }
            }

            Canvas { ctx, size in
                // Horizontal guide gridlines
                for frac in [0.25, 0.5, 0.75] {
                    let y = size.height * frac
                    var grid = Path()
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                    ctx.stroke(grid, with: .color(Color.white.opacity(0.06)), lineWidth: 1)
                }

                guard values.count >= 2 else { return }
                let rawMin = values.min() ?? 0
                let rawMax = values.max() ?? 1
                let lo = min(minFloor, rawMin * 0.90)
                let hi = max(rawMax * 1.08, lo + 1.0)
                let span = max(hi - lo, 0.001)

                var line = Path()
                var fill = Path()
                for (idx, v) in values.enumerated() {
                    let x = size.width * CGFloat(idx) / CGFloat(values.count - 1)
                    let norm = CGFloat(min(max((v - lo) / span, 0.02), 0.98))
                    let y = size.height * (1.0 - norm)
                    if idx == 0 {
                        line.move(to: CGPoint(x: x, y: y))
                        fill.move(to: CGPoint(x: x, y: size.height))
                        fill.addLine(to: CGPoint(x: x, y: y))
                    } else {
                        line.addLine(to: CGPoint(x: x, y: y))
                        fill.addLine(to: CGPoint(x: x, y: y))
                    }
                }
                fill.addLine(to: CGPoint(x: size.width, y: size.height))
                fill.closeSubpath()

                ctx.fill(fill, with: .color(accent.opacity(0.16)))
                ctx.stroke(line, with: .color(accent.opacity(0.95)), lineWidth: 1.75)
            }
            .frame(height: 82)
            .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .padding(11)
        .frame(maxWidth: .infinity)
        .background(Color(red: 0.105, green: 0.118, blue: 0.138), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }

    // MARK: - Footer Action Bar

    private var footerActions: some View {
        HStack(spacing: 10) {
            Button {
                exportJSONReport()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 11))
                    Text(t("Xuất kết quả (.json)", "Export Result (.json)"))
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color(red: 0.16, green: 0.18, blue: 0.21), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                onRunStressTest()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "flame")
                        .font(.system(size: 11))
                    Text(t("Stress Test (20 vòng)", "Stress Test (20 Loops)"))
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color(red: 0.16, green: 0.18, blue: 0.21), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                onCompareAlternate()
            } label: {
                Text(report.isNativeRT
                     ? t("Đo tiếp RT + DLSS 4 để so sánh", "Compare with RT + DLSS 4")
                     : t("Đo tiếp RT Gốc (Native) để so sánh", "Compare with Native RT"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color(red: 0.463, green: 0.725, blue: 0.0), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                onClose()
            } label: {
                Text(t("Đóng", "Close"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color(red: 0.16, green: 0.18, blue: 0.21), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private func exportJSONReport() {
        let panel = NSSavePanel()
        panel.title = t("Xuất kết quả hiệu năng", "Export Benchmark Result")
        panel.prompt = t("Xuất", "Export")
        panel.allowedContentTypes = [.json]
        let slug = report.sceneTitle.lowercased().replacingOccurrences(of: " ", with: "-")
        panel.nameFieldStringValue = "nvcontrol-3dmark-\(slug)-\(report.score).json"
        if panel.runModal() == .OK, let url = panel.url {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(report) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}

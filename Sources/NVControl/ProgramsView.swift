import AppKit
import NVControlCore
import SwiftUI

struct ProgramsView: View {
    @Bindable var viewModel: AppViewModel
    @State private var newFpsApp: String = ""
    @State private var newFpsValue: Int = 60
    @State private var newNvdecApp: String = ""
    @State private var newCardApp: String = ""
    @State private var newCardIndex: Int = 0

    private var l: L10n { viewModel.l10n }

    private var parsedFps: (globalLimit: Int, appRules: [FpsRule]) {
        ConfigEngine.parseFpsRules(viewModel.configuredDraft(for: "fps-limit"))
    }

    private var parsedCards: (globalCard: Int?, appRules: [CardRule]) {
        ConfigEngine.parseCardRules(viewModel.configuredDraft(for: "card"))
    }

    private var sandboxNvdecList: [String] {
        (viewModel.value(for: "sandbox-nvdec") ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private var videoToggles: [SettingDescriptor] {
        DriverCatalog.all.filter { $0.group == .video && $0.kind == .toggle }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                fpsSection.disabled(!viewModel.canEdit("fps-limit"))
                nvdecSection.disabled(!viewModel.canEdit("sandbox-nvdec"))
                videoCodecSection
                multiGpuSection.disabled(!viewModel.canEdit("card"))
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, viewModel.hasPendingChanges ? 84 : 24)
        }
    }

    // MARK: - Per-App FPS Limit

    private var fpsSection: some View {
        ProGroupCard(title: l.t("Giới hạn FPS theo từng ứng dụng (NVMTL_FPS_LIMIT)", "Per-Application Frame Rate Limit (NVMTL_FPS_LIMIT)"), icon: "speedometer") {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l.t("Giới hạn FPS mặc định toàn hệ thống", "Default Global FPS Cap"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(NVTheme.textPrimary)
                        Text(l.t("Áp dụng cho mọi app không nằm trong danh sách dưới (WindowServer luôn không bị giới hạn).", "Applies to all apps not listed below (WindowServer is never capped)."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(NVTheme.textSecondary)
                    }
                    Spacer()
                    HStack(spacing: 3) {
                        ForEach(Array(Set([0, 60, 120, 144, 240, parsedFps.globalLimit])).sorted(), id: \.self) { cap in
                            let active = parsedFps.globalLimit == cap
                            Button {
                                let encoded = ConfigEngine.encodeFpsRules(globalLimit: cap, appRules: parsedFps.appRules)
                                viewModel.setValue(encoded, for: "fps-limit")
                            } label: {
                                Text(cap == 0 ? "∞" : "\(cap)")
                                    .font(.system(size: 11.5, weight: active ? .semibold : .regular, design: .rounded))
                                    .foregroundStyle(active ? NVTheme.textPrimary : NVTheme.textSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(active ? NVTheme.controlActive : Color.clear)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background(NVTheme.canvasBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                }
                .padding(16)

                Rectangle().fill(NVTheme.hairline).frame(height: 1)

                HStack(spacing: 8) {
                    TextField(l.t("Tên tiến trình (vd: Minecraft, java, Cyberpunk2077)", "Process name (e.g. Minecraft, java)"), text: $newFpsApp)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(NVTheme.canvasBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))

                    Button {
                        if let exec = viewModel.pickExecutableNameFromAppBundle() {
                            newFpsApp = exec
                        }
                    } label: {
                        Text(l.t("Chọn .app…", "Pick .app…"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(NVTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    Stepper("\(newFpsValue) FPS", value: $newFpsValue, in: 10...1000, step: 10)
                        .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
                        .frame(width: 132)

                    Button {
                        addFpsRule()
                    } label: {
                        Text(l.t("Thêm", "Add"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(NVTheme.controlActive, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(newFpsApp.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(16)

                if parsedFps.appRules.isEmpty {
                    Text(l.t("Chưa có quy tắc FPS riêng cho ứng dụng nào.", "No per-app FPS overrides configured yet."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(NVTheme.textTertiary)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                } else {
                    ForEach(parsedFps.appRules) { rule in
                        Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
                        HStack(spacing: 12) {
                            if let icon = viewModel.iconForProcessName(rule.appName) {
                                Image(nsImage: icon)
                                    .resizable()
                                    .frame(width: 22, height: 22)
                            } else {
                                Image(systemName: "app")
                                    .font(.system(size: 13))
                                    .foregroundStyle(NVTheme.textSecondary)
                                    .frame(width: 22, height: 22)
                                    .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 5))
                            }
                            Text(rule.appName)
                                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(NVTheme.textPrimary)
                            Spacer()
                            StatusPill(text: rule.limit == 0 ? l.t("Không giới hạn", "Unlimited") : "\(rule.limit) FPS", tone: .neutral)
                            Button {
                                var next = parsedFps.appRules
                                next.removeAll { $0.appName == rule.appName }
                                let encoded = ConfigEngine.encodeFpsRules(globalLimit: parsedFps.globalLimit, appRules: next)
                                viewModel.setValue(encoded, for: "fps-limit")
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(NVTheme.textSecondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                }
            }
        }
    }

    private func addFpsRule() {
        let name = newFpsApp.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        var rules = parsedFps.appRules.filter { $0.appName != name }
        rules.append(FpsRule(appName: name, limit: newFpsValue))
        let encoded = ConfigEngine.encodeFpsRules(globalLimit: parsedFps.globalLimit, appRules: rules)
        viewModel.setValue(encoded, for: "fps-limit")
        newFpsApp = ""
    }

    // MARK: - Sandbox NVDEC

    private var nvdecSection: some View {
        ProGroupCard(title: l.t("Giải mã Video GPU cho App Sandbox (NVMTL_SANDBOX_NVDEC)", "Sandboxed Hardware Video Decode Allowlist"), icon: "film") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    TextField(l.t("Tên tiến trình (vd: Stremio, IINA)", "Process name (e.g. Stremio, IINA)"), text: $newNvdecApp)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(NVTheme.canvasBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))

                    Button {
                        if let exec = viewModel.pickExecutableNameFromAppBundle() {
                            newNvdecApp = exec
                        }
                    } label: {
                        Text(l.t("Chọn .app…", "Pick .app…"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(NVTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    Button {
                        let name = newNvdecApp.trimmingCharacters(in: .whitespaces)
                        guard !name.isEmpty else { return }
                        var next = sandboxNvdecList
                        if !next.contains(name) { next.append(name) }
                        viewModel.setValue(next.joined(separator: ","), for: "sandbox-nvdec")
                        newNvdecApp = ""
                    } label: {
                        Text(l.t("Thêm app", "Add App"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(NVTheme.controlActive, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(newNvdecApp.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if sandboxNvdecList.isEmpty {
                    Text(l.t("Chưa có ứng dụng Sandbox nào trong danh sách.", "No sandboxed apps currently allowlisted."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(NVTheme.textTertiary)
                } else {
                    HStack(spacing: 8) {
                        ForEach(sandboxNvdecList, id: \.self) { item in
                            HStack(spacing: 6) {
                                Text(item)
                                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                Button {
                                    let next = sandboxNvdecList.filter { $0 != item }
                                    viewModel.setValue(next.isEmpty ? nil : next.joined(separator: ","), for: "sandbox-nvdec")
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(NVTheme.textSecondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .foregroundStyle(NVTheme.textPrimary)
                            .background(NVTheme.surfaceElevated, in: Capsule())
                            .overlay(Capsule().strokeBorder(NVTheme.hairline, lineWidth: 1))
                        }
                        Spacer()
                    }
                }
            }
            .padding(16)
        }
    }

    // MARK: - Video Codecs

    private var videoCodecSection: some View {
        ProGroupCard(title: l.t("Bộ giải mã & mã hóa Video phần cứng", "Hardware Video Codecs"), icon: "play.rectangle") {
            VStack(spacing: 0) {
                ForEach(Array(videoToggles.enumerated()), id: \.element.id) { idx, desc in
                    ProSettingRow(descriptor: desc, viewModel: viewModel)
                    if idx < videoToggles.count - 1 {
                        Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
                    }
                }
            }
        }
    }

    // MARK: - Multi-GPU Card Assignment

    private var multiGpuSection: some View {
        ProGroupCard(title: l.t("Phân bổ đa GPU theo ứng dụng (NVMTL_CARD)", "Multi-GPU Assignment (NVMTL_CARD)"), icon: "square.stack.3d.up") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    TextField(l.t("Tên tiến trình (vd: Blender)", "Process name (e.g. Blender)"), text: $newCardApp)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(NVTheme.canvasBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))

                    Button {
                        if let exec = viewModel.pickExecutableNameFromAppBundle() {
                            newCardApp = exec
                        }
                    } label: {
                        Text(l.t("Chọn .app…", "Pick .app…"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(NVTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    Picker("GPU", selection: $newCardIndex) {
                        ForEach(0..<8, id: \.self) { idx in
                            Text("GPU \(idx)").tag(idx)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 90)

                    Button {
                        let name = newCardApp.trimmingCharacters(in: .whitespaces)
                        guard !name.isEmpty else { return }
                        var next = parsedCards.appRules.filter { $0.appName != name }
                        next.append(CardRule(appName: name, gpuIndex: newCardIndex))
                        let encoded = ConfigEngine.encodeCardRules(globalCard: parsedCards.globalCard, appRules: next)
                        viewModel.setValue(encoded, for: "card")
                        newCardApp = ""
                    } label: {
                        Text(l.t("Gán GPU", "Assign"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(NVTheme.controlActive, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(newCardApp.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if parsedCards.appRules.isEmpty {
                    Text(l.t("Mọi ứng dụng hiện đang chạy trên GPU chính (0).", "All apps currently run on the primary GPU (0)."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(NVTheme.textTertiary)
                } else {
                    ForEach(parsedCards.appRules) { rule in
                        HStack {
                            Text(rule.appName)
                                .font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(NVTheme.textPrimary)
                            Spacer()
                            StatusPill(text: "GPU \(rule.gpuIndex)", tone: .neutral)
                            Button {
                                let next = parsedCards.appRules.filter { $0.appName != rule.appName }
                                let encoded = ConfigEngine.encodeCardRules(globalCard: parsedCards.globalCard, appRules: next)
                                viewModel.setValue(encoded, for: "card")
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(NVTheme.textSecondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(16)
        }
    }
}

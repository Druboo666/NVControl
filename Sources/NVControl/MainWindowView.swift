import AppKit
import NVControlCore
import SwiftUI

struct MainWindowView: View {
    @Bindable var viewModel: AppViewModel
    @State private var showFrameFlow = false
    @State private var flow = FrameFlowModel()

    private var l: L10n { viewModel.l10n }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(NVTheme.hairline)
                .frame(width: 1)
            detailArea
        }
        .disabled(viewModel.isInstallingUpdate)
        .background(NVTheme.canvasBg)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $viewModel.showReviewSheet) {
            ReviewApplySheet(viewModel: viewModel)
        }
        .sheet(isPresented: $showFrameFlow) {
            FrameFlowPanel(model: flow, l: l, visible: viewModel.isMainWindowVisible)
        }
    }

    private var driverLabel: String {
        guard let driver = viewModel.driver else { return l.t("Đang tìm driver…", "Detecting driver…") }
        guard driver.metalInstalled else { return l.t("Không tìm thấy driver NVMTL", "NVMTL driver not found") }
        guard driver.conf != nil else { return l.t("Không đọc được cấu hình", "Configuration unavailable") }
        if let version = driver.version { return "NVMTL v\(version)" }
        return l.t("Đã cài NVMTL", "NVMTL installed")
    }

    // MARK: - Minimal Studio Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text("NVControl")
                        .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(NVTheme.textPrimary)
                    Text(driverLabel)
                        .font(.system(size: 11))
                        .foregroundStyle(NVTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .padding(.top, 34)
            .padding(.horizontal, 14)
            .padding(.bottom, 14)

            VStack(spacing: 4) {
                ForEach(Array(SidebarTab.allCases.enumerated()), id: \.element.id) { index, tab in
                    SidebarTabButton(title: l.tabTitle(tab), icon: tab.icon, number: index + 1,
                                     selected: viewModel.selectedTab == tab) {
                        viewModel.selectedTab = tab
                    }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                }
            }
            .padding(.horizontal, 12)

            Spacer()

            SidebarLiveGpuSummary(viewModel: viewModel)

            // Bottom utility bar: Language + Menu Bar toggle
            HStack(spacing: 8) {
                Menu {
                    Picker(l.t("Ngôn ngữ", "Language"), selection: $viewModel.language) {
                        ForEach(AppLanguage.allCases) { language in
                            Text(verbatim: language.displayName).tag(language)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.inline)
                } label: {
                    Label(viewModel.language.displayName, systemImage: "globe")
                        .labelStyle(.titleAndIcon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(NVTheme.textPrimary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.visible)
                .fixedSize()
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityLabel(l.t("Ngôn ngữ", "Language"))
                .accessibilityValue(viewModel.language.displayName)
                .help(l.t("Ngôn ngữ", "Language"))

                Spacer()

                Button {
                    viewModel.showMenuBarTemp.toggle()
                } label: {
                    Image(systemName: viewModel.showMenuBarTemp ? "menubar.dock.rectangle.badge.record" : "menubar.rectangle")
                        .font(.system(size: 12))
                        .foregroundStyle(viewModel.showMenuBarTemp ? NVTheme.textPrimary : NVTheme.textTertiary)
                        .frame(width: 28, height: 24)
                        .background(NVTheme.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help(l.t("Hiện chỉ số GPU trên thanh Menu Bar", "Show live GPU stats in macOS Menu Bar"))
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 14)
        }
        .frame(width: 196)
        .background(NVTheme.sidebarBg)
    }

    // MARK: - Main Workspace

    private var detailArea: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l.tabTitle(viewModel.selectedTab))
                            .font(.system(size: 19, weight: .semibold, design: .rounded))
                            .foregroundStyle(NVTheme.textPrimary)
                        Text(l.tabSubtitle(viewModel.selectedTab))
                            .font(.system(size: 11.5))
                            .foregroundStyle(NVTheme.textSecondary)
                    }
                    Spacer()
                    if viewModel.selectedTab == .dashboard || viewModel.selectedTab == .system {
                        Button {
                            flow = FrameFlowModel()
                            showFrameFlow = true
                        } label: {
                            Label(l.flowTitle, systemImage: "waveform.path.ecg")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(NVTheme.accent)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(NVTheme.accentSoft, in: RoundedRectangle(cornerRadius: 7))
                        }
                        .keyboardShortcut("f", modifiers: [.command, .shift])
                        .buttonStyle(.plain)
                    }
                    Button {
                        Task { await viewModel.reloadConfigAndSystem(keepEdits: true) }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .medium))
                            Text(l.t("Làm mới", "Refresh"))
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(NVTheme.textPrimary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(NVTheme.surface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                    }
                    .keyboardShortcut("r", modifiers: .command)
                    .buttonStyle(.plain)
                }
                .disabled(viewModel.isApplying)
                .padding(.top, 20)
                .padding(.horizontal, 24)
                .padding(.bottom, 14)

                Rectangle()
                    .fill(NVTheme.hairline)
                    .frame(height: 1)

                if let release = viewModel.availableUpdate, !viewModel.updateBannerDismissed {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(NVTheme.accent)
                            .frame(width: 7, height: 7)
                        Text(l.t("Có bản cập nhật mới: NVControl v\(release.version.description)",
                                 "Update available: NVControl v\(release.version.description)"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(NVTheme.textPrimary)
                        Spacer()
                        Button {
                            viewModel.openUpdateReleaseNotes()
                        } label: {
                            Text(l.t("Xem thay đổi", "Release Notes"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(NVTheme.textSecondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        InstallUpdateButton(viewModel: viewModel)

                        Button {
                            viewModel.updateBannerDismissed = true
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(NVTheme.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 8)
                    .background(NVTheme.surface)
                    Rectangle().fill(NVTheme.hairline).frame(height: 1)
                }

                if let msg = viewModel.bannerMessage {
                    HStack(spacing: 9) {
                        Image(systemName: viewModel.bannerIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(viewModel.bannerIsError ? NVTheme.danger : NVTheme.accent)
                        Text(msg)
                            .font(.system(size: 12.5))
                            .foregroundStyle(NVTheme.textPrimary)
                        Spacer()
                        Button {
                            viewModel.bannerMessage = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(NVTheme.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 9)
                    .background(NVTheme.surface)
                    Rectangle().fill(NVTheme.hairline).frame(height: 1)
                }

                Group {
                    switch viewModel.selectedTab {
                    case .dashboard:
                        DashboardView(viewModel: viewModel)
                    case .display:
                        DisplayView(viewModel: viewModel)
                    case .performance:
                        PerformanceView(viewModel: viewModel)
                    case .programs:
                        ProgramsView(viewModel: viewModel)
                    case .system:
                        SystemView(viewModel: viewModel)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if viewModel.hasPendingChanges {
                HStack(spacing: 14) {
                    Circle()
                        .fill(NVTheme.accent)
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(l.t("\(viewModel.pendingChanges.count) thay đổi chưa lưu", "\(viewModel.pendingChanges.count) unsaved change(s)"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(NVTheme.textPrimary)
                        if let plan = viewModel.currentPlan {
                            Text(plan.needsReboot
                                 ? l.t("Có thay đổi boot-args — cần khởi động lại sau khi lưu.", "Includes boot-args — reboot required after applying.")
                                 : plan.needsRelogin
                                 ? l.t("Cập nhật nvrm610.conf — mở lại app hoặc đăng xuất lại.", "Updates nvrm610.conf — relaunch apps or log out.")
                                 : l.t("Cập nhật nvrm610.conf — mở lại app để áp dụng.", "Updates nvrm610.conf — relaunch apps to take effect."))
                                .font(.system(size: 11))
                                .foregroundStyle(NVTheme.textSecondary)
                        }
                    }
                    Spacer()
                    Button {
                        viewModel.discardChanges()
                    } label: {
                        Text(l.t("Hủy bỏ", "Discard"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(NVTheme.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        viewModel.showReviewSheet = true
                    } label: {
                        Text(l.t("Xem & Áp dụng…", "Review & Apply…"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(NVTheme.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(NVTheme.topRim, lineWidth: 1)
                )
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }
}

private struct SidebarTabButton: View {
    let title: String
    let icon: String
    let number: Int
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .medium))
                    .frame(width: 17)
                    .foregroundStyle(selected ? NVTheme.accent : NVTheme.textSecondary)
                Text(title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .foregroundStyle(selected || hovered ? NVTheme.textPrimary : Color.white.opacity(0.68))
                Spacer(minLength: 0)
                Text(verbatim: "⌘\(number)")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(NVTheme.textSecondary)
                    .opacity(hovered ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.leading, 12)
            .padding(.trailing, 9)
            .frame(height: 32)
            .background(selected ? NVTheme.accentSoft : Color.white.opacity(hovered ? 0.055 : 0),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(alignment: .leading) {
                Capsule().fill(NVTheme.accent).frame(width: 3, height: 16).opacity(selected ? 1 : 0)
            }
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: selected)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SidebarLiveGpuSummary: View {
    @Bindable var viewModel: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Circle()
                    .fill(viewModel.smi.available || viewModel.kernel.wiredPages > 0 ? NVTheme.accent : NVTheme.warning)
                    .frame(width: 6.5, height: 6.5)
                Text(viewModel.gpuInfo.shortDisplayName)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(NVTheme.textPrimary)
                    .lineLimit(1)
            }

            HStack(spacing: 8) {
                Text(viewModel.smi.temperatureC.map { String(format: "%.0f°C", $0) } ?? "—")
                Text("·").foregroundStyle(NVTheme.textTertiary)
                if let power = viewModel.smi.powerW {
                    Text(String(format: "%.0fW", power))
                } else if let util = viewModel.smi.gpuUtilPct {
                    Text("\(util)%")
                } else {
                    Text("—")
                }
                Text("·").foregroundStyle(NVTheme.textTertiary)
                if let ps = viewModel.smi.pstate {
                    Text(ps)
                        .help(viewModel.l10n.pstateHelp(ps))
                } else if viewModel.smi.powerW != nil, let util = viewModel.smi.gpuUtilPct {
                    Text("\(util)%")
                } else if let mem = viewModel.smi.memoryUtilPct {
                    Text("M \(mem)%")
                } else {
                    Text("—")
                }
            }
            .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
            .foregroundStyle(NVTheme.textSecondary)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NVTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }
}

struct InstallUpdateButton: View {
    let viewModel: AppViewModel

    var body: some View {
        let l = viewModel.l10n
        Button {
            Task { await viewModel.installUpdate() }
        } label: {
            if viewModel.isInstallingUpdate {
                Text(l.t("Đang cập nhật…", "Updating…"))
            } else {
                Text(l.t("Cập nhật và mở lại", "Update & Restart"))
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(NVTheme.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .buttonStyle(.plain)
        .disabled(viewModel.isCheckingUpdates || viewModel.isInstallingUpdate)
        .help(viewModel.updateBlockedReason ?? l.t("Tải, kiểm tra và thay thế NVControl rồi mở lại ứng dụng.",
                                                  "Download, verify and replace NVControl, then reopen it."))
    }
}

struct ReviewApplySheet: View {
    @Bindable var viewModel: AppViewModel
    private var l: L10n { viewModel.l10n }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(NVTheme.textPrimary)
                    .frame(width: 38, height: 38)
                    .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.t("Xác nhận thay đổi cấu hình", "Review Configuration Changes"))
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(NVTheme.textPrimary)
                    Text(l.t("NVControl tự tạo bản sao lưu trước khi ghi. macOS sẽ hỏi mật khẩu quản trị.", "An automatic backup is saved before writing. macOS will request administrator privileges."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(NVTheme.textSecondary)
                }
                Spacer()
            }

            Rectangle().fill(NVTheme.hairline).frame(height: 1)

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(viewModel.pendingChanges) { change in
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(l.settingTitle(change.descriptor))
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(NVTheme.textPrimary)
                                Text(change.descriptor.key)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(NVTheme.textTertiary)
                            }
                            Spacer()
                            HStack(spacing: 6) {
                                Text(l.reviewValue(change.oldValue, for: change.descriptor))
                                    .help(change.oldValue ?? l.t("Mặc định", "default"))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(NVTheme.textTertiary)
                                    .strikethrough()
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 9))
                                    .foregroundStyle(NVTheme.textTertiary)
                                Text(l.reviewValue(change.newValue, for: change.descriptor))
                                    .help(change.newValue ?? l.t("Mặc định", "default"))
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(NVTheme.textPrimary)
                            }
                            EffectTag(effect: change.descriptor.effect, l10n: l)
                        }
                        .padding(10)
                        .background(NVTheme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                    }
                }
            }
            .frame(maxHeight: 280)

            if let plan = viewModel.currentPlan, plan.needsReboot {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(NVTheme.warning)
                    Text(l.t("Có thay đổi NVRAM boot-args — sẽ có hiệu lực sau khi khởi động lại máy.", "Updates NVRAM boot-args — takes effect after rebooting macOS."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(NVTheme.textPrimary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(NVTheme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            HStack {
                Button(l.t("Đóng", "Cancel")) {
                    viewModel.showReviewSheet = false
                }
                .buttonStyle(.bordered)
                Spacer()
                Button {
                    Task { await viewModel.commitPendingChanges() }
                } label: {
                    if viewModel.isApplying {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(l.t("Áp dụng với mật khẩu Admin", "Apply with Admin Password"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(NVTheme.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isApplying)
            }
        }
        .padding(20)
        .frame(width: 660)
        .background(NVTheme.canvasBg)
        .preferredColorScheme(.dark)
    }
}

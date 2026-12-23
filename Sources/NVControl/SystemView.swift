import AppKit
import NVControlCore
import SwiftUI

struct SystemView: View {
    @Bindable var viewModel: AppViewModel
    @State private var rollbackConfirmEntry: BackupEntry? = nil
    @State private var showRawConfig: Bool = false

    private var l: L10n { viewModel.l10n }

    var body: some View {
        ScrollView {
            // Keep the eight bounded sections mounted while live counters
            // and diagnostics change their heights during scrolling.
            VStack(alignment: .leading, spacing: 18) {
                VTDDiagnosticsCard(viewModel: viewModel)
                diagnosticsCard
                appPreferencesSection
                profileTransferCard
                kextsSection
                binariesSection
                backupsSection
                rawConfigSection
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, viewModel.hasPendingChanges ? 84 : 24)
        }
        .alert(
            l.t("Khôi phục bản sao lưu?", "Restore Backup?"),
            isPresented: Binding(
                get: { rollbackConfirmEntry != nil },
                set: { if !$0 { rollbackConfirmEntry = nil } }
            ),
            presenting: rollbackConfirmEntry
        ) { entry in
            Button(l.t("Hủy", "Cancel"), role: .cancel) {}
            Button(l.t("Chạy script Rollback", "Run Rollback Script"), role: .destructive) {
                Task { await viewModel.runRollback(entry) }
            }
        } message: { entry in
            Text(l.t(
                "Hệ thống sẽ chạy \(entry.rollbackScriptPath ?? "") với quyền quản trị để khôi phục \"\(entry.name)\".",
                "This will run \(entry.rollbackScriptPath ?? "") with administrator privileges to restore \"\(entry.name)\"."
            ))
        }
    }

    private var appPreferencesSection: some View {
        ProGroupCard(title: l.t("Cài đặt ứng dụng NVControl", "NVControl App Preferences"), icon: "app.badge") {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Label(l.t("Ngôn ngữ", "Language"), systemImage: "globe")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(NVTheme.textPrimary)
                    Spacer()
                    Picker(l.t("Ngôn ngữ", "Language"), selection: $viewModel.language) {
                        ForEach(AppLanguage.allCases) { language in
                            Text(verbatim: language.displayName).tag(language)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .fixedSize()
                    .frame(minWidth: 142, alignment: .trailing)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)

                // Install to /Applications row
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l.t("Vị trí cài đặt ứng dụng", "Application Installation"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(NVTheme.textPrimary)
                        Text(viewModel.isRunningFromApplications
                             ? l.t("Đang chạy trực tiếp từ /Applications/NVControl.app.", "Running from /Applications/NVControl.app.")
                             : l.t("Sao chép NVControl.app vào /Applications để mở nhanh qua Spotlight và bật Tự khởi động.", "Copy NVControl.app to /Applications for Spotlight and Launch at Login."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(NVTheme.textSecondary)
                    }
                    Spacer()
                    if viewModel.isRunningFromApplications {
                        StatusPill(text: "/Applications", tone: .positive, icon: "checkmark.circle.fill")
                    } else {
                        Button {
                            Task { await viewModel.installToApplications() }
                        } label: {
                            Text(l.t("Cài vào /Applications", "Install to /Applications"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(NVTheme.textPrimary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.isApplying)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)

                // Launch at Login row
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l.t("Tự khởi động cùng macOS", "Launch at Login"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(NVTheme.textPrimary)
                        Text(l.t("Chạy NVControl trên thanh menu khi đăng nhập mà không mở cửa sổ chính.", "Start NVControl in the menu bar at login without opening the main window."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(NVTheme.textSecondary)
                    }
                    Spacer()
                    Toggle(l.t("Tự khởi động cùng macOS", "Launch at Login"), isOn: Binding(
                        get: { viewModel.launchAtLoginEnabled },
                        set: { viewModel.setLaunchAtLogin($0) }
                    ))
                    .toggleStyle(CompactSwitchStyle())
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)

                // Menu Bar Display Style
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l.t("Hiển thị trên thanh Menu Bar", "Menu Bar Readout"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(NVTheme.textPrimary)
                        Text(l.t("Chọn 'Chỉ icon' giúp app tự ngừng poll nền (0% CPU) khi đóng cửa sổ.", "Choosing 'Icon Only' pauses background polling completely (0% CPU) when closed."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(NVTheme.textSecondary)
                    }
                    Spacer()
                    ProPillSelector(
                        options: [
                            (MenuBarDisplayMode.tempAndUtil.rawValue, l.t("Nhiệt + %", "Temp + %")),
                            (MenuBarDisplayMode.tempAndPower.rawValue, l.t("Nhiệt + W", "Temp + W")),
                            (MenuBarDisplayMode.tempOnly.rawValue, l.t("Nhiệt", "Temp")),
                            (MenuBarDisplayMode.iconOnly.rawValue, l.t("Chỉ icon", "Icon"))
                        ],
                        selection: Binding(
                            get: { viewModel.menuBarMode.rawValue },
                            set: { viewModel.menuBarMode = MenuBarDisplayMode(rawValue: $0) ?? .tempAndUtil }
                        )
                    )
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)

                // Adaptive Telemetry Poll Rate
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l.t("Chu kỳ cập nhật cảm biến (Tự tiết kiệm nền)", "Telemetry Poll Rate (Adaptive)"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(NVTheme.textPrimary)
                        Text(l.t("Tự giãn chu kỳ khi ẩn cửa sổ; chọn 'Chỉ khi mở' hoặc 'Chỉ icon' để ngừng hẳn nvmtl-smi khi chơi game.", "Halves poll rate in background; choose 'On Demand' or 'Icon' for zero nvmtl-smi overhead while gaming."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(NVTheme.textSecondary)
                    }
                    Spacer()
                    ProPillSelector(
                        options: [
                            (TelemetryPollMode.fast.rawValue, l.t("Nhanh (2s)", "Fast (2s)")),
                            (TelemetryPollMode.balanced.rawValue, l.t("Cân bằng (4s)", "Balanced (4s)")),
                            (TelemetryPollMode.eco.rawValue, l.t("Tiết kiệm (8s)", "Eco (8s)")),
                            (TelemetryPollMode.onDemand.rawValue, l.t("Chỉ khi mở", "On Demand"))
                        ],
                        selection: Binding(
                            get: { viewModel.pollMode.rawValue },
                            set: { viewModel.pollMode = TelemetryPollMode(rawValue: $0) ?? .balanced }
                        )
                    )
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)

                // Software Updates (Auto-Check + Manual Check + Direct .dmg download)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(l.t("Cập nhật NVControl", "Software Updates"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(NVTheme.textPrimary)
                            StatusPill(text: "v\(viewModel.currentVersionString)", tone: .neutral)
                            if let rel = viewModel.availableUpdate {
                                StatusPill(text: l.t("Mới: v\(rel.version.description)", "New: v\(rel.version.description)"), tone: .positive)
                            }
                        }
                        Text(viewModel.updateStatusMessage ?? l.t(
                            "Tự kiểm tra GitHub Releases (GeekAudio/NVControl) mỗi 12 giờ khi mở app.",
                            "Checks GitHub Releases (GeekAudio/NVControl) at most once every 12h on launch."
                        ))
                        .font(.system(size: 11.5))
                        .foregroundStyle(NVTheme.textSecondary)
                    }
                    Spacer()

                    if viewModel.availableUpdate != nil {
                        InstallUpdateButton(viewModel: viewModel)
                    }

                    Button {
                        Task { await viewModel.checkForUpdates(manual: true) }
                    } label: {
                        HStack(spacing: 5) {
                            if viewModel.isCheckingUpdates {
                                ProgressView().controlSize(.mini)
                            }
                            Text(l.t("Kiểm tra ngay", "Check Now"))
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(NVTheme.textPrimary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isCheckingUpdates)

                    Toggle(l.t("Tự kiểm tra cập nhật khi mở NVControl", "Automatically check for updates on launch"), isOn: Binding(
                        get: { viewModel.autoCheckUpdates },
                        set: { viewModel.autoCheckUpdates = $0 }
                    ))
                    .toggleStyle(CompactSwitchStyle())
                    .help(l.t("Tự kiểm tra cập nhật khi mở NVControl", "Automatically check for updates on launch"))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    private var profileTransferCard: some View {
        ProCard(padding: 16) {
            HStack(spacing: 14) {
                Image(systemName: "arrow.up.arrow.down.circle")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(NVTheme.textPrimary)
                    .frame(width: 38, height: 38)
                    .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.t("Xuất & Nhập hồ sơ cấu hình (.json)", "Export & Import Tuning Profiles (.json)"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NVTheme.textPrimary)
                    Text(l.t("Chia sẻ bộ tinh chỉnh của bạn hoặc sao lưu trước khi cài lại macOS (mọi giá trị được kiểm tra an toàn trước khi áp dụng).", "Share your tuning setup or back it up before reinstalling macOS (every key is validated before staging)."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(NVTheme.textSecondary)
                }
                Spacer()
                HStack(spacing: 8) {
                    Button {
                        viewModel.importProfile()
                    } label: {
                        Text(l.t("Nhập hồ sơ…", "Import…"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(NVTheme.textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    Button {
                        viewModel.exportProfile()
                    } label: {
                        Text(l.t("Xuất hồ sơ…", "Export…"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(NVTheme.textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var diagnosticsCard: some View {
        ProCard(padding: 16) {
            HStack(spacing: 14) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(NVTheme.textPrimary)
                    .frame(width: 38, height: 38)
                    .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.t("Xuất báo cáo chẩn đoán sạch (Sanitized Report)", "Sanitized Community Diagnostics Report"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NVTheme.textPrimary)
                    Text(l.t("Gom thông số GPU, telemetry, UUID kext, sysctl và cấu hình — tự động xóa tên người dùng & IP nội bộ.", "Exports GPU info, telemetry, kext UUIDs, sysctl counters, and config with usernames & local IPs automatically stripped."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(NVTheme.textSecondary)
                }
                Spacer()
                Button {
                    Task { await viewModel.exportDiagnostics() }
                } label: {
                    Text(l.t("Xuất báo cáo…", "Export Report…"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(NVTheme.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var kextsSection: some View {
        ProGroupCard(title: l.t("Kernel Extensions đang chạy (com.nullmoth.*)", "Loaded Kernel Extensions"), icon: "shippingbox") {
            if viewModel.loadedKexts.isEmpty {
                Text(l.t("Chưa phát hiện kext com.nullmoth.* trong kernel hiện tại.", "No com.nullmoth.* kexts detected in current kernel collection."))
                    .font(.system(size: 12))
                    .foregroundStyle(NVTheme.textSecondary)
                    .padding(16)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(viewModel.loadedKexts.enumerated()), id: \.element.id) { idx, k in
                        HStack(spacing: 10) {
                            Circle()
                                .fill(NVTheme.accent)
                                .frame(width: 6, height: 6)
                            Text(k.bundleId)
                                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(NVTheme.textPrimary)
                            StatusPill(text: "v\(k.version)", tone: .neutral)
                            Spacer()
                            Text(k.uuid)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(NVTheme.textSecondary)
                                .textSelection(.enabled)
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(k.uuid, forType: .string)
                                viewModel.showToast { $0.t("Đã chép UUID \(k.bundleId).", "Copied UUID for \(k.bundleId).") }
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 11))
                                    .foregroundStyle(NVTheme.textTertiary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        if idx < viewModel.loadedKexts.count - 1 {
                            Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
                        }
                    }
                }
            }
        }
    }

    private var binariesSection: some View {
        ProGroupCard(title: l.t("Các tệp Driver đã cài trên máy", "Installed Driver Binaries"), icon: "doc.badge.gearshape") {
            VStack(spacing: 0) {
                ForEach(Array(viewModel.binaries.enumerated()), id: \.element.id) { idx, bin in
                    HStack(spacing: 10) {
                        Image(systemName: bin.exists ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(bin.exists ? NVTheme.accent : NVTheme.warning)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(bin.name)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(NVTheme.textPrimary)
                            Text(bin.path)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(NVTheme.textTertiary)
                        }
                        Spacer()
                        if bin.exists {
                            Text(ByteCountFormatter.string(fromByteCount: bin.sizeBytes, countStyle: .file))
                                .font(.system(size: 11.5, design: .rounded).monospacedDigit())
                                .foregroundStyle(NVTheme.textSecondary)
                            StatusPill(text: bin.sha256Short, tone: .neutral)
                        } else {
                            StatusPill(text: l.t("Thiếu", "Missing"), tone: .warning)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    if idx < viewModel.binaries.count - 1 {
                        Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
                    }
                }
            }
        }
    }

    private var backupsSection: some View {
        ProGroupCard(title: l.t("Sao lưu & Khôi phục (Rollback)", "Backups & Rollback"), icon: "clock.arrow.circlepath") {
            if viewModel.backups.isEmpty {
                Text(l.t("Chưa có bản sao lưu nào. NVControl sẽ tự động sao lưu trước mỗi lần áp dụng.", "No backup snapshots found yet. NVControl creates an automatic backup before every change."))
                    .font(.system(size: 12))
                    .foregroundStyle(NVTheme.textSecondary)
                    .padding(16)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(viewModel.backups.prefix(8).enumerated()), id: \.element.id) { idx, entry in
                        HStack(spacing: 10) {
                            Image(systemName: "archivebox")
                                .font(.system(size: 12))
                                .foregroundStyle(NVTheme.textSecondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(NVTheme.textPrimary)
                                if let dt = entry.modifiedAt {
                                    Text(dt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(NVTheme.textTertiary)
                                }
                            }
                            Spacer()
                            if entry.rollbackScriptPath != nil {
                                Button {
                                    rollbackConfirmEntry = entry
                                } label: {
                                    Text(l.t("Khôi phục…", "Rollback…"))
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(NVTheme.textPrimary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            } else {
                                StatusPill(text: l.t("Bản lưu cấu hình", "Config Snapshot"), tone: .neutral)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        if idx < min(viewModel.backups.count, 8) - 1 {
                            Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
                        }
                    }
                }
            }
        }
    }

    private var rawConfigSection: some View {
        ProCard(padding: 15) {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showRawConfig.toggle()
                    }
                } label: {
                    HStack {
                        Image(systemName: "terminal")
                            .font(.system(size: 12))
                            .foregroundStyle(NVTheme.textSecondary)
                        Text(l.t("Xem tệp cấu hình thô (nvrm610.conf & boot-args)", "Inspect Raw Configuration (nvrm610.conf & boot-args)"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(NVTheme.textPrimary)
                        Spacer()
                        Image(systemName: showRawConfig ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(NVTheme.textSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showRawConfig {
                    Rectangle().fill(NVTheme.hairline).frame(height: 1)

                    Text(DriverCatalog.confPath)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(NVTheme.textPrimary)
                    Text(viewModel.rawConfText.isEmpty ? l.t("(chưa có tệp)", "(file not found)") : viewModel.rawConfText)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(NVTheme.textSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(NVTheme.canvasBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    Text("nvram boot-args")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(NVTheme.textPrimary)
                    Text(viewModel.rawBootArgs.isEmpty ? l.t("(trống)", "(empty)") : viewModel.rawBootArgs)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(NVTheme.textSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(NVTheme.canvasBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }
}

import NVControlCore
import SwiftUI

struct PerformanceView: View {
    @Bindable var viewModel: AppViewModel
    private var l: L10n { viewModel.l10n }

    @FocusState private var searching: Bool
    @AppStorage("NVControl.performance.advanced") private var advanced = false

    var body: some View {
        let search = SettingsSearch(viewModel.performanceSearchText)
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                if search.isEmpty {
                    Picker(l.t("Mức tùy chỉnh", "Settings level"), selection: $advanced) {
                        Text(l.t("Cơ bản", "Basic")).tag(false)
                        Text(l.t("Nâng cao", "Advanced")).tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 198)
                } else {
                    Text(l.t("Kết quả tìm kiếm", "Search results"))
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 198, alignment: .leading)
                }
                searchField
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if !search.isEmpty {
                        searchResults(search)
                    } else if advanced {
                        advancedSettings
                    } else {
                        basicSettings
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, viewModel.hasPendingChanges ? 84 : 24)
            }
            .id(search.isEmpty ? (advanced ? "advanced" : "basic") : "results")
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(NVTheme.textTertiary)
            TextField(
                l.t("Tìm mọi tùy chọn, ví dụ FPS, độ trễ, DLSS", "Search all settings, e.g. FPS, latency, DLSS"),
                text: $viewModel.performanceSearchText
            )
            .textFieldStyle(.plain)
            .focused($searching)
            .font(.system(size: 12.5))
            if !viewModel.performanceSearchText.isEmpty {
                Button {
                    viewModel.performanceSearchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(NVTheme.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l.t("Xóa tìm kiếm", "Clear search"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(NVTheme.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(NVTheme.hairline, lineWidth: 1))
        .background {
            Button("") { searching = true }
                .keyboardShortcut("f", modifiers: .command)
                .accessibilityHidden(true)
                .hidden()
        }
    }

    @ViewBuilder
    private var basicSettings: some View {
        PerformancePresetsView(viewModel: viewModel)
        HStack(spacing: 12) {
            shortcut(.programs, l.t("Giới hạn FPS theo ứng dụng", "Set frame limits per app"))
            shortcut(.display, l.t("Tần số quét, HDR và màu sắc", "Refresh rate, HDR and color"))
        }
        ProGroupCard(title: l.t("Tùy chọn khi chơi game", "Game settings"), icon: "gamecontroller") {
            settingsList(descriptors(["app-profiles", "game-priority", "game-lower-bg"]))
        }
        Text(l.t("Giữ Mặc định nếu bạn chưa chắc nên chọn gì. Mở Nâng cao để chỉnh DLSS, bộ nhớ và các tùy chọn hệ thống.",
                 "Leave these on Auto if you're unsure. Open Advanced for DLSS, memory and system settings."))
            .font(.callout)
            .foregroundStyle(NVTheme.textSecondary)
    }

    private func shortcut(_ tab: SidebarTab, _ title: String) -> some View {
        Button {
            viewModel.performanceSearchText = ""
            viewModel.selectedTab = tab
        } label: {
            ProCard(padding: 13) {
                HStack(spacing: 9) {
                    Image(systemName: tab.icon).foregroundStyle(NVTheme.accent)
                    Text(title).font(.system(size: 12.5, weight: .medium))
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(NVTheme.textSecondary)
                }
                .foregroundStyle(NVTheme.textPrimary)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(l.t("Mở mục \(l.tabTitle(tab))", "Opens \(l.tabTitle(tab))"))
    }

    @ViewBuilder
    private func searchResults(_ search: SettingsSearch) -> some View {
        let vi = L10n(lang: .vi)
        let matches = DriverCatalog.all.filter { d in
            search.matches([d.id, d.key, d.title, d.subtitle, d.archNote ?? "",
                            vi.settingTitle(d), vi.settingSubtitle(d), vi.settingArchNote(d) ?? "",
                            l.settingTitle(d), l.settingSubtitle(d), l.settingArchNote(d) ?? ""].joined(separator: " "))
        }
        let settings = matches.filter {
            $0.group == .kernel || ($0.group == .performance && $0.id != "fps-limit" && $0.id != "card")
        }
        let display = matches.contains { $0.group == .display }
        let programs = matches.contains { $0.group == .video || $0.id == "fps-limit" || $0.id == "card" }
        let presets = viewModel.presets.contains {
            search.matches("preset 预设 快速配置 cấu hình nhanh профиль пресет \($0.name) \(vi.presetName($0)) \(l.presetName($0))")
        }
        let cache = search.matches("清除着色器缓存 清理缓存 очистить кэш шейдеров clear shader cache dọn bộ nhớ đệm shader SPIR-V AIR")
        let zink = viewModel.driver?.zinkKeys.isEmpty == false && search.matches("OpenGL Zink 防闪烁 闪屏 мерцание chống nháy Turing flicker OBS NVKZINK_ASYNC_PRESENT NULLMOTH_PRESENT_MAILBOX NVKZINK_SKIP_FLUSH_EVERY NVKZINK_GLTHREAD NVKZINK_NO_ERROR NVKZINK_PRESENT NVKZINK_OBS_COMPAT")
        let kernel = viewModel.liveControls != LiveKernelControls() &&
            search.matches("live kernel 实时内核 ядро trực tiếp VSync debug.nvrm_tgp_enable debug.nvaccel_iop_flip debug.nvrmfb_flip_interval debug.nvaccel_iop_async debug.nvaccel_surface_gpu_on debug.nvrmfb_vram_prezero")
        let gm = viewModel.gameModeStatus
        let game = (gm.serviceInstalled || gm.daemonPlistExists || gm.indicatorPlistExists) &&
            search.matches("NullMoth Game Mode 游戏模式 игровой режим chế độ chơi game")
        let sleep = search.matches("Sleep S3 wake 睡眠 唤醒 сон пробуждение ngủ đánh thức màn hình")
        let smooth = search.matches("macOS smoothness boost 界面流畅度 窗口动画 плавность анимации Dock Finder cửa sổ độ mượt hiệu ứng windows animations")

        if presets { PerformancePresetsView(viewModel: viewModel) }
        if programs { shortcut(.programs, l.t("Theo ứng dụng · FPS, video và GPU", "Programs · FPS, video and GPUs")) }
        if display { shortcut(.display, l.t("Màn hình · Tần số quét, HDR và màu sắc", "Display · Refresh rate, HDR and color")) }
        if !settings.isEmpty {
            ProGroupCard(title: l.t("Tùy chọn 3D và hiệu năng", "3D and performance settings"), icon: "slider.horizontal.3") {
                settingsList(settings)
            }
        }
        if cache || zink || kernel || game || sleep || smooth {
            instantNotice
            if cache { cacheCard }
            if kernel { liveKernelTogglesCard }
            if zink { liveZinkControlsCard }
            if game { nullMothGameModeCard }
            if sleep { s3SleepControlCard }
            if smooth { macOSSmoothnessCard }
        } else if matches.isEmpty && !presets {
            ContentUnavailableView {
                Label(l.t("Không tìm thấy tùy chọn", "No matching settings"), systemImage: "magnifyingglass")
            } actions: {
                Button(l.t("Xóa tìm kiếm", "Clear search")) { viewModel.performanceSearchText = "" }
            }
        }
    }

    private var instantNotice: some View {
        Label(l.t("Một số thao tác bên dưới có hiệu lực ngay, không qua bước Xem & Áp dụng.",
                  "Some actions below take effect immediately and skip Review & Apply."), systemImage: "bolt.circle")
            .font(.callout)
            .foregroundStyle(NVTheme.warning)
    }

    @ViewBuilder
    private var advancedSettings: some View {
        instantNotice
        cacheCard
        liveKernelTogglesCard
        if viewModel.driver?.zinkKeys.isEmpty == false { liveZinkControlsCard }
        nullMothGameModeCard
        s3SleepControlCard
        macOSSmoothnessCard

        if !vramSettings.isEmpty {
            ProGroupCard(title: l.t("VRAM, Nén màu, BAR1 & Bộ nhớ Shared", "VRAM, Compression, BAR1 & Shared Memory"), icon: "memorychip") {
                settingsList(vramSettings)
            }
        }

        if !engineSettings.isEmpty {
            ProGroupCard(title: l.t("NVK Engine, Công suất Desktop & Xung GPU", "NVK Engine, Desktop Power & GPU Boost"), icon: "flame") {
                settingsList(engineSettings)
            }
        }

        if !dlssRtSettings.isEmpty {
            ProGroupCard(title: l.t("DLSS / MetalFX & Ray Tracing", "DLSS / MetalFX & Ray Tracing"), icon: "sparkles") {
                VStack(spacing: 0) {
                    dlssRtLiveTestBanner
                    Rectangle().fill(NVTheme.hairline).frame(height: 1)
                    settingsList(dlssRtSettings)
                }
            }
        }

        if !aiMlSettings.isEmpty {
            ProGroupCard(title: l.t("Tăng tốc AI / CoreML & Tensor Core (NVConv)", "AI / CoreML & Tensor-Core Acceleration (NVConv)"), icon: "brain.head.profile") {
                settingsList(aiMlSettings)
            }
        }

        if !pipelineSettings.isEmpty {
            ProGroupCard(title: l.t("Pipeline Metal, Hazard & Compute GDQ", "Metal Pipeline, Hazard & Compute GDQ"), icon: "cpu") {
                settingsList(pipelineSettings)
            }
        }

        if !latencySettings.isEmpty {
            ProGroupCard(title: l.t("Độ trễ, Shader Cache & Tiện ích", "Latency, Shader Cache & Profiles"), icon: "bolt") {
                settingsList(latencySettings)
            }
        }

        if !kernelSettings.isEmpty {
            ProGroupCard(title: l.t("Kernel NVRM, Turing / Small-BAR & Nguồn (Cần khởi động lại)", "NVRM Kernel, Turing / Small-BAR & Power (Reboot Required)"), icon: "gearshape.2") {
                settingsList(kernelSettings)
            }
        }
    }

    private func descriptors(_ ids: [String]) -> [SettingDescriptor] {
        ids.compactMap { DriverCatalog.byId[$0] }
    }

    private var vramSettings: [SettingDescriptor] {
        descriptors(["color-compression", "local-map-sysmem", "nvk-bar-vram", "shared-vram", "shared-vram-budget", "vram-headroom", "surfin-stage-batch", "vram-spill", "private-pool", "image-pool"])
    }

    private var engineSettings: [SettingDescriptor] {
        descriptors(["gpu-boost", "nvenc-dynamic-boost", "maxpower-mw", "event-wait", "nvk-zcull", "nvk-depth-compr", "nvk-transfer-queue", "game-priority", "game-lower-bg"])
    }

    private var dlssRtSettings: [SettingDescriptor] {
        descriptors(["dlss", "dlss-preset", "dlss-rr", "dlss-fg", "hwrt", "nvk-hwrt-query", "nvk-curves", "ws-rt-gate"])
    }

    private var aiMlSettings: [SettingDescriptor] {
        descriptors(["nvconv", "nvconv-tc64", "nvconv-mma", "nvconv-tf32"])
    }

    private var pipelineSettings: [SettingDescriptor] {
        descriptors(["hazard", "hazard-dispatch", "image-layout-general", "gdq-dq", "pretranslate", "pretranslate-threads", "pipeline-threads"])
    }

    private var latencySettings: [SettingDescriptor] {
        descriptors(["queue-depth", "shader-cache-mb", "app-profiles", "angle-metal", "metal4", "gpu-accounting"])
    }

    private var kernelSettings: [SettingDescriptor] {
        DriverCatalog.all.filter { $0.group == .kernel }
    }

    private var cacheCard: some View {
        ProCard(padding: 15) {
            HStack(spacing: 14) {
                Image(systemName: "internaldrive")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(NVTheme.textSecondary)
                    .frame(width: 34, height: 34)
                    .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(l.t("Bộ nhớ đệm Shader (SPIR-V & AIR)", "Shader Cache Storage (SPIR-V & AIR)"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(NVTheme.textPrimary)
                    Text(l.t(
                        "Đang chiếm \(ByteCountFormatter.string(fromByteCount: viewModel.shaderCacheBytes, countStyle: .file)) trong thư mục cache hệ thống & người dùng.",
                        "Using \(ByteCountFormatter.string(fromByteCount: viewModel.shaderCacheBytes, countStyle: .file)) across system and user shader caches."
                    ))
                        .font(.system(size: 11.5))
                        .foregroundStyle(NVTheme.textSecondary)
                }
                Spacer()
                Button {
                    Task { await viewModel.clearShaderCaches() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                        Text(l.t("Dọn Shader Cache", "Clear Cache"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(NVTheme.textPrimary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isApplying || !viewModel.canEdit("shader-cache-mb"))
            }
        }
    }

    private var liveKernelTogglesCard: some View {
        let lc = viewModel.liveControls
        let hasAny = lc.tgpEnable != nil || lc.flipInterval != nil || lc.iopFlip != nil || lc.iopAsync != nil || lc.surfaceGpuOn != nil || lc.vramPrezero != nil
        return Group {
            if hasAny {
                ProGroupCard(title: l.t("Điều khiển Kernel trực tiếp (Áp dụng ngay · Không reboot)", "Live Kernel Controls (Instant · No Reboot)"), icon: "bolt.horizontal") {
                    VStack(spacing: 0) {
                        if let tgp = lc.tgpEnable {
                            liveSysctlRow(
                                title: l.t("TGP Boost động Laptop (debug.nvrm_tgp_enable)", "Live Laptop TGP Boost (debug.nvrm_tgp_enable)"),
                                subtitle: l.t("Bật = tăng trần công suất tối đa khi cắm sạc; Tắt = hạ về công suất nền VBIOS mát máy ngay lập tức.", "On = full AC TGP boost; Off = immediate cool VBIOS base power limit."),
                                isOn: tgp != 0,
                                sysctlName: "debug.nvrm_tgp_enable"
                            )
                            Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
                        }
                        if let iopFlip = lc.iopFlip {
                            liveSysctlRow(
                                title: l.t("Zero-Copy Scanout Flip (debug.nvaccel_iop_flip)", "Zero-Copy Scanout Flip (debug.nvaccel_iop_flip)"),
                                subtitle: l.t("Bật (1) = xuất hình trực tiếp từ VRAM siêu mượt; Tắt (0) = chuyển ngay sang copy-path để thử trị nháy Turing / Small-BAR không cần reboot.", "On (1) = fast direct VRAM scanout; Off (0) = instant copy-path fallback to test Turing / Small-BAR flicker without rebooting."),
                                isOn: iopFlip != 0,
                                sysctlName: "debug.nvaccel_iop_flip"
                            )
                            Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
                        }
                        if let flip = lc.flipInterval {
                            liveSysctlRow(
                                title: l.t("Zero-Copy Flip VSync (debug.nvrmfb_flip_interval)", "Zero-Copy Flip VSync (debug.nvrmfb_flip_interval)"),
                                subtitle: l.t("Bật (1) = đồng bộ VSync mượt desktop; Tắt (0) = lật khung hình tức thì giảm độ trễ.", "On (1) = VSync-paced desktop; Off (0) = immediate low-latency flip."),
                                isOn: flip != 0,
                                sysctlName: "debug.nvrmfb_flip_interval"
                            )
                            Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
                        }
                        if let asyncFlip = lc.iopAsync {
                            liveSysctlRow(
                                title: l.t("Async Compositor Present (debug.nvaccel_iop_async)", "Async Compositor Present (debug.nvaccel_iop_async)"),
                                subtitle: l.t("Bật (1) = WindowServer đẩy khung hình bất đồng bộ mượt hơn; Tắt (0) = đồng bộ cũ.", "On (1) = asynchronous Apple-style swap; Off (0) = legacy synchronous flip."),
                                isOn: asyncFlip != 0,
                                sysctlName: "debug.nvaccel_iop_async"
                            )
                            if lc.surfaceGpuOn != nil || lc.vramPrezero != nil {
                                Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
                            }
                        }
                        if let sg = lc.surfaceGpuOn {
                            liveSysctlRow(
                                title: l.t("Surface GPU Tracking (debug.nvaccel_surface_gpu_on)", "Surface GPU Tracking (debug.nvaccel_surface_gpu_on)"),
                                subtitle: l.t("Bật (1) = đồng bộ IOSurface bằng dấu GPU giảm khựng kéo/thu nhỏ cửa sổ.", "On (1) = GPU-tracked IOSurface completion for smoother window compositing."),
                                isOn: sg != 0,
                                sysctlName: "debug.nvaccel_surface_gpu_on"
                            )
                            if lc.vramPrezero != nil {
                                Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
                            }
                        }
                        if let pz = lc.vramPrezero {
                            LivePrezeroSysctlRow(viewModel: viewModel, isOn: pz != 0)
                        }
                    }
                }
            }
        }
    }

    private var nullMothGameModeCard: some View {
        let gm = viewModel.gameModeStatus
        let visible = gm.serviceInstalled || gm.daemonPlistExists || gm.indicatorPlistExists
        let gpOff = viewModel.driver?.configured["game-priority"] == "0"
        let bgOff = viewModel.driver?.configured["game-lower-bg"] == "0"
        let isEnabled = gm.isAnyServiceRunning || !gpOff || !bgOff
        let activeRunning = gm.daemonLoaded

        return Group {
            if visible {
                ProGroupCard(
                    title: l.t("NullMoth Game Mode (Áp dụng ngay · Không reboot)", "NullMoth Game Mode (Live Control · No Reboot)"),
                    icon: "gamecontroller"
                ) {
                    VStack(spacing: 0) {
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 7) {
                                    Text(l.t("Tự động tối ưu CPU & GPU khi chơi game (NullMoth Game Mode)", "Automatic Game Mode Service & GPU Scheduling"))
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(NVTheme.textPrimary)

                                    if activeRunning {
                                        StatusPill(
                                            text: gm.gameCurrentlyActive
                                                ? l.t("Đang kích hoạt trong game", "Game Active Now")
                                                : l.t("Đang bật", "Enabled"),
                                            tone: .positive,
                                            icon: "bolt.fill"
                                        )
                                    } else if gpOff && bgOff {
                                        StatusPill(text: l.t("Đã tắt hoàn toàn", "Fully Disabled"), tone: .neutral)
                                    } else {
                                        StatusPill(
                                            text: l.t("Service đã dừng (GPU override chưa tắt)", "Service Stopped"),
                                            tone: .warning
                                        )
                                    }
                                }
                                Text(l.t(
                                    "Tắt nút này sẽ dừng daemon com.nullmoth.gamemode + biểu tượng Menu Bar, hoàn tác mức ưu tiên tiến trình và ghi NVMTL_GAME_GPU_PRIORITY=0 + NVMTL_GAME_LOWER_BACKGROUND=0 vào nvrm610.conf.",
                                    "Turning this off stops com.nullmoth.gamemode daemon + Menu Bar indicator, restores running processes, and writes NVMTL_GAME_GPU_PRIORITY=0 + NVMTL_GAME_LOWER_BACKGROUND=0 in nvrm610.conf."
                                ))
                                .font(.system(size: 11.5))
                                .foregroundStyle(NVTheme.textSecondary)
                            }
                            Spacer(minLength: 16)
                            if viewModel.isTogglingGameMode {
                                ProgressView().controlSize(.small)
                            } else {
                                Toggle(l.t("Tự động tối ưu CPU & GPU khi chơi game (NullMoth Game Mode)", "Automatic Game Mode Service & GPU Scheduling"), isOn: Binding(
                                    get: { activeRunning },
                                    set: { next in
                                        Task { await viewModel.setNullMothGameModeEnabled(next) }
                                    }
                                ))
                                .toggleStyle(CompactSwitchStyle())
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)

                        if activeRunning || !(gpOff && bgOff) {
                            Rectangle().fill(NVTheme.hairline).frame(height: 1)
                            HStack(spacing: 10) {
                                Image(systemName: "info.circle")
                                    .font(.system(size: 11))
                                    .foregroundStyle(NVTheme.textTertiary)
                                Text(l.t(
                                    "Trạng thái: Daemon \(gm.daemonLoaded ? "chạy" : "dừng") · Indicator \(gm.indicatorLoaded ? "chạy" : "dừng") · GPU Priority=\(viewModel.driver?.configured["game-priority"] ?? "auto") · Lower BG=\(viewModel.driver?.configured["game-lower-bg"] ?? "auto").",
                                    "State: Daemon \(gm.daemonLoaded ? "running" : "stopped") · Indicator \(gm.indicatorLoaded ? "running" : "stopped") · GPU Priority=\(viewModel.driver?.configured["game-priority"] ?? "auto") · Lower BG=\(viewModel.driver?.configured["game-lower-bg"] ?? "auto")."
                                ))
                                .font(.system(size: 11))
                                .foregroundStyle(NVTheme.textTertiary)
                                Spacer()
                                Button {
                                    Task { await viewModel.setNullMothGameModeEnabled(false) }
                                } label: {
                                    Text(l.t("Tắt Game Mode ngay", "Disable Game Mode"))
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(NVTheme.warning)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(NVTheme.warning.opacity(0.13), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(NVTheme.warning.opacity(0.35), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .disabled(viewModel.isTogglingGameMode || isEnabled == false)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        }
                    }
                }
                .disabled(viewModel.hasPendingChanges || !viewModel.canEdit("game-priority") || !viewModel.canEdit("game-lower-bg"))
            }
        }
    }

    private var s3SleepControlCard: some View {
        let s3 = viewModel.s3Status
        let s3FixDraftOn = viewModel.value(for: "nvrm-s3-fix") == "1"
        let s3FixChanged = (viewModel.savedValues["nvrm-s3-fix"] == "1") != s3FixDraftOn
        let nopmConflict = viewModel.value(for: "nvrm-nopm") == "1"

        let profileLabel: String = switch s3.profileKind {
        case .laptopMux:
            l.t("Laptop dGPU + ACPI eDP MUX", "Laptop dGPU + ACPI eDP MUX")
        case .laptopDgpuOnly:
            l.t("Laptop dGPU-only (không iGPU)", "Laptop dGPU-only (no iGPU)")
        case .desktopExternal:
            l.t("Máy bàn / Màn hình rời + iGPU", "Desktop / External Monitor + iGPU")
        case .unknown:
            l.t("Chưa rõ cấu trúc ACPI GPU", "ACPI GPU Topology Unknown")
        }

        return ProGroupCard(
            title: l.t("Quản lý Sleep S3 & Đánh thức màn hình (Đa máy)", "S3 Sleep & Display Wake Control (Universal)"),
            icon: "moon.stars"
        ) {
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 7) {
                            Text(profileLabel)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(NVTheme.textPrimary)

                            if !s3.driverReleaseKey.isEmpty {
                                StatusPill(text: "NVRM v\(s3.driverReleaseKey)", tone: .neutral)
                            }

                            if s3.deepIdleSupported == true {
                                StatusPill(
                                    text: l.t("Deep Idle (S0ix): Đang bật", "Deep Idle (S0ix): Active"),
                                    tone: .warning
                                )
                            } else {
                                StatusPill(
                                    text: l.t("ACPI S3: Sẵn sàng", "ACPI S3: Ready"),
                                    tone: .positive
                                )
                            }
                        }
                        if !s3.gpuAcpiPath.isEmpty {
                            Text(s3.gpuAcpiPath)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(NVTheme.textSecondary)
                                .textSelection(.enabled)
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider().overlay(NVTheme.hairline)

                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 7) {
                            Text(l.t("Phục hồi màn hình sau Sleep S3 (nvrms3fix=1)", "Universal S3 Wake Recovery (nvrms3fix=1)"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(NVTheme.textPrimary)
                            if !s3.nvrmKextSupportsS3Fix {
                                StatusPill(text: l.t("NVRM.kext chưa có vá S3", "NVRM.kext Unpatched"), tone: .warning, icon: "exclamationmark.triangle.fill")
                            } else if s3.anyS3FixBootArgActive {
                                StatusPill(text: l.t("Đang bật (Kext đã vá)", "Active (Patched Kext)"), tone: .positive, icon: "checkmark.circle.fill")
                            } else {
                                StatusPill(text: l.t("Kext đã vá · Đang tắt", "Patched Kext · Off"), tone: .neutral)
                            }
                            if s3FixChanged {
                                StatusPill(text: l.t("Chờ Áp dụng + Reboot", "Pending Apply + Reboot"), tone: .warning)
                            }
                        }
                        Text(l.t(
                            "Bật PCIe D0 settle, khôi phục ACPI eDP MUX động (MXDM/MXDS/LRST) và EDID/hotplug DP/HDMI trên NVRM đã vá.",
                            "Enables PCIe D0 settle, dynamic ACPI eDP MUX recovery (MXDM/MXDS/LRST), and DP/HDMI EDID/hotplug restore on patched NVRM."
                        ))
                        .font(.system(size: 11.5))
                        .foregroundStyle(NVTheme.textSecondary)

                        if !s3.nvrmKextSupportsS3Fix {
                            Text(l.t(
                                "NVRM.kext hiện tại chưa có bản vá S3. Bấm nút bên dưới để tự động tải đúng cặp NVRM.kext + NVRMFB.kext theo phiên bản driver, kiểm tra SHA-256, backup AuxKC và cài luôn.",
                                "Installed NVRM.kext is unpatched. Click below to auto-download the matching NVRM.kext + NVRMFB.kext pair, verify SHA-256, back up AuxKC, and install."
                            ))
                            .font(.system(size: 11))
                            .foregroundStyle(NVTheme.warning)

                            VStack(alignment: .leading, spacing: 6) {
                                if viewModel.isInstallingS3Kexts {
                                    HStack(spacing: 10) {
                                        if let progress = viewModel.s3InstallProgress {
                                            ProgressView(value: progress)
                                                .progressViewStyle(.linear)
                                                .tint(NVTheme.accent)
                                                .frame(maxWidth: 260)
                                        } else {
                                            ProgressView()
                                                .progressViewStyle(.linear)
                                                .tint(NVTheme.accent)
                                                .frame(maxWidth: 260)
                                        }
                                        Button {
                                            viewModel.cancelS3KextInstall()
                                        } label: {
                                            Text(l.t("Hủy", "Cancel"))
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(NVTheme.textSecondary)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    Text(viewModel.s3InstallStageText ?? l.t("Đang xử lý...", "Working..."))
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(NVTheme.textSecondary)
                                        .monospacedDigit()
                                } else {
                                    let verSuffix = s3.driverReleaseKey.isEmpty ? "" : " (v\(s3.driverReleaseKey))"
                                    Button {
                                        Task { await viewModel.installMatchingS3Kexts() }
                                    } label: {
                                        Label(
                                            l.t("Tự động tải & cài 2 Kext S3\(verSuffix)", "Auto-Install 2 S3 Kexts\(verSuffix)"),
                                            systemImage: "arrow.down.circle.fill"
                                        )
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(NVTheme.accent)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(NVTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(NVTheme.accent.opacity(0.38), lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(viewModel.driver?.bootArgs == nil || viewModel.hasPendingChanges || viewModel.isApplying)

                                    if let errDetail = viewModel.s3InstallErrorDetail, !errDetail.isEmpty {
                                        VStack(alignment: .leading, spacing: 6) {
                                            HStack(spacing: 8) {
                                                Text(l.t("Chi tiết lỗi cài Kext S3:", "S3 Kext Install Error:"))
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundStyle(NVTheme.danger)
                                                Spacer()
                                                Button {
                                                    viewModel.copyS3InstallError()
                                                } label: {
                                                    Label(l.t("Copy lỗi", "Copy Error"), systemImage: "doc.on.doc")
                                                        .font(.system(size: 10.5, weight: .medium))
                                                        .foregroundStyle(NVTheme.textPrimary)
                                                }
                                                .buttonStyle(.plain)
                                                Button {
                                                    viewModel.s3InstallError = nil
                                                } label: {
                                                    Image(systemName: "xmark")
                                                        .font(.system(size: 10, weight: .semibold))
                                                        .foregroundStyle(NVTheme.textSecondary)
                                                }
                                                .buttonStyle(.plain)
                                            }
                                            Text(errDetail)
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(NVTheme.textSecondary)
                                                .textSelection(.enabled)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        .padding(10)
                                        .background(NVTheme.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NVTheme.danger.opacity(0.28), lineWidth: 1))
                                    }
                                }
                            }
                            .padding(.top, 2)
                        }

                        if nopmConflict && s3FixDraftOn {
                            Text(l.t(
                                "Cảnh báo: -nvrmnopm đang bật — sẽ vô hiệu hóa móc sleep/wake của NVRM. Tắt -nvrmnopm nếu bạn muốn test Sleep S3 đầy đủ.",
                                "Warning: -nvrmnopm is active and bypasses NVRM sleep/wake hooks. Disable -nvrmnopm to use full S3 wake recovery."
                            ))
                            .font(.system(size: 11))
                            .foregroundStyle(NVTheme.warning)
                        }

                        if let url = URL(string: "https://github.com/xnpty/S3-eDP-Wake-Fix") {
                            Link(destination: url) {
                                Label(
                                    l.t("Mở bản vá S3-eDP-Wake-Fix (đa máy)", "Open S3-eDP-Wake-Fix repo (Universal)"),
                                    systemImage: "arrow.up.right.square"
                                )
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(NVTheme.accent)
                            }
                        }
                    }
                    Spacer(minLength: 16)
                    Toggle(l.t("Phục hồi màn hình sau Sleep S3 (nvrms3fix=1)", "Universal S3 Wake Recovery (nvrms3fix=1)"), isOn: Binding(
                        get: { s3FixDraftOn },
                        set: { next in
                            viewModel.setValue(next ? "1" : nil, for: "nvrm-s3-fix")
                        }
                    ))
                    .toggleStyle(CompactSwitchStyle())
                    .disabled(!viewModel.canEdit("nvrm-s3-fix") || !s3.nvrmKextSupportsS3Fix)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider().overlay(NVTheme.hairline)

                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 7) {
                            Text(l.t("Cấu hình nguồn macOS (pmset -g)", "macOS Power Management (pmset -g)"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(NVTheme.textPrimary)
                            StatusPill(
                                text: s3.isPmsetS3Optimized
                                    ? l.t("S3 Tối ưu", "S3 Optimized")
                                    : l.t("Mặc định / Chưa tối ưu", "Default / Unoptimized"),
                                tone: s3.isPmsetS3Optimized ? .positive : .neutral
                            )
                        }
                        Text(
                            "hibernatemode=\(s3.hibernatemode.map(String.init) ?? "-") · "
                            + "standby=\(s3.standby.map(String.init) ?? "-") · "
                            + "autopoweroff=\(s3.autopoweroff.map(String.init) ?? "-") · "
                            + "powernap=\(s3.powernap.map(String.init) ?? "-")"
                        )
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(NVTheme.textSecondary)
                    }
                    Spacer(minLength: 12)

                    if viewModel.isUpdatingS3Pmset {
                        ProgressView().controlSize(.small)
                    } else {
                        HStack(spacing: 8) {
                            Button {
                                Task { await viewModel.applySafeS3Pmset() }
                            } label: {
                                Text(l.t("Tối ưu Sleep S3", "Optimize S3"))
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(s3.isPmsetS3Optimized ? NVTheme.textSecondary : NVTheme.accent)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background((s3.isPmsetS3Optimized ? NVTheme.textSecondary : NVTheme.accent).opacity(0.13), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder((s3.isPmsetS3Optimized ? NVTheme.textSecondary : NVTheme.accent).opacity(0.35), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .disabled(s3.isPmsetS3Optimized)

                            Button {
                                Task { await viewModel.restoreDefaultPmset() }
                            } label: {
                                Text(l.t("Mặc định", "Defaults"))
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(NVTheme.textSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    private var macOSSmoothnessCard: some View {
        let ui = viewModel.macOSSmoothness
        let pillText: String
        let pillTone: PillTone
        if ui.isFullyOptimized {
            pillText = l.t("Đã tối ưu (9/9)", "Optimized (9/9)")
            pillTone = .positive
        } else if ui.hasAnyApplied {
            pillText = l.t("Một phần (\(ui.appliedCount)/9)", "Partial (\(ui.appliedCount)/9)")
            pillTone = .warning
        } else {
            pillText = l.t("Mặc định macOS", "macOS Defaults")
            pillTone = .neutral
        }

        return ProGroupCard(
            title: l.t("Tối ưu độ mượt giao diện macOS (Dock, Finder & Cửa sổ · Không cần mật khẩu)", "macOS UI Smoothness Boost (Dock, Finder & Windows · No Password)"),
            icon: "wand.and.stars"
        ) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text(l.t("Giảm độ trễ Dock, Launchpad, Finder & hiệu ứng cửa sổ", "Snappier Dock, Mission Control, Finder & Window Animations"))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(NVTheme.textPrimary)
                        StatusPill(text: pillText, tone: pillTone)
                    }
                    Text(l.t(
                        "Tự động áp dụng 9 tinh chỉnh defaults (Dock autohide 0s / 0.15s, Exposé 0.12s, Launchpad 0.1s, tắt hiệu ứng Finder/cửa sổ, resize 0.001s, QuickLook 0s) và tự làm mới Dock + Finder.",
                        "Applies 9 macOS defaults tweaks (Dock autohide 0s / 0.15s, Exposé 0.12s, Launchpad 0.1s, disable Finder/window animations, resize 0.001s, QuickLook 0s) and restarts Dock + Finder."
                    ))
                    .font(.system(size: 11.5))
                    .foregroundStyle(NVTheme.textSecondary)
                }
                Spacer(minLength: 12)

                if viewModel.isUpdatingMacOSSmoothness {
                    ProgressView().controlSize(.small)
                } else {
                    HStack(spacing: 8) {
                        Button {
                            Task { await viewModel.applyMacOSUISmoothness() }
                        } label: {
                            Text(l.t("Tối ưu độ mượt macOS", "Optimize macOS UI"))
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(ui.isFullyOptimized ? NVTheme.textSecondary : NVTheme.accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background((ui.isFullyOptimized ? NVTheme.textSecondary : NVTheme.accent).opacity(0.13), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder((ui.isFullyOptimized ? NVTheme.textSecondary : NVTheme.accent).opacity(0.35), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(ui.isFullyOptimized)

                        if ui.hasAnyApplied {
                            Button {
                                Task { await viewModel.restoreMacOSUIDefaults() }
                            } label: {
                                Text(l.t("Mặc định", "Defaults"))
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(NVTheme.textSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private var liveZinkControlsCard: some View {
        let z = viewModel.liveZink
        let zd = viewModel.zinkDefaults
        let turingAuto = zd.turingAutoActive
        let available = viewModel.driver?.zinkKeys ?? []
        return ProGroupCard(
            title: l.t("OpenGL / Zink trực tiếp (Chống nháy Turing / Small-BAR · Không cần mật khẩu)", "Live OpenGL / Zink Controls (Turing / Small-BAR Anti-Flicker · No Password)"),
            icon: "cube.transparent"
        ) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(l.t("Bấm nhanh:", "Quick Actions:"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(NVTheme.textSecondary)

                    if turingAuto {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 11))
                            Text(l.t("Turing: driver tự chống nháy", "Turing: driver auto anti-flicker"))
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(NVTheme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(NVTheme.accentSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .help(l.t("Driver đã mặc định ASYNC_PRESENT=0 và SKIP_FLUSH_EVERY=1 trên Turing, không cần ghi đè.",
                                  "The driver already defaults to ASYNC_PRESENT=0 and SKIP_FLUSH_EVERY=1 on Turing; no override needed."))
                    } else {
                        Button {
                            Task { await viewModel.applyZinkTuringAntiFlicker() }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "shield.lefthalf.filled")
                                    .font(.system(size: 11))
                                Text(l.t("Sửa nháy Turing (1-click)", "Turing Anti-Flicker (1-click)"))
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(NVTheme.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(NVTheme.accentSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(NVTheme.accent.opacity(0.35), lineWidth: 1))
                        }
                        .disabled(!available.isSuperset(of: ["NVKZINK_SKIP_FLUSH_EVERY", "NVKZINK_ASYNC_PRESENT", "NULLMOTH_PRESENT_MAILBOX"]))
                        .buttonStyle(.plain)
                    }

                    Button {
                        Task { await viewModel.applyZinkBoostFPS() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "hare")
                                .font(.system(size: 11))
                            Text(l.t("Tối ưu FPS OpenGL", "Boost OpenGL FPS"))
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(NVTheme.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                    }
                    .disabled(!available.isSuperset(of: ["NVKZINK_SKIP_FLUSH_EVERY", "NVKZINK_ASYNC_PRESENT", "NULLMOTH_PRESENT_MAILBOX", "NVKZINK_GLTHREAD", "NVKZINK_NO_ERROR", "NVKZINK_PRESENT"]))
                    .buttonStyle(.plain)

                    Spacer()

                    if z.hasAnyOverride {
                        Button {
                            Task { await viewModel.resetLiveZinkDefaults() }
                        } label: {
                            Text(l.t("Về mặc định", "Reset"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(NVTheme.textSecondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                Rectangle().fill(NVTheme.hairline).frame(height: 1)

                VStack(alignment: .leading, spacing: 3) {
                    let gen = zd.gpuGeneration.isEmpty ? l.t("không rõ", "unknown") : zd.gpuGeneration
                    let asyncSrc = z.asyncPresent == nil ? l.t("mặc định driver", "driver default") : l.t("ghi đè", "override")
                    let flushSrc = z.skipFlushEvery == nil ? l.t("mặc định driver", "driver default") : l.t("ghi đè", "override")
                    Text(l.t("Driver đang chạy thực tế (GPU \(gen)):", "Driver effective settings (GPU \(gen)):"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(NVTheme.textPrimary)
                    Text("NVKZINK_ASYNC_PRESENT=\(zd.effectiveAsyncPresent(z.asyncPresent)) (\(asyncSrc)) · NVKZINK_SKIP_FLUSH_EVERY=\(zd.effectiveSkipFlushEvery(z.skipFlushEvery)) (\(flushSrc))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(NVTheme.textSecondary)
                        .textSelection(.enabled)
                    if zd.isTuring && !zd.driverHasTuringAuto {
                        Text(l.t("libnvk_cgl.dylib đang cài chưa có mặc định Turing tự động (HighDelay ae20c80) — dùng nút Sửa nháy Turing hoặc cập nhật driver.",
                               "Installed libnvk_cgl.dylib predates HighDelay's Turing auto-defaults (ae20c80) — use Turing Anti-Flicker or update the driver."))
                            .font(.system(size: 11))
                            .foregroundStyle(NVTheme.warning)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                Rectangle().fill(NVTheme.hairline).frame(height: 1)

                zinkChoiceRow(
                    title: l.t("Đẩy khung hình bất đồng bộ (NVKZINK_ASYNC_PRESENT)", "Async Present Thread (NVKZINK_ASYNC_PRESENT)"),
                    subtitle: l.t("Tắt (0) để sửa nháy OpenGL trên Turing / Small-BAR 256 MB; áp dụng ngay cho app OpenGL mở mới.", "Set Off (0) to fix OpenGL flicker on Turing / Small-BAR 256 MB; applies instantly to new OpenGL launches."),
                    current: z.asyncPresent,
                    key: "NVKZINK_ASYNC_PRESENT",
                    options: [
                        (nil, turingAuto ? l.t("Mặc định (Tắt · Turing tự động)", "Default (Off · Turing auto)") : l.t("Mặc định (Bật)", "Default (On)")),
                        ("1", l.t("Bật (1)", "On (1)")),
                        ("0", l.t("Tắt · Chống nháy (0)", "Off · Anti-Flicker (0)"))
                    ]
                )
                Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
                zinkChoiceRow(
                    title: l.t("Chế độ trình chiếu Mailbox (NULLMOTH_PRESENT_MAILBOX)", "Mailbox Present Mode (NULLMOTH_PRESENT_MAILBOX)"),
                    subtitle: l.t("Tắt (0) để khóa đồng bộ FIFO nghiêm ngặt khi game/app OpenGL bị xé hình hoặc nhấp nháy.", "Set Off (0) for strict FIFO pacing if an OpenGL app tears or flickers."),
                    current: z.presentMailbox,
                    key: "NULLMOTH_PRESENT_MAILBOX",
                    options: [
                        (nil, l.t("Mặc định (Bật)", "Default (On)")),
                        ("1", l.t("Bật (1)", "On (1)")),
                        ("0", l.t("Tắt · FIFO (0)", "Off · FIFO (0)"))
                    ]
                )
                Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
                zinkChoiceRow(
                    title: l.t("Chu kỳ Flush khung bỏ qua (NVKZINK_SKIP_FLUSH_EVERY)", "Skipped-Frame Flush Interval (NVKZINK_SKIP_FLUSH_EVERY)"),
                    subtitle: l.t("Mặc định 16; đặt 1 để flush mỗi khung giúp giảm nháy/khựng OpenGL trên Turing / Small-BAR khi tắt VSync (0 = chỉ submit khi present).", "Default 16; set 1 to flush every skipped frame (fixes Turing / Small-BAR VSync-off flicker; 0 = only on present)."),
                    current: z.skipFlushEvery,
                    key: "NVKZINK_SKIP_FLUSH_EVERY",
                    options: [
                        (nil, turingAuto ? l.t("Mặc định (1 · Turing tự động)", "Default (1 · Turing auto)") : l.t("Mặc định (16)", "Default (16)")),
                        ("1", l.t("1 · Turing chống nháy", "1 · Turing Anti-Flicker")),
                        ("4", "4"),
                        ("8", "8"),
                        ("16", l.t("16 · Gom batch", "16 · Batched")),
                        ("0", l.t("0 · Chỉ khi present", "0 · On Present Only"))
                    ]
                )
                Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
                zinkChoiceRow(
                    title: l.t("Đa luồng OpenGL Mesa (NVKZINK_GLTHREAD)", "Mesa OpenGL glthread (NVKZINK_GLTHREAD)"),
                    subtitle: l.t("Bật (1) tách luồng dựng lệnh OpenGL giúp tăng FPS Minecraft & game OpenGL.", "On (1) offloads OpenGL command dispatch to a worker thread for higher Minecraft/GL FPS."),
                    current: z.glthread,
                    key: "NVKZINK_GLTHREAD",
                    options: [
                        (nil, l.t("Mặc định (Tắt)", "Default (Off)")),
                        ("1", l.t("Bật (1)", "On (1)")),
                        ("0", l.t("Tắt (0)", "Off (0)"))
                    ]
                )
                Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
                zinkChoiceRow(
                    title: l.t("Bỏ kiểm tra lỗi GL thừa (NVKZINK_NO_ERROR)", "Mesa GL No-Error Context (NVKZINK_NO_ERROR)"),
                    subtitle: l.t("Bật (1) tạo ngữ cảnh OpenGL no-error giảm overhead CPU cho game (Minecraft / emulators).", "On (1) creates Mesa no-error OpenGL contexts to cut CPU validation overhead in games."),
                    current: z.noError,
                    key: "NVKZINK_NO_ERROR",
                    options: [
                        (nil, l.t("Mặc định (Tắt)", "Default (Off)")),
                        ("1", l.t("Bật (1)", "On (1)")),
                        ("0", l.t("Tắt (0)", "Off (0)"))
                    ]
                )
                Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
                zinkChoiceRow(
                    title: l.t("Đường xuất hình Zink (NVKZINK_PRESENT)", "Zink Present Path (NVKZINK_PRESENT)"),
                    subtitle: l.t("auto = tự chọn đường native CAMetalLayer nhanh nhất; cpu = đường dự phòng an toàn tối đa cho Small-BAR.", "auto = native CAMetalLayer VRAM copies; cpu = safest fallback on Small-BAR cards."),
                    current: z.presentMode,
                    key: "NVKZINK_PRESENT",
                    options: [
                        (nil, l.t("Mặc định (auto)", "Default (auto)")),
                        ("native", l.catalog("native")),
                        ("gpu", l.catalog("gpu")),
                        ("cpu", l.catalog("cpu"))
                    ]
                )
                Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
                zinkChoiceRow(
                    title: l.t("Tương thích OBS & Blackwell (NVKZINK_OBS_COMPAT)", "OBS & Blackwell Capture Compat (NVKZINK_OBS_COMPAT)"),
                    subtitle: l.t("Đồng bộ hoàn tất GPU trước khi xuất khung hình ngoài cho OBS và các dòng RTX 50 Blackwell.", "Waits for GPU completion before external frame publication (OBS & Blackwell compatibility)."),
                    current: z.obsCompat,
                    key: "NVKZINK_OBS_COMPAT",
                    options: [
                        (nil, l.t("Mặc định (Auto)", "Default (Auto)")),
                        ("1", l.t("Bật (1)", "On (1)")),
                        ("0", l.t("Tắt (0)", "Off (0)"))
                    ]
                )
                Rectangle().fill(NVTheme.hairline).frame(height: 1)
                HStack(alignment: .center, spacing: 10) {
                    Text(l.t("Ghi đè (launchctl setenv) chỉ ăn vào app mở MỚI. Minecraft: Quit hẳn launcher rồi mở lại, hoặc dán env vào mục Environment Variables của Prism / MultiMC / ATLauncher.",
                           "Overrides (launchctl setenv) reach only NEWLY launched apps. Minecraft: fully quit and reopen the launcher, or paste the env into Prism / MultiMC / ATLauncher Environment Variables."))
                        .font(.system(size: 11))
                        .foregroundStyle(NVTheme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button {
                        viewModel.copyZinkEnvForLaunchers()
                    } label: {
                        Label(l.t("Copy env cho launcher", "Copy env for launcher"), systemImage: "doc.on.doc")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(NVTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(NVTheme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    if z.hasAnyOverride {
                        Button {
                            Task { await viewModel.resetLiveZinkDefaults() }
                        } label: {
                            Text(l.t("Khôi phục mặc định Zink", "Reset Zink Defaults"))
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
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
        .disabled(available.isEmpty)
    }

    private func zinkChoiceRow(
        title: String,
        subtitle: String,
        current: String?,
        key: String,
        options: [(String?, String)]
    ) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(NVTheme.textPrimary)
                    StatusPill(text: l.t("Áp dụng ngay", "Instant"), tone: current == nil ? .neutral : .positive)
                }
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(NVTheme.textSecondary)
            }
            Spacer(minLength: 16)
            Picker("", selection: Binding<String>(
                get: { current ?? "__default__" },
                set: { next in
                    let val: String? = (next == "__default__") ? nil : next
                    Task { await viewModel.setLiveZinkEnv(key: key, value: val) }
                }
            )) {
                ForEach(options, id: \.1) { item in
                    Text(item.1).tag(item.0 ?? "__default__")
                }
            }
            .labelsHidden()
            .frame(width: 175)
            .disabled(viewModel.driver?.zinkKeys.contains(key) != true)
            .accessibilityLabel(title)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private func liveSysctlRow(title: String, subtitle: String, isOn: Bool, sysctlName: String) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(NVTheme.textPrimary)
                    StatusPill(text: l.t("Áp dụng ngay", "Instant"), tone: .positive)
                }
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(NVTheme.textSecondary)
            }
            Spacer(minLength: 16)
            Toggle(title, isOn: Binding(
                get: { isOn },
                set: { next in
                    Task { await viewModel.toggleLiveSysctl(name: sysctlName, enabled: next) }
                }
            ))
            .toggleStyle(CompactSwitchStyle())
            .disabled(viewModel.isApplying)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var dlssCapabilityLabel: String {
        let ver = viewModel.gpuInfo.dlssVersion.map { "v\($0)" } ?? "NGX"
        var caps = ["SR"]
        if viewModel.gpuInfo.dlssHasRayReconstruction { caps.append("RR") }
        if viewModel.gpuInfo.dlssHasFrameGen { caps.append("FG") }
        return "DLSS 4 \(ver) · \(caps.joined(separator: "+"))"
    }

    private var dlssRtLiveTestBanner: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if !viewModel.gpuInfo.hasTensorCores {
                        StatusPill(text: l.t("GTX · Không có Tensor/RT Core", "GTX · No Tensor/RT Cores"), tone: .neutral)
                    } else if viewModel.gpuInfo.dlssInstalled {
                        StatusPill(text: dlssCapabilityLabel, tone: .positive)
                    } else {
                        StatusPill(
                            text: l.t("RTX hỗ trợ DLSS · Chưa cài /Library/NullMoth/dlss", "DLSS Supported · /Library/NullMoth/dlss Missing"),
                            tone: .warning
                        )
                        .help(l.t("Chạy trong thư mục bộ cài driver: sudo ./install.sh --dlss=yes", "Run inside your driver installer folder: sudo ./install.sh --dlss=yes"))
                    }
                    StatusPill(
                        text: viewModel.gpuInfo.supportsRaytracing
                            ? l.t("Metal BVH RT: Sẵn sàng", "Metal BVH RT: Ready")
                            : l.t("Metal RT: Không hỗ trợ", "Metal RT: Unavailable"),
                        tone: viewModel.gpuInfo.supportsRaytracing ? .neutral : .warning
                    )
                }
                Text(l.t(
                    "Mở cảnh 3D thời gian thực kiểm chứng trực tiếp NVIDIA DLSS 4 (chia đôi màn hình) và phản chiếu/bóng đổ Metal BVH Ray Tracing.",
                    "Launch live 3D showcase to verify NVIDIA DLSS 4 split-screen upscaling and real Metal BVH Ray Tracing reflections & shadows."
                ))
                    .font(.system(size: 11.5))
                    .foregroundStyle(NVTheme.textSecondary)
            }

            Spacer(minLength: 10)

            HStack(spacing: 8) {
                Button {
                    viewModel.openGPUDemo(mode: .dlssSplit)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .semibold))
                        Text(l.t("Test DLSS 4", "Test DLSS 4"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(NVTheme.accent)
                    .padding(.horizontal, 11)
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
                    HStack(spacing: 5) {
                        Image(systemName: "rays")
                            .font(.system(size: 11, weight: .medium))
                        Text(l.t("Test Ray Tracing", "Test Ray Tracing"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(NVTheme.textPrimary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(NVTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(NVTheme.hairline, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(NVTheme.canvasBg.opacity(0.45))
    }

    private func settingsList(_ items: [SettingDescriptor]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, desc in
                ProSettingRow(descriptor: desc, viewModel: viewModel)
                if idx < items.count - 1 {
                    Rectangle().fill(NVTheme.hairline).frame(height: 1).padding(.leading, 16)
                }
            }
        }
    }
}

private struct LivePrezeroSysctlRow: View {
    @Bindable var viewModel: AppViewModel
    let isOn: Bool

    var body: some View {
        let l = viewModel.l10n
        let k = viewModel.kernel
        let statsText = (k.vramPrezeroHits + k.vramPrezeroMisses) > 0
            ? String(format: " (%.1f%% hit · %.0f MB pool)", k.vramPrezeroHitRatePct, k.vramPrezeroPoolMiB)
            : ""

        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(l.t("Pool Pre-Zero VRAM (debug.nvrmfb_vram_prezero)", "VRAM Pre-Zero Pool (debug.nvrmfb_vram_prezero)"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(NVTheme.textPrimary)
                    StatusPill(text: l.t("Áp dụng ngay", "Instant"), tone: .positive)
                }
                Text(l.t("Bật (1) = xóa trắng sẵn bề mặt VRAM chạy ngầm (v3.4+) giúp cấp phát surface tức thì\(statsText).", "On (1) = background VRAM surface pre-zeroing (v3.4+) for instant allocations\(statsText)."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(NVTheme.textSecondary)
            }
            Spacer(minLength: 16)
            Toggle(l.t("Pool Pre-Zero VRAM (debug.nvrmfb_vram_prezero)", "VRAM Pre-Zero Pool (debug.nvrmfb_vram_prezero)"), isOn: Binding(
                get: { isOn },
                set: { next in
                    Task { await viewModel.toggleLiveSysctl(name: "debug.nvrmfb_vram_prezero", enabled: next) }
                }
            ))
            .toggleStyle(CompactSwitchStyle())
            .disabled(viewModel.isApplying)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

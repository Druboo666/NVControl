import AppKit
import Foundation
import NVControlCore
import Observation
import ServiceManagement
import UniformTypeIdentifiers

enum SidebarTab: String, CaseIterable, Identifiable {
    case dashboard
    case display
    case performance
    case programs
    case system

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .dashboard: return "gauge.with.dots.needle.67percent"
        case .display: return "display"
        case .performance: return "slider.horizontal.3"
        case .programs: return "square.grid.2x2.fill"
        case .system: return "wrench.and.screwdriver.fill"
        }
    }
}

enum ChartMetric: String, CaseIterable, Identifiable {
    case temp
    case power
    case util
    case wired

    var id: String { rawValue }
}

enum MenuBarDisplayMode: String, CaseIterable, Identifiable {
    case tempAndUtil
    case tempAndPower
    case tempOnly
    case iconOnly

    var id: String { rawValue }
}

enum TelemetryPollMode: String, CaseIterable, Identifiable {
    case fast
    case balanced
    case eco
    case onDemand

    var id: String { rawValue }

    var activeSysctlSeconds: Double {
        switch self {
        case .fast: return 1.5
        case .balanced: return 2.5
        case .eco: return 5.0
        case .onDemand: return 2.5
        }
    }

    var activeSmiSeconds: Double {
        switch self {
        case .fast: return 2.0
        case .balanced: return 4.0
        case .eco: return 8.0
        case .onDemand: return 4.0
        }
    }
}

@MainActor
@Observable
final class AppViewModel {
    private static let menuModeKey = "NVControl.menuBarMode"
    private static let pollModeKey = "NVControl.pollMode"
    private static let autoUpdateKey = "NVControl.autoCheckUpdates"
    private static let lastUpdateCheckKey = "NVControl.lastUpdateCheckTimestamp"
    private static let autoUpdateIntervalSec: TimeInterval = 12 * 3600

    var selectedTab: SidebarTab = .dashboard {
        didSet {
            guard selectedTab != oldValue else { return }
            if oldValue == .system {
                systemPageTask?.cancel()
                systemPageTask = nil
                counterInterval = CounterInterval()
            }
            if selectedTab == .performance {
                Task { await loadShaderCacheSizeIfNeeded() }
            } else if selectedTab == .system {
                systemPageTask = Task { [weak self] in
                    await self?.loadSystemDiagnosticsIfNeeded()
                }
            }
        }
    }
    var selectedChart: ChartMetric = .temp
    var performanceSearchText: String = ""

    var language: AppLanguage {
        didSet {
            guard language != oldValue else { return }
            UserDefaults.standard.set(language.rawValue, forKey: AppLanguage.preferenceKey)
            onLanguageChange?()
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("io.github.geekaudio.NVControl.prefsChanged"),
                object: language.rawValue,
                userInfo: nil,
                deliverImmediately: true
            )
        }
    }

    @ObservationIgnored var onLanguageChange: (() -> Void)?

    var menuBarMode: MenuBarDisplayMode {
        didSet {
            UserDefaults.standard.set(menuBarMode.rawValue, forKey: Self.menuModeKey)
            pushMenuBarUpdateIfNeeded()
            updatePollingActivity()
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("io.github.geekaudio.NVControl.prefsChanged"),
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
        }
    }

    var pollMode: TelemetryPollMode {
        didSet {
            UserDefaults.standard.set(pollMode.rawValue, forKey: Self.pollModeKey)
            pushMenuBarUpdateIfNeeded()
            if shouldPollTelemetry {
                startPolling()
            } else {
                stop()
            }
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("io.github.geekaudio.NVControl.prefsChanged"),
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
        }
    }

    var isMainWindowVisible: Bool = true {
        didSet {
            guard isMainWindowVisible != oldValue else { return }
            if !isMainWindowVisible { counterInterval = CounterInterval() }
            pushMenuBarUpdateIfNeeded()
            updatePollingActivity()
        }
    }

    var isPopoverVisible: Bool = false {
        didSet {
            guard isPopoverVisible != oldValue else { return }
            pushMenuBarUpdateIfNeeded()
            updatePollingActivity()
        }
    }

    var showMenuBarTemp: Bool {
        get { menuBarMode != .iconOnly }
        set { menuBarMode = newValue ? .tempAndUtil : .iconOnly }
    }

    var launchAtLoginEnabled: Bool = false

    // Software Update state (zero idle network spam — auto-checks at most once every 12h)
    var autoCheckUpdates: Bool {
        didSet { UserDefaults.standard.set(autoCheckUpdates, forKey: Self.autoUpdateKey) }
    }
    var isCheckingUpdates: Bool = false
    private(set) var isInstallingUpdate = false
    var restartForUpdate: (@MainActor @Sendable () async throws -> Void)?
    var availableUpdate: ReleaseInfo? = nil
    private var updateStatus: ((L10n) -> String)?
    var updateStatusMessage: String? { updateStatus?(l10n) }
    var updateBannerDismissed: Bool = false

    var currentVersionString: String {
        UpdateChecker.currentBundleVersion().description
    }

    var l10n: L10n { L10n(lang: language) }

    // Hardware & static snapshots
    var gpuInfo: GpuHardwareInfo = GpuHardwareInfo()
    var menuSensors = MenuSensors()
    private var requestedMenuPreset: String?
    var displays: [DisplayInfo] = []
    var loadedKexts: [LoadedKextInfo] = []
    var binaries: [DriverBinaryInfo] = []
    var backups: [BackupEntry] = []
    var shaderCacheBytes: Int64 = 0
    var smiPath: String? = nil

    // Live telemetry
    var smi: SmiSnapshot = SmiSnapshot()
    var kernel: KernelTelemetry = KernelTelemetry()
    var liveControls: LiveKernelControls = LiveKernelControls()
    var liveZink: LiveZinkControls = LiveZinkControls()
    var zinkDefaults: ZinkDriverDefaults = ZinkDriverDefaults()
    var gameModeStatus: NullMothGameModeStatus = NullMothGameModeStatus()
    var isTogglingGameMode: Bool = false
    var s3Status: S3SleepStatus = S3SleepStatus()
    var isUpdatingS3Pmset: Bool = false
    var isInstallingS3Kexts: Bool = false
    var s3InstallError: (any Error)?
    private var s3InstallStage: S3KextInstallStage?
    private var s3InstallTask: Task<Void, Never>?

    var s3InstallStageText: String? {
        s3InstallStage.map { l10n.s3InstallStatus($0, version: s3Status.driverReleaseKey, progress: s3InstallProgress) }
    }

    var s3InstallProgress: Double? {
        switch s3InstallStage {
        case let .downloading(received, total, _) where total > 0:
            return min(1, max(0, Double(received) / Double(total)))
        case .verifyingChecksum:
            return 1
        default:
            return nil
        }
    }

    var s3InstallErrorDetail: String? {
        s3InstallError.map { l10n.errorDetail($0) }
    }

    var macOSSmoothness: MacOSUISmoothnessStatus = MacOSUISmoothnessStatus()
    var isUpdatingMacOSSmoothness: Bool = false
    var liveColorTone: LiveColorTone = LiveColorTone()
    var history: [TelemetrySample] = []

    // Config state
    private(set) var driver: DriverSettings?
    private var reloadID = 0
    @ObservationIgnored private var systemPageTask: Task<Void, Never>?
    private var isReloading = false
    var rawConfText: String = ""
    var rawBootArgs: String = ""
    var savedValues: [String: String] = [:]
    var draftValues: [String: String?] = [:]
    private(set) var cachedPlan: ApplyPlan? = nil

    // UI state
    var showReviewSheet: Bool = false
    var isApplying: Bool = false
    var hasLoadedSystemDiagnostics: Bool = false
    private let evidenceReader = VTDEvidenceReader()
    private(set) var vtd: VTDDiagnostics?
    private(set) var counterInterval = CounterInterval()
    private(set) var displayModeDescriptions: [String] = []
    var hasLoadedShaderCacheSize: Bool = false
    private var bannerText: ((L10n) -> String)?
    var bannerMessage: String? { bannerText?(l10n) }
    private(set) var bannerIsError = false

    private var telemetryTask: Task<Void, Never>?
    private var smiTask: Task<Void, Never>?
    private var latestRusdSnap: SmiSnapshot?
    private var rusdConsecutiveFailures: Int = 0
    private var demoProcess: Process?
    private var demoProcessMode: GPUDemoMode?
    private var appIconCache: [String: NSImage?] = [:]
    private var lastMenuBarLabel: String?
    var onMenuBarUpdate: ((String) -> Void)?

    init(language: AppLanguage = .preferred) {
        self.language = language

        if let savedMenu = UserDefaults.standard.string(forKey: Self.menuModeKey),
           let parsedMenu = MenuBarDisplayMode(rawValue: savedMenu) {
            self.menuBarMode = parsedMenu
        } else {
            self.menuBarMode = .tempAndUtil
        }

        if let savedPoll = UserDefaults.standard.string(forKey: Self.pollModeKey),
           let parsedPoll = TelemetryPollMode(rawValue: savedPoll) {
            self.pollMode = parsedPoll
        } else {
            self.pollMode = .balanced
        }

        if UserDefaults.standard.object(forKey: Self.autoUpdateKey) != nil {
            self.autoCheckUpdates = UserDefaults.standard.bool(forKey: Self.autoUpdateKey)
        } else {
            self.autoCheckUpdates = true
        }

        self.launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
    }

    var isRunningFromApplications: Bool {
        Bundle.main.bundlePath.hasPrefix("/Applications/")
    }

    var isActivelyDisplayed: Bool {
        isMainWindowVisible || isPopoverVisible
    }

    var shouldPollTelemetry: Bool {
        if isActivelyDisplayed { return true }
        return menuBarMode != .iconOnly && pollMode != .onDemand
    }

    func canEdit(_ id: String) -> Bool {
        driver?.supportedIDs.contains(id) == true && !isApplying && !isTogglingGameMode && !isInstallingS3Kexts
    }

    func canSelect(_ preset: PerformancePreset) -> Bool {
        preset.values.allSatisfy { id, value in
            canEdit(id) || (value == nil && savedValues[id] == nil)
        } && driver?.conf != nil && preset.values.keys.contains(where: canEdit)
    }

    var presets: [PerformancePreset] {
        DriverPresets.all(
            for: gpuInfo.architecture,
            isSmallBar: gpuInfo.isSmallBar,
            hasTensorCores: gpuInfo.hasTensorCores
        )
    }

    var currentPlan: ApplyPlan? {
        cachedPlan
    }

    var pendingChanges: [PendingChange] {
        cachedPlan?.changes ?? []
    }

    var hasPendingChanges: Bool {
        !(cachedPlan?.isEmpty ?? true)
    }

    private func rebuildPlanCache() {
        cachedPlan = try? ConfigEngine.buildPlan(
            desiredValues: draftValues,
            currentConfText: rawConfText,
            currentBootArgs: rawBootArgs
        )
    }

    private func pushMenuBarUpdateIfNeeded() {
        let label = menuBarLabel
        if label != lastMenuBarLabel {
            lastMenuBarLabel = label
            onMenuBarUpdate?(label)
        }
    }

    var menuBarLabel: String {
        if !shouldPollTelemetry {
            return ""
        }
        switch menuBarMode {
        case .iconOnly:
            return ""
        case .tempOnly:
            return smi.temperatureC.map { String(format: "%.0f°", $0) } ?? "GPU"
        case .tempAndPower:
            if let temp = smi.temperatureC, let power = smi.powerW {
                return String(format: "%.0f° %.0fW", temp, power)
            }
            return smi.temperatureC.map { String(format: "%.0f°", $0) } ?? "GPU"
        case .tempAndUtil:
            if let temp = smi.temperatureC {
                if let util = smi.gpuUtilPct {
                    return String(format: "%.0f° %d%%", temp, util)
                }
                return String(format: "%.0f°", temp)
            }
            if kernel.wiredPages > 0 {
                return String(format: "%.0fM", kernel.wiredMiB)
            }
            return "GPU"
        }
    }

    /// The short-lived menu panel needs neither the system diagnostics nor the
    /// main window's polling loops. SwiftUI cancels these tasks on dismissal.
    func loadMenuPresets() async {
        let snapshot = await DriverSettings.read(gpu: gpuInfo)
        guard !Task.isCancelled else { return }
        driver = snapshot
        savedValues = snapshot.overrides
    }

    func pollMenuSensors() async {
        var sampler = MenuSensorSampler(helper: SystemAccess.locateSmiBinary())
        while !Task.isCancelled {
            let readings = await sampler.sample(for: gpuInfo)
            guard !Task.isCancelled else { return }
            if menuSensors != readings { menuSensors = readings }
            if smi != readings.sample { smi = readings.sample }
            let current = SystemAccess.readKernelTelemetry()
            if kernel != current { kernel = current }
            do { try await Task.sleep(for: .seconds(pollMode.activeSysctlSeconds)) }
            catch { break }
        }
    }

    func requestMenuPreset(_ id: String) {
        guard let preset = presets.prefix(3).first(where: { $0.id == id }) else { return }
        if isReloading || driver == nil {
            requestedMenuPreset = id
            return
        }
        guard !showReviewSheet, !isInstallingUpdate, !hasPendingChanges, canSelect(preset) else {
            showToast(isError: true) {
                $0.t("Không thể chọn cấu hình nhanh. Hãy kiểm tra các thay đổi và trình điều khiển.",
                     "Quick preset unavailable. Check pending changes and driver support.")
            }
            return
        }
        selectedTab = .dashboard
        applyPreset(preset)
        if hasPendingChanges { showReviewSheet = true }
    }

    func start() {
        gpuInfo = SystemAccess.readGpuHardwareInfo()
        smiPath = SystemAccess.locateSmiBinary()
        let initialIokit = SystemAccess.readIOKitGpuTelemetry()
        if initialIokit.available {
            smi = initialIokit
        }
        refreshDisplays()
        Task {
            await reloadConfigAndSystem()
        }
        updatePollingActivity()
        scheduleAutoUpdateCheckIfDue()
    }

    private func scheduleAutoUpdateCheckIfDue() {
        guard autoCheckUpdates else { return }
        let lastTs = UserDefaults.standard.double(forKey: Self.lastUpdateCheckKey)
        let nowTs = Date().timeIntervalSince1970
        guard lastTs <= 0 || (nowTs - lastTs) >= Self.autoUpdateIntervalSec else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            await self?.checkForUpdates(manual: false)
        }
    }

    func checkForUpdates(manual: Bool) async {
        guard !isCheckingUpdates, !isInstallingUpdate else { return }
        isCheckingUpdates = true
        defer { isCheckingUpdates = false }

        let result = await UpdateChecker.checkLatestRelease()
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastUpdateCheckKey)

        switch result {
        case let .updateAvailable(_, release):
            availableUpdate = release
            updateBannerDismissed = false
            let version = release.version
            updateStatus = { $0.t("Có bản cập nhật mới v\(version)", "Update v\(version) is available") }
        case let .upToDate(current, _):
            availableUpdate = nil
            updateStatus = { $0.t("Bạn đang dùng bản mới nhất (v\(current))", "Up to date (v\(current))") }
            if manual {
                showToast { l10n in
                    l10n.t("NVControl v\(current.description) đã là phiên bản mới nhất.",
                           "NVControl v\(current.description) is already up to date.")
                }
            }
        case let .failed(reason):
            if manual {
                updateStatus = { $0.t("Không kiểm tra được cập nhật", "Update check failed") }
                showToast(isError: true) { l10n in
                    l10n.t("Không kiểm tra được bản cập nhật: \(reason)",
                           "Unable to check for updates: \(reason)")
                }
            }
        }
    }

    var updateBlockedReason: String? { updateBlock?(l10n) }

    private var updateBlock: ((L10n) -> String)? {
        if hasPendingChanges {
            return { $0.t("Hãy lưu hoặc hủy các thay đổi trước khi cập nhật.", "Apply or discard your changes before updating.") }
        }
        if isApplying || isInstallingS3Kexts || isUpdatingS3Pmset || isTogglingGameMode ||
            isUpdatingMacOSSmoothness || showReviewSheet || demoProcess?.isRunning == true {
            return { $0.t("Hãy đợi thao tác hiện tại hoàn tất rồi cập nhật.", "Finish the current task before updating.") }
        }
        return nil
    }

    func installUpdate() async {
        guard !isInstallingUpdate, !isCheckingUpdates, let release = availableUpdate, let restartForUpdate else { return }
        if let reason = updateBlock {
            showToast(isError: true, reason)
            return
        }
        dismissToast()
        isInstallingUpdate = true
        updateBannerDismissed = false
        defer { isInstallingUpdate = false }
        do {
            try await AppUpdater.install(release, restart: restartForUpdate)
            NSApp.terminate(nil)
        } catch {
            let failure = error as? AppUpdateError
            updateStatus = { $0.updateFailure(failure) }
            showToast(isError: true) { $0.updateFailure(failure) }
        }
    }

    func openUpdateReleaseNotes() {
        guard let release = availableUpdate else { return }
        NSWorkspace.shared.open(release.htmlURL)
    }

    func stop() {
        telemetryTask?.cancel()
        smiTask?.cancel()
        telemetryTask = nil
        smiTask = nil
    }

    private var shouldPollRusdSmi: Bool {
        guard smiPath != nil else { return false }
        if isActivelyDisplayed { return true }
        return menuBarMode == .tempAndPower && pollMode != .onDemand
    }

    private func updatePollingActivity() {
        if !shouldPollTelemetry {
            stop()
            return
        }
        if !shouldPollRusdSmi, smiTask != nil {
            smiTask?.cancel()
            smiTask = nil
        }
        if telemetryTask == nil || (shouldPollRusdSmi && smiTask == nil) {
            startPolling()
        }
    }

    private func startPolling() {
        telemetryTask?.cancel()
        smiTask?.cancel()

        telemetryTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let gpuID = self.gpuInfo.nvrmRegistryID
                let sampleDisplay = self.isMainWindowVisible && self.selectedTab == .system && gpuID != nil
                let (k, iokit) = await Task.detached(priority: .utility) {
                    (SystemAccess.readKernelTelemetry(includeDisplayCounters: sampleDisplay), SystemAccess.readIOKitGpuTelemetry())
                }.value
                guard !Task.isCancelled else { return }
                if sampleDisplay && self.isMainWindowVisible && self.selectedTab == .system && gpuID == self.gpuInfo.nvrmRegistryID {
                    self.counterInterval.record(k.displayCounters, at: ProcessInfo.processInfo.systemUptime,
                                                kexts: self.loadedKexts, policy: k.displayPolicy)
                }
                if self.isMainWindowVisible && self.selectedTab == .performance {
                    let controls = SystemAccess.readLiveKernelControls()
                    if controls != self.liveControls { self.liveControls = controls }
                }
                if self.kernel != k {
                    self.kernel = k
                }
                if self.shouldPollRusdSmi, let rusd = self.latestRusdSnap, rusd.available {
                    let merged = rusd.merged(withFallback: iokit)
                    if self.smi != merged {
                        self.smi = merged
                    }
                } else if self.smi != iokit {
                    self.smi = iokit
                }
                if self.isMainWindowVisible {
                    self.appendHistorySample()
                    if let driver = self.driver, await Task.detached(priority: .utility, operation: {
                        driver.installationChanged()
                    }).value {
                        await self.refreshInstalledDriver()
                    }
                }
                self.pushMenuBarUpdateIfNeeded()
                let interval = self.isActivelyDisplayed
                    ? self.pollMode.activeSysctlSeconds
                    : max(self.pollMode.activeSysctlSeconds * 2.5, 5.0)
                try? await Task.sleep(for: .seconds(interval))
            }
        }

        if shouldPollRusdSmi {
            smiTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    let snap = await SystemAccess.pollSmi(smiPath: self.smiPath, gpuIndex: 0)
                    guard !Task.isCancelled else { return }
                    if snap.source == .rusd {
                        self.rusdConsecutiveFailures = 0
                        self.latestRusdSnap = snap
                        if self.smi != snap {
                            self.smi = snap
                        }
                    } else {
                        self.rusdConsecutiveFailures += 1
                        self.latestRusdSnap = nil
                        if self.smi != snap {
                            self.smi = snap
                        }
                    }
                    self.pushMenuBarUpdateIfNeeded()
                    let baseInterval = self.isActivelyDisplayed
                        ? self.pollMode.activeSmiSeconds
                        : max(self.pollMode.activeSmiSeconds * 2.0, 6.0)
                    let interval = self.rusdConsecutiveFailures >= 3 ? max(baseInterval, 30.0) : baseInterval
                    try? await Task.sleep(for: .seconds(interval))
                }
            }
        } else {
            smiTask = nil
        }
    }

    private func appendHistorySample() {
        if history.count >= 60 { history.removeFirst(history.count - 59) }
        history.append(TelemetrySample(smi: smi, kernel: kernel))
    }

    func refreshDisplays() {
        displays = NSScreen.screens.enumerated().map { idx, screen in
            let scale = Double(screen.backingScaleFactor)
            let pxW = Int((screen.frame.width * screen.backingScaleFactor).rounded())
            let pxH = Int((screen.frame.height * screen.backingScaleFactor).rounded())
            let edr = Double(screen.maximumPotentialExtendedDynamicRangeColorComponentValue)
            let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            let did = num?.uint32Value ?? 0
            let modes = did != 0 ? LiveDisplayControl.availableModes(for: did) : []
            return DisplayInfo(
                id: "\(idx)-\(screen.localizedName)",
                displayID: did,
                name: screen.localizedName,
                pixelWidth: pxW,
                pixelHeight: pxH,
                scaleFactor: scale,
                refreshHz: screen.maximumFramesPerSecond,
                supportsEDR: edr > 1.05,
                maxEDRHeadroom: edr,
                availableModes: modes
            )
        }
        displayModeDescriptions = displays.compactMap { display in
            guard let mode = CGDisplayCopyDisplayMode(display.displayID) else { return nil }
            let hz = mode.refreshRate > 0 ? mode.refreshRate.formatted(.number.precision(.fractionLength(0...3))) : "—"
            return "\(mode.pixelWidth) × \(mode.pixelHeight) @ \(hz) Hz"
        }
    }

    func applyLiveDisplayMode(displayID: UInt32, option: DisplayModeOption) {
        guard displayID != 0 else { return }
        if LiveDisplayControl.applyDisplayMode(displayID: displayID, option: option) {
            refreshDisplays()
            showToast { l10n in
                l10n.t("Đã chuyển ngay sang \(option.resolutionLabel) · \(option.refreshHz) Hz (không cần reboot).",
                       "Switched live to \(option.resolutionLabel) · \(option.refreshHz) Hz (no reboot).")
            }
        } else {
            showToast(isError: true) { $0.t("Không thể chuyển chế độ hiển thị này.", "Failed to switch display mode.") }
        }
    }

    func updateLiveColorTone(_ tone: LiveColorTone) {
        liveColorTone = tone
        LiveDisplayControl.applyLiveColorTone(tone)
    }

    func resetLiveColorTone() {
        liveColorTone = LiveColorTone()
        LiveDisplayControl.resetColorTone()
        showToast { $0.t("Đã khôi phục LUT màu mặc định của màn hình.", "Restored default display ColorSync LUT.") }
    }

    func toggleLiveSysctl(name: String, enabled: Bool) async {
        isApplying = true
        defer { isApplying = false }
        do {
            try await SystemAccess.setLiveSysctl(name: name, value: enabled ? 1 : 0)
            liveControls = SystemAccess.readLiveKernelControls()
            kernel = SystemAccess.readKernelTelemetry()
            showToast { l10n in
                l10n.t("Đã áp dụng ngay \(name)=\(enabled ? 1 : 0) (không cần reboot).",
                       "Applied \(name)=\(enabled ? 1 : 0) live (no reboot).")
            }
        } catch let err as SystemCommandError where err == .cancelledByUser {
            liveControls = SystemAccess.readLiveKernelControls()
            showToast { $0.t("Đã hủy thay đổi sysctl trực tiếp.", "Cancelled live sysctl change.") }
        } catch {
            liveControls = SystemAccess.readLiveKernelControls()
            showError(error, "无法更改实时内核设置", "Could not change the live kernel setting")
        }
    }

    func setLiveZinkEnv(key: String, value: String?) async {
        guard driver?.zinkKeys.contains(key) == true else { return }
        do {
            try await SystemAccess.setLiveZinkEnv(key: key, value: value)
            liveZink = await SystemAccess.readLiveZinkControls()
            let assignment = value.map { "\(key)=\($0)" }
            showToast { l10n in
                let desc = assignment ?? l10n.t("\(key) (Mặc định)", "\(key) (Default)")
                return l10n.t("Đã áp dụng ngay \(desc) cho các app OpenGL/Zink mở mới (không cần reboot).",
                              "Applied \(desc) live for newly launched OpenGL/Zink apps (no reboot).")
            }
        } catch {
            liveZink = await SystemAccess.readLiveZinkControls()
            showError(error, "无法更改 OpenGL/Zink 设置", "Could not change the OpenGL/Zink setting")
        }
    }

    func copyZinkEnvForLaunchers() {
        let lines = liveZink.envLines
        guard !lines.isEmpty else {
            showToast { l10n in
                l10n.t("Chưa có ghi đè nào: driver đang dùng mặc định của nó, launcher không cần thêm env.",
                       "No overrides set: the driver uses its own defaults, so the launcher needs no extra env.")
            }
            return
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(lines.joined(separator: "\n"), forType: .string)
        showToast { l10n in
            l10n.t("Đã copy \(lines.count) biến env. Dán vào Environment Variables của Prism / MultiMC / ATLauncher (hoặc Quit hẳn launcher rồi mở lại).",
                   "Copied \(lines.count) env vars. Paste into Prism / MultiMC / ATLauncher Environment Variables (or fully quit and reopen the launcher).")
        }
    }

    func resetLiveZinkDefaults() async {
        do {
            try await SystemAccess.resetAllLiveZinkEnv()
            liveZink = await SystemAccess.readLiveZinkControls()
            showToast { l10n in
                l10n.t("Đã xóa toàn bộ ghi đè OpenGL/Zink về mặc định driver.",
                       "Cleared all live OpenGL/Zink overrides back to driver defaults.")
            }
        } catch {
            liveZink = await SystemAccess.readLiveZinkControls()
            showError(error, "无法恢复 OpenGL/Zink 默认值", "Could not reset the OpenGL/Zink defaults")
        }
    }

    func applyZinkTuringAntiFlicker() async {
        do {
            try await SystemAccess.setLiveZinkEnvBatch([
                ("NVKZINK_SKIP_FLUSH_EVERY", "1"),
                ("NVKZINK_ASYNC_PRESENT", "0"),
                ("NULLMOTH_PRESENT_MAILBOX", "0")
            ])
            liveZink = await SystemAccess.readLiveZinkControls()
            showToast { l10n in
                l10n.t("Đã bật bộ chống nháy OpenGL cho Turing / Small-BAR (SKIP_FLUSH=1, ASYNC=0, MAILBOX=0). Mở lại game/app OpenGL để áp dụng.",
                       "Enabled Turing / Small-BAR OpenGL anti-flicker (SKIP_FLUSH=1, ASYNC=0, MAILBOX=0). Relaunch OpenGL apps to apply.")
            }
        } catch {
            liveZink = await SystemAccess.readLiveZinkControls()
            showError(error, "无法启用 OpenGL 防闪烁", "Could not enable the OpenGL anti-flicker settings")
        }
    }

    func applyZinkBoostFPS() async {
        do {
            try await SystemAccess.setLiveZinkEnvBatch([
                ("NVKZINK_SKIP_FLUSH_EVERY", nil),
                ("NVKZINK_ASYNC_PRESENT", nil),
                ("NULLMOTH_PRESENT_MAILBOX", nil),
                ("NVKZINK_GLTHREAD", "1"),
                ("NVKZINK_NO_ERROR", "1"),
                ("NVKZINK_PRESENT", "native")
            ])
            liveZink = await SystemAccess.readLiveZinkControls()
            showToast { l10n in
                l10n.t("Đã bật tối ưu FPS OpenGL (glthread=1, no_error=1, present=native). Mở lại Minecraft/app OpenGL để áp dụng.",
                       "Enabled OpenGL FPS boost (glthread=1, no_error=1, present=native). Relaunch Minecraft/OpenGL apps to apply.")
            }
        } catch {
            liveZink = await SystemAccess.readLiveZinkControls()
            showError(error, "无法启用 OpenGL 帧率优化", "Could not enable the OpenGL FPS settings")
        }
    }

    func applySafeS3Pmset() async {
        guard !isUpdatingS3Pmset else { return }
        isUpdatingS3Pmset = true
        defer { isUpdatingS3Pmset = false }
        do {
            try await SystemAccess.applySafeS3Pmset()
            s3Status = await SystemAccess.readS3SleepStatus(bootArgs: rawBootArgs)
            showToast { l10n in
                l10n.t("Đã tối ưu pmset cho Sleep S3 (hibernatemode=0, standby=0, autopoweroff=0, powernap=0).",
                       "Optimized pmset for S3 Sleep (hibernatemode=0, standby=0, autopoweroff=0, powernap=0).")
            }
        } catch {
            showError(error, "无法优化 S3 睡眠设置", "Could not optimize S3 sleep settings")
        }
    }

    func restoreDefaultPmset() async {
        guard !isUpdatingS3Pmset else { return }
        isUpdatingS3Pmset = true
        defer { isUpdatingS3Pmset = false }
        do {
            try await SystemAccess.restoreDefaultPmset()
            s3Status = await SystemAccess.readS3SleepStatus(bootArgs: rawBootArgs)
            showToast { l10n in
                l10n.t("Đã khôi phục pmset về mặc định macOS (hibernatemode=3, standby=1, autopoweroff=1).",
                       "Restored macOS default pmset (hibernatemode=3, standby=1, autopoweroff=1).")
            }
        } catch {
            showError(error, "无法恢复默认电源设置", "Could not restore default power settings")
        }
    }

    func applyMacOSUISmoothness() async {
        guard !isUpdatingMacOSSmoothness else { return }
        isUpdatingMacOSSmoothness = true
        defer { isUpdatingMacOSSmoothness = false }
        do {
            try await SystemAccess.applyMacOSUISmoothness()
            macOSSmoothness = SystemAccess.readMacOSUISmoothnessStatus()
            showToast { l10n in
                l10n.t("Đã tối ưu độ mượt giao diện macOS (Dock, Finder, hiệu ứng cửa sổ & QuickLook) và khởi động lại Dock/Finder.",
                       "Applied macOS UI smoothness tweaks (Dock, Finder, window animations & QuickLook) and restarted Dock/Finder.")
            }
        } catch {
            showError(error, "无法应用 macOS 界面流畅度设置", "Could not apply macOS UI smoothness settings")
        }
    }

    func restoreMacOSUIDefaults() async {
        guard !isUpdatingMacOSSmoothness else { return }
        isUpdatingMacOSSmoothness = true
        defer { isUpdatingMacOSSmoothness = false }
        do {
            try await SystemAccess.restoreMacOSUIDefaults()
            macOSSmoothness = SystemAccess.readMacOSUISmoothnessStatus()
            showToast { l10n in
                l10n.t("Đã khôi phục hiệu ứng Dock, Finder và cửa sổ về mặc định macOS.",
                       "Restored Dock, Finder, and window animations to macOS defaults.")
            }
        } catch {
            showError(error, "无法恢复 macOS 默认界面设置", "Could not restore the default macOS UI settings")
        }
    }

    func installMatchingS3Kexts() async {
        guard !isInstallingS3Kexts, driver?.bootArgs != nil, !hasPendingChanges else { return }
        s3InstallTask?.cancel()
        s3InstallError = nil
        isInstallingS3Kexts = true
        let ver = s3Status.driverReleaseKey
        s3InstallStage = .checkingRelease

        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isInstallingS3Kexts = false
                self.s3InstallStage = nil
                self.s3InstallTask = nil
            }
            do {
                let result = try await S3KextInstaller.downloadVerifyAndInstall(
                    driverVersion: ver,
                    currentBootArgs: self.rawBootArgs,
                    enableBootArgIfMissing: true,
                    onProgress: { [weak self] stage in
                        Task { @MainActor [weak self] in
                            guard let self, self.isInstallingS3Kexts else { return }
                            self.s3InstallStage = stage
                            if stage == .installingPrivileged {
                                NSApp.activate(ignoringOtherApps: true)
                            }
                        }
                    }
                )
                await self.reloadConfigAndSystem()
                if result.alreadyPatched && !result.bootArgAdded {
                    self.showToast { l10n in
                        l10n.t("Bộ kext S3 (\(result.releaseTag)) đã được cài sẵn và nvrms3fix đã bật.",
                               "S3 kexts (\(result.releaseTag)) are already installed and nvrms3fix is active.")
                    }
                } else {
                    let argNoteVi = result.bootArgAdded ? " và tự bật nvrms3fix=1" : ""
                    let argNoteEn = result.bootArgAdded ? " and enabled nvrms3fix=1" : ""
                    self.showToast { l10n in
                        l10n.t("Đã cài xong NVRM.kext + NVRMFB.kext (\(result.releaseTag)) vào AuxKC\(argNoteVi). Khởi động lại máy để kích hoạt Sleep S3.",
                               "Installed NVRM.kext + NVRMFB.kext (\(result.releaseTag)) into AuxKC\(argNoteEn). Reboot to activate S3 wake recovery.")
                    }
                }
            } catch is CancellationError {
                self.showToast { $0.t("Đã hủy tải/cài Kext S3.", "Cancelled S3 kext download/installation.") }
            } catch {
                self.s3InstallError = error
                self.showError(error, "无法安装 S3 Kext", "Could not install the S3 kexts")
            }
        }
        s3InstallTask = task
        await task.value
    }

    func cancelS3KextInstall() {
        s3InstallTask?.cancel()
    }

    func copyS3InstallError() {
        guard let detail = s3InstallErrorDetail, !detail.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(detail, forType: .string)
        showToast { $0.t("Đã copy chi tiết lỗi.", "Copied error details.") }
    }

    func setNullMothGameModeEnabled(_ enabled: Bool) async {
        guard canEdit("game-priority"), canEdit("game-lower-bg"), !hasPendingChanges else { return }
        isTogglingGameMode = true
        defer { isTogglingGameMode = false }
        do {
            guard (try? String(contentsOfFile: DriverCatalog.confPath, encoding: .utf8)) == rawConfText else {
                await reloadConfigAndSystem()
                showToast(isError: true) { $0.configChanged }
                return
            }
            try await SystemAccess.setNullMothGameModeEnabled(enabled, currentConfText: rawConfText)
            await reloadConfigAndSystem()
            let expected: String? = enabled ? nil : "0"
            guard driver?.conf != nil, gameModeStatus.daemonLoaded == enabled, (enabled || !gameModeStatus.indicatorLoaded),
                  savedValues["game-priority"] == expected, savedValues["game-lower-bg"] == expected else {
                showToast(isError: true) { $0.notVerified }
                return
            }
            showToast { l10n in
                enabled
                    ? l10n.t("Đã bật lại NullMoth Game Mode (daemon + indicator) và khôi phục mặc định GPU priority trong nvrm610.conf.",
                             "Enabled NullMoth Game Mode (daemon + indicator) and restored default GPU priority in nvrm610.conf.")
                    : l10n.t("Đã tắt hoàn toàn NullMoth Game Mode (dừng daemon + indicator, khôi phục process và đặt NVMTL_GAME_GPU_PRIORITY=0 / NVMTL_GAME_LOWER_BACKGROUND=0).",
                             "Disabled NullMoth Game Mode (stopped daemon + indicator, restored processes, and set NVMTL_GAME_GPU_PRIORITY=0 / NVMTL_GAME_LOWER_BACKGROUND=0).")
            }
        } catch let err as SystemCommandError where err == .cancelledByUser {
            gameModeStatus = await SystemAccess.readNullMothGameModeStatus()
            showToast { $0.t("Đã hủy thay đổi NullMoth Game Mode.", "Cancelled NullMoth Game Mode change.") }
        } catch {
            await reloadConfigAndSystem(keepEdits: true)
            showError(error, "无法更改 NullMoth 游戏模式", "Could not change NullMoth Game Mode")
        }
    }

    func refreshInstalledDriver() async {
        guard driver != nil, !isReloading, !isApplying, !isTogglingGameMode, !isInstallingS3Kexts,
              !showReviewSheet else { return }
        await reloadConfigAndSystem(keepEdits: true)
    }

    func reloadConfigAndSystem(keepEdits: Bool = false) async {
        reloadID += 1
        let request = reloadID
        isReloading = true
        defer {
            if request == reloadID {
                isReloading = false
                if let id = requestedMenuPreset {
                    requestedMenuPreset = nil
                    requestMenuPreset(id)
                }
            }
        }
        if driver != nil {
            let currentGPU = SystemAccess.readGpuHardwareInfo()
            if currentGPU.nvrmRegistryID != gpuInfo.nvrmRegistryID {
                vtd = nil
                counterInterval = CounterInterval()
            }
            gpuInfo = currentGPU
            let path = SystemAccess.locateSmiBinary()
            if smiPath != path {
                smiPath = path
                updatePollingActivity()
            }
        }
        // Defer heavy System-tab binary SHA-256 hashing, backup scanning, and shader cache traversal
        // until the user actually visits the Performance or System tabs.
        async let controls = Task.detached(priority: .utility) {
            (SystemAccess.readLiveKernelControls(), SystemAccess.readMacOSUISmoothnessStatus())
        }.value
        async let settingsTask = DriverSettings.read(gpu: gpuInfo)
        async let kextsTask = SystemAccess.readLoadedKexts()
        async let zinkTask = SystemAccess.readLiveZinkControls()
        async let gameModeTask = SystemAccess.readNullMothGameModeStatus()
        async let s3Task = SystemAccess.readS3SleepStatus()
        async let zinkDefaultsTask: ZinkDriverDefaults = Task.detached(priority: .utility) {
            SystemAccess.readZinkDriverDefaults()
        }.value

        let (snapshot, kexts, zinkState, gmState, s3State, zDefaults) = await (settingsTask, kextsTask, zinkTask, gameModeTask, s3Task, zinkDefaultsTask)

        let (kernelControls, smoothness) = await controls
        guard request == reloadID else { return }
        let edits = keepEdits ? pendingChanges : []
        driver = snapshot
        rawConfText = snapshot.conf ?? ""
        rawBootArgs = snapshot.bootArgs ?? ""
        savedValues = snapshot.overrides
        draftValues = [:]
        for desc in DriverCatalog.editable {
            draftValues.updateValue(savedValues[desc.id], forKey: desc.id)
        }
        if edits.contains(where: { !snapshot.supportedIDs.contains($0.id) }) {
            showToast(isError: true) { $0.configChanged }
        }
        for edit in edits where snapshot.supportedIDs.contains(edit.id) {
            draftValues.updateValue(edit.newValue, forKey: edit.id)
        }
        rebuildPlanCache()

        if loadedKexts != kexts {
            vtd = nil
            counterInterval = CounterInterval()
        }
        loadedKexts = kexts
        liveControls = kernelControls
        liveZink = zinkState
        zinkDefaults = zDefaults
        gameModeStatus = gmState
        s3Status = s3State
        macOSSmoothness = smoothness
        launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
        refreshDisplays()

        if selectedTab == .performance || hasLoadedShaderCacheSize {
            await loadShaderCacheSizeIfNeeded(force: true)
        }
        if selectedTab == .system {
            await loadSystemDiagnosticsIfNeeded(force: true)
        } else {
            hasLoadedSystemDiagnostics = false
        }
    }

    func loadSystemDiagnosticsIfNeeded(force: Bool = false) async {
        guard !Task.isCancelled else { return }
        let request = reloadID
        let needsBaseline = counterInterval.totals.isEmpty && selectedTab == .system && gpuInfo.nvrmRegistryID != nil
        let (service, initial) = await Task.detached(priority: .utility) {
            (AppleVTDService.read(), needsBaseline ? SystemAccess.readKernelTelemetry(includeDisplayCounters: true) : nil)
        }.value
        guard !Task.isCancelled, request == reloadID else { return }
        if let initial, selectedTab == .system, counterInterval.totals.isEmpty {
            kernel = initial
            counterInterval.record(initial.displayCounters, at: ProcessInfo.processInfo.systemUptime,
                                   kexts: loadedKexts, policy: initial.displayPolicy)
        }
        async let evidence = evidenceReader.read(kexts: loadedKexts, gpu: gpuInfo, force: force)
        if force || !hasLoadedSystemDiagnostics {
            async let binsTask: [DriverBinaryInfo] = Task.detached(priority: .utility) { SystemAccess.readDriverBinaries() }.value
            async let backupsTask: [BackupEntry] = Task.detached(priority: .utility) { SystemAccess.listBackups() }.value
            let (bins, bks) = await (binsTask, backupsTask)
            guard !Task.isCancelled, request == reloadID else { return }
            binaries = bins
            backups = bks
            hasLoadedSystemDiagnostics = true
        }
        let result = await evidence
        guard !Task.isCancelled, request == reloadID else { return }
        vtd = VTDDiagnostics(service: service, evidence: result, driver: driver)
    }

    func loadShaderCacheSizeIfNeeded(force: Bool = false) async {
        guard force || !hasLoadedShaderCacheSize else { return }
        shaderCacheBytes = await Task.detached(priority: .utility) { SystemAccess.computeShaderCacheBytes() }.value
        hasLoadedShaderCacheSize = true
    }

    // MARK: - App Preferences & Install

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
            let didEnable = launchAtLoginEnabled
            showToast { l10n in
                didEnable
                    ? l10n.t("Đã bật tự khởi động NVControl cùng macOS.", "Enabled Launch at Login.")
                    : l10n.t("Đã tắt tự khởi động NVControl cùng macOS.", "Disabled Launch at Login.")
            }
        } catch {
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
            showToast(isError: true) { l10n in
                l10n.t("Cần cài NVControl vào /Applications trước khi bật tự khởi động (\(error.localizedDescription)).",
                       "Install NVControl to /Applications before enabling Launch at Login (\(error.localizedDescription)).")
            }
        }
    }

    func installToApplications() async {
        isApplying = true
        defer { isApplying = false }
        do {
            try await SystemAccess.installBundleToApplications(bundlePath: Bundle.main.bundlePath)
            showToast { $0.t("Đã cài NVControl vào /Applications/NVControl.app!", "Installed NVControl to /Applications/NVControl.app!") }
        } catch let err as SystemCommandError where err == .cancelledByUser {
            showToast { $0.t("Đã hủy cài vào /Applications.", "Cancelled installing to /Applications.") }
        } catch {
            showError(error, "无法将 NVControl 安装到 /Applications", "Could not install NVControl to /Applications")
        }
    }

    // MARK: - Value Accessors

    func value(for id: String) -> String? {
        if let boxed = draftValues[id] {
            return boxed
        }
        return savedValues[id]
    }

    func configuredDraft(for id: String) -> String? {
        let draft = value(for: id)
        if draft == savedValues[id] { return driver?.configured[id] }
        return draft ?? driver?.inherited[id]
    }

    func setValue(_ newValue: String?, for id: String) {
        guard canEdit(id) else { return }
        draftValues.updateValue(newValue, forKey: id)
        rebuildPlanCache()
    }

    func stageVTDGroup(automatic: Bool) {
        guard let driver else { return }
        for (id, value) in driver.vtdOverrides(automatic: automatic) where canEdit(id) {
            draftValues.updateValue(value, forKey: id)
        }
        rebuildPlanCache()
    }

    func discardChanges() {
        for desc in DriverCatalog.editable {
            draftValues.updateValue(savedValues[desc.id], forKey: desc.id)
        }
        rebuildPlanCache()
        showToast { $0.t("Đã hủy các thay đổi chưa lưu.", "Discarded unsaved edits.") }
    }

    func applyPreset(_ preset: PerformancePreset) {
        guard canSelect(preset) else { return }
        if preset.id != "safe-stock", matchesPreset(preset) {
            // Clicking an already-active preset toggles it OFF cleanly back to default overrides.
            for id in preset.values.keys {
                draftValues.updateValue(nil, forKey: id)
            }
            rebuildPlanCache()
            showToast { l10n in
                let pname = l10n.presetName(preset)
                return l10n.t("Đã tắt cấu hình \"\(pname)\" (về mặc định). Bấm Áp dụng để lưu.",
                              "Turned off preset \"\(pname)\" (reverted to defaults). Click Apply to save.")
            }
            return
        }

        for (id, val) in preset.values {
            draftValues.updateValue(val, forKey: id)
        }
        rebuildPlanCache()
        showToast { l10n in
            let pname = l10n.presetName(preset)
            return l10n.t("Đã chọn cấu hình \"\(pname)\". Bấm Áp dụng để lưu.", "Staged preset \"\(pname)\". Click Apply to save.")
        }
    }

    func matchesPreset(_ preset: PerformancePreset) -> Bool {
        guard driver?.conf != nil, preset.values.keys.contains(where: { driver?.supportedIDs.contains($0) == true }) else { return false }
        for (id, expected) in preset.values {
            if value(for: id) != expected || (expected != nil && configuredDraft(for: id) != expected) {
                return false
            }
        }
        return true
    }

    // MARK: - Privileged Operations

    func commitPendingChanges() async {
        guard let driver, !isApplying, !isInstallingS3Kexts, !isTogglingGameMode else { return }
        do {
            let plan = try ConfigEngine.buildPlan(
                desiredValues: draftValues,
                currentConfText: rawConfText,
                currentBootArgs: rawBootArgs
            )
            guard !plan.isEmpty else {
                showReviewSheet = false
                return
            }
            isApplying = true
            defer { isApplying = false }
            let fresh = await DriverSettings.read(gpu: gpuInfo)
            guard driver.stillMatches(fresh, for: plan) else {
                showReviewSheet = false
                await reloadConfigAndSystem(keepEdits: true)
                showToast(isError: true) { $0.configChanged }
                return
            }
            try await SystemAccess.applyPlan(plan)
            showReviewSheet = false
            await reloadConfigAndSystem()
            guard self.driver?.verifies(plan) == true else {
                showToast(isError: true) { $0.notVerified }
                return
            }
            if plan.needsReboot {
                showToast { $0.t("Đã lưu! Hãy khởi động lại macOS để áp dụng boot-args mới.", "Saved! Reboot macOS to activate updated boot-args.") }
            } else if plan.needsRelogin {
                showToast { $0.t("Đã lưu! Mở lại ứng dụng (hoặc đăng xuất lại cho WindowServer).", "Saved! Relaunch apps (or log out for WindowServer).") }
            } else {
                showToast { $0.t("Đã lưu! Mở lại ứng dụng để dùng cấu hình mới.", "Saved! Relaunch apps to use updated settings.") }
            }
        } catch let err as SystemCommandError where err == .cancelledByUser {
            showToast { $0.t("Đã hủy xác thực — chưa ghi thay đổi nào.", "Authorization cancelled — no changes written.") }
        } catch {
            showReviewSheet = false
            await reloadConfigAndSystem(keepEdits: true)
            showError(error, "无法保存配置", "Could not save the configuration")
        }
    }

    func clearShaderCaches() async {
        isApplying = true
        defer { isApplying = false }
        do {
            try await SystemAccess.clearShaderCaches()
            shaderCacheBytes = await Task.detached(priority: .utility) { SystemAccess.computeShaderCacheBytes() }.value
            showToast { $0.t("Đã dọn sạch bộ nhớ đệm Shader Cache.", "Cleared shader caches.") }
        } catch let err as SystemCommandError where err == .cancelledByUser {
            showToast { $0.t("Đã hủy dọn Shader Cache.", "Cancelled clearing shader cache.") }
        } catch {
            showError(error, "无法清理着色器缓存", "Could not clear the shader caches")
        }
    }

    func runRollback(_ entry: BackupEntry) async {
        guard let script = entry.rollbackScriptPath else { return }
        isApplying = true
        defer { isApplying = false }
        do {
            try await SystemAccess.runRollbackScript(at: script)
            await reloadConfigAndSystem()
            showToast { $0.t("Đã khôi phục bản sao lưu \"\(entry.name)\". Khởi động lại nếu có khôi phục kext.", "Restored backup \"\(entry.name)\". Reboot if kext was rolled back.") }
        } catch let err as SystemCommandError where err == .cancelledByUser {
            showToast { $0.t("Đã hủy khôi phục.", "Rollback cancelled.") }
        } catch {
            showError(error, "无法恢复备份", "Could not restore the backup")
        }
    }

    func exportProfile() {
        do {
            let data = try ConfigEngine.exportProfileJSON(values: draftValues, gpuName: gpuInfo.name)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "nvcontrol-profile.json"
            panel.title = l10n.t("Xuất hồ sơ cấu hình NVControl", "Export NVControl Profile")
            if panel.runModal() == .OK, let url = panel.url {
                try data.write(to: url, options: .atomic)
                showToast { $0.t("Đã xuất hồ sơ cấu hình ra \(url.lastPathComponent).", "Exported profile to \(url.lastPathComponent).") }
            }
        } catch {
            showError(error, "无法导出配置方案", "Could not export the profile")
        }
    }

    func importProfile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = l10n.t("Nhập hồ sơ cấu hình NVControl (.json)", "Import NVControl Profile (.json)")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let imported = try ConfigEngine.importProfileJSON(data)
            let plan = try ConfigEngine.buildPlan(desiredValues: imported, currentConfText: rawConfText, currentBootArgs: rawBootArgs)
            guard driver?.permits(plan) == true else {
                showToast(isError: true) { $0.unavailable }
                return
            }
            // Portable profiles don't manage machine-specific WindowServer overrides.
            draftValues = draftValues.filter { id, _ in DriverCatalog.windowServer.contains { $0.id == id } }
                .merging(imported) { _, value in value }
            rebuildPlanCache()
            showToast { l10n in
                l10n.t("Đã nạp hồ sơ từ \(url.lastPathComponent). Kiểm tra thanh dưới và bấm Áp dụng để lưu.",
                       "Staged profile from \(url.lastPathComponent). Review and click Apply to save.")
            }
        } catch {
            showToast(isError: true) { $0.t("Hồ sơ không hợp lệ: \($0.errorDetail(error))", "Invalid profile: \($0.errorDetail(error))") }
        }
    }

    func diagnosticsReport() async -> String {
        await loadSystemDiagnosticsIfNeeded()
        return SystemAccess.buildSanitizedDiagnosticsReport(
            gpu: gpuInfo,
            smi: smi,
            kernel: kernel,
            kexts: loadedKexts,
            binaries: binaries,
            confText: rawConfText,
            bootArgs: rawBootArgs,
            vtd: vtd,
            interval: counterInterval.totals.isEmpty ? nil : counterInterval,
            displayModes: displayModeDescriptions
        )
    }

    func exportDiagnostics() async {
        let report = await diagnosticsReport()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "nvcontrol-diagnostics.txt"
        panel.title = l10n.t("Xuất báo cáo chẩn đoán sạch", "Export Sanitized Diagnostics Report")
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try report.write(to: url, atomically: true, encoding: .utf8)
                showToast { $0.t("Đã xuất báo cáo sạch ra \(url.lastPathComponent).", "Exported sanitized report to \(url.lastPathComponent).") }
            } catch {
                showError(error, "无法导出诊断报告", "Could not export the diagnostics report")
            }
        }
    }

    func pickExecutableNameFromAppBundle() -> String? {
        let panel = NSOpenPanel()
        panel.title = l10n.t("Chọn ứng dụng (.app)", "Choose an Application (.app)")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        if let bundle = Bundle(url: url),
           let execName = bundle.object(forInfoDictionaryKey: "CFBundleExecutable") as? String,
           !execName.isEmpty {
            return execName
        }
        return url.deletingPathExtension().lastPathComponent
    }

    func iconForProcessName(_ name: String) -> NSImage? {
        if let cached = appIconCache[name] {
            return cached
        }
        let candidates = [
            "/Applications/\(name).app",
            "/System/Applications/\(name).app",
            "\(NSHomeDirectory())/Applications/\(name).app"
        ]
        var found: NSImage? = nil
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            found = NSWorkspace.shared.icon(forFile: path)
            break
        }
        if appIconCache.count >= 24 {
            appIconCache.removeAll()
        }
        appIconCache[name] = found
        return found
    }

    func openGPUDemo(mode: GPUDemoMode) {
        // Launch Port Horizon RTX / DLSS 4 showcase in an isolated child process so closing it
        // immediately releases 100% of NGX DLSS + BVH + VRAM + worker threads back to macOS!
        if let running = demoProcess, running.isRunning {
            if demoProcessMode == mode {
                if let app = NSRunningApplication(processIdentifier: running.processIdentifier) {
                    app.activate(options: [])
                }
                return
            }
            running.terminate()
            demoProcess = nil
            demoProcessMode = nil
        }

        guard let execURL = Bundle.main.executableURL else { return }
        let proc = Process()
        proc.executableURL = execURL
        let modeArg = (mode == .rtNative) ? "--demo-rt" : "--demo-dlss"
        proc.arguments = ["--demo-only", modeArg, "--lang", language.rawValue]
        proc.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                self?.demoProcess = nil
                self?.demoProcessMode = nil
            }
        }
        do {
            try proc.run()
            demoProcess = proc
            demoProcessMode = mode
        } catch {
            showError(error, "无法打开 GPU 基准测试", "Could not open the GPU benchmark")
        }
    }

    func shutdown() {
        systemPageTask?.cancel()
        stop()
        if let running = demoProcess, running.isRunning {
            running.terminate()
        }
        demoProcess = nil
        demoProcessMode = nil
    }

    // Resolve visible messages against the selected language, even after a live switch.
    func showToast(isError: Bool = false, _ message: @escaping (L10n) -> String) {
        bannerText = message
        bannerIsError = isError
    }

    func dismissToast() {
        bannerText = nil
    }

    private func showError(_ error: Error, _ zh: String, _ en: String) {
        showToast(isError: true) { l in
            switch l.lang {
            case .zh: return "\(zh)：\(l.errorDetail(error))"
            case .en: return "\(en): \(error.localizedDescription)"
            default: return l.errorDetail(error)
            }
        }
    }
}

private extension SystemCommandError {
    static func == (lhs: SystemCommandError, rhs: SystemCommandError) -> Bool {
        switch (lhs, rhs) {
        case (.cancelledByUser, .cancelledByUser): return true
        case let (.executionFailed(a), .executionFailed(b)): return a == b
        default: return false
        }
    }
}

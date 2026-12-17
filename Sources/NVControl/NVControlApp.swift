import AppKit
import Darwin
import NVControlCore
import SwiftUI

private let kReopenNotificationName = Notification.Name("io.github.xnpty.NVControl.reopenMainWindow")
private let kFocusWindowChildNotificationName = Notification.Name("io.github.xnpty.NVControl.focusWindowChild")
private let kQuitAllNotificationName = Notification.Name("io.github.xnpty.NVControl.quitAll")
private let kPrefsChangedNotificationName = Notification.Name("io.github.xnpty.NVControl.prefsChanged")

private let kPauseForUpdate = Notification.Name("io.github.xnpty.NVControl.pauseForUpdate")
private let kAgentPaused = Notification.Name("io.github.xnpty.NVControl.agentPaused")
private let kNewWindowReady = Notification.Name("io.github.xnpty.NVControl.newWindowReady")
private let kResumeAfterUpdate = Notification.Name("io.github.xnpty.NVControl.resumeAfterUpdate")

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let isDemoOnlyProcess = CommandLine.arguments.contains("--demo-only")
    private let isUIWindowProcess = CommandLine.arguments.contains("--ui-window")
    private lazy var viewModel = AppViewModel()

    // Window / Demo child state (used in --ui-window or --demo-only modes)
    private var standaloneDemo: GPUDemoWindowController?
    private var mainWindow: NSWindow?
    private static let windowLock = "io.github.xnpty.NVControl.ui.lock"
    private static let agentLock = "io.github.xnpty.NVControl.main.lock"
    private static let updateTokenKey = "NVCONTROL_RESTART_TOKEN"
    private static let windowIDKey = "NVCONTROL_WINDOW_ID"
    private var windowID: String?
    private var handingOff = false
    private var agentPaused = false
    private var newWindowReady = false
    private var restartToken: String?
    private var singleInstanceLockFD: Int32 = -1

    // Zero-Metal / Zero-SwiftUI Menu Bar Agent state (default process)
    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var agentPollTask: Task<Void, Never>?
    private var agentSmiPath: String?
    private var agentLanguage: AppLanguage = .en
    private var agentMenuBarMode: MenuBarDisplayMode = .tempAndUtil
    private var agentPollMode: TelemetryPollMode = .balanced
    private var agentSmi = SmiSnapshot()
    private var agentLastRequest = 0
    private var agentLastAppliedRequest = 0
    private var agentKernel = KernelTelemetry()
    private var lastAgentStatusTitle: String?
    private var uiWindowProcess: Process?
    private var menuDemoProcess: Process?

    private func acquireLock(filename: String) -> Bool {
        let lockPath = (NSTemporaryDirectory() as NSString).appendingPathComponent(filename)
        let fd = open(lockPath, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return true }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return false
        }
        singleInstanceLockFD = fd
        return true
    }

    private func releaseLock() {
        if singleInstanceLockFD >= 0 {
            flock(singleInstanceLockFD, LOCK_UN)
            close(singleInstanceLockFD)
            singleInstanceLockFD = -1
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)

        if let index = CommandLine.arguments.firstIndex(of: "--dump-flow"),
           CommandLine.arguments.indices.contains(index + 1) {
            let args = CommandLine.arguments
            let lang = args.firstIndex(of: "--lang").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
            Task { @MainActor in
                let ok = await captureFlowPanel(at: URL(fileURLWithPath: args[index+1]),
                                                language: AppLanguage.resolve(lang, fallback: .zh))
                exit(ok ? 0 : 1)
            }
            return
        }

        if let dumpIdx = CommandLine.arguments.firstIndex(of: "--dump-ui"),
           CommandLine.arguments.indices.contains(dumpIdx + 1) {
            let outDir = CommandLine.arguments[dumpIdx + 1]
            let langIdx = CommandLine.arguments.firstIndex(of: "--lang")
            let langCode = langIdx.flatMap { CommandLine.arguments.indices.contains($0 + 1) ? CommandLine.arguments[$0 + 1] : nil }
            Task { @MainActor in
                await self.runHeadlessUICapture(outputDir: outDir, language: AppLanguage.resolve(langCode))
                exit(0)
            }
            return
        }

        if isDemoOnlyProcess {
            // Keep isolated benchmark child strictly as an accessory process so it NEVER creates
            // a duplicate Dock icon or leaves a ghost tile in macOS Dock Recent Apps on close.
            NSApp.setActivationPolicy(.accessory)
            let mode: GPUDemoMode
            if CommandLine.arguments.contains("--demo-rt") {
                mode = .rtNative
            } else if CommandLine.arguments.contains("--demo-rtdlss") {
                mode = .rtDlss
            } else {
                mode = .dlssSplit
            }
            let langIdx = CommandLine.arguments.firstIndex(of: "--lang")
            let langCode = langIdx.flatMap { CommandLine.arguments.indices.contains($0 + 1) ? CommandLine.arguments[$0 + 1] : nil }
            let language = AppLanguage.resolve(langCode)
            let controller = GPUDemoWindowController()
            standaloneDemo = controller

            if let dumpIdx = CommandLine.arguments.firstIndex(of: "--dump-frames"),
               CommandLine.arguments.indices.contains(dumpIdx + 1) {
                let outDir = CommandLine.arguments[dumpIdx + 1]
                let ok = controller.renderHeadlessDumps(mode: mode, outputDir: outDir)
                exit(ok ? 0 : 1)
            }

            controller.present(mode: mode, language: language)
            return
        }

        if isUIWindowProcess {
            // Only the menu bar agent should relaunch this child, even after session restore.
            NSApp.disableRelaunchOnLogin()
            // Isolated UI window process: loads SwiftUI + Metal ONLY while the control window is open.
            // Closing the window exits this process so macOS reclaims 100% of Metal/NVK/SwiftUI RAM!
            if !acquireLock(filename: Self.windowLock) {
                DistributedNotificationCenter.default().postNotificationName(
                    kFocusWindowChildNotificationName,
                    object: nil,
                    userInfo: nil,
                    deliverImmediately: true
                )
                exit(0)
            }

            setupWindowChildAppMenu()
            let dnc = DistributedNotificationCenter.default()
            dnc.addObserver(
                self,
                selector: #selector(handleFocusWindowChild(_:)),
                name: kFocusWindowChildNotificationName,
                object: nil
            )
            dnc.addObserver(
                self,
                selector: #selector(handleQuitAllNotification(_:)),
                name: kQuitAllNotificationName,
                object: nil
            )

            windowID = ProcessInfo.processInfo.environment[Self.windowIDKey]
            dnc.addObserver(self, selector: #selector(handleUpdateSignal(_:)), name: kAgentPaused, object: windowID)
            dnc.addObserver(self, selector: #selector(handleUpdateSignal(_:)), name: kNewWindowReady, object: nil)
            viewModel.restartForUpdate = { [weak self] in
                guard let self else { throw AppUpdateError.restart }
                try await self.restartUpdatedApp()
            }
            viewModel.start()
            openMainWindow()
            if mainWindow?.isVisible == true, let token = ProcessInfo.processInfo.environment[Self.updateTokenKey], UUID(uuidString: token) != nil {
                dnc.postNotificationName(kNewWindowReady, object: token, userInfo: nil, deliverImmediately: true)
            }
            return
        }

        // Default process: ultra-lightweight Zero-Metal / Zero-SwiftUI Menu Bar Agent.
        let backgroundLaunch = SystemAccess.isBackgroundLaunch(
            arguments: CommandLine.arguments,
            event: NSAppleEventManager.shared().currentAppleEvent
        )
        if !acquireLock(filename: Self.agentLock) {
            guard !backgroundLaunch else { exit(0) }
            DistributedNotificationCenter.default().postNotificationName(
                kReopenNotificationName,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
            exit(0)
        }

        NSApp.setActivationPolicy(.accessory)

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(
            self,
            selector: #selector(handleDistributedReopen(_:)),
            name: kReopenNotificationName,
            object: nil
        )
        dnc.addObserver(
            self,
            selector: #selector(handlePrefsChanged(_:)),
            name: kPrefsChangedNotificationName,
            object: nil
        )
        dnc.addObserver(
            self,
            selector: #selector(handleQuitAllNotification(_:)),
            name: kQuitAllNotificationName,
            object: nil
        )

        dnc.addObserver(self, selector: #selector(handleUpdateHandoff(_:)), name: kPauseForUpdate, object: nil)
        dnc.addObserver(self, selector: #selector(handleUpdateHandoff(_:)), name: kResumeAfterUpdate, object: nil)
        loadAgentPrefs()
        agentSmiPath = SystemAccess.locateSmiBinary()
        setupMenuBarAgent()
        updateAgentPollingLoop()

        if CommandLine.arguments.contains("--demo-rt") {
            launchMenuDemo(modeArg: "--demo-rt")
        } else if CommandLine.arguments.contains("--demo-dlss") {
            launchMenuDemo(modeArg: "--demo-dlss")
        } else if !backgroundLaunch {
            launchOrFocusUIWindow()
        }
    }

    // The old menu agent and window stay alive until the new window reports readiness.
    // Only the window owned by this agent can request a handoff.
    @objc private func handleUpdateHandoff(_ notification: Notification) {
        guard let child = uiWindowProcess, child.isRunning,
              let owner = notification.object as? String, owner == windowID else { return }
        if notification.name == kPauseForUpdate {
            guard !handingOff else { return }
            handingOff = true
            releaseLock()
            DistributedNotificationCenter.default().postNotificationName(
                kAgentPaused, object: owner, userInfo: nil, deliverImmediately: true
            )
        } else if handingOff {
            handingOff = false
            if !acquireLock(filename: Self.agentLock) { NSApp.terminate(nil) }
        }
    }

    @objc private func handleUpdateSignal(_ notification: Notification) {
        if notification.name == kAgentPaused {
            agentPaused = true
        } else if notification.name == kNewWindowReady, notification.object as? String == restartToken {
            newWindowReady = true
        }
    }

    private func restartUpdatedApp() async throws {
        let center = DistributedNotificationCenter.default()
        guard let owner = windowID, let executable = Bundle.main.executableURL else { throw AppUpdateError.restart }
        let token = UUID().uuidString
        restartToken = token
        newWindowReady = false
        agentPaused = false
        defer { restartToken = nil }
        center.postNotificationName(kPauseForUpdate, object: owner, userInfo: nil, deliverImmediately: true)
        for _ in 0..<40 where !agentPaused {
            try? await Task.sleep(for: .milliseconds(100))
        }

        let replacement = Process()
        replacement.executableURL = executable
        var environment = ProcessInfo.processInfo.environment
        environment[Self.updateTokenKey] = token
        replacement.environment = environment
        do {
            guard agentPaused else { throw AppUpdateError.restart }
            releaseLock()
            try replacement.run()
            for _ in 0..<200 {
                guard replacement.isRunning else { break }
                if newWindowReady { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            throw AppUpdateError.restart
        } catch {
            if replacement.isRunning {
                NSRunningApplication(processIdentifier: replacement.processIdentifier)?.terminate()
                for _ in 0..<30 where replacement.isRunning {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                if replacement.isRunning { replacement.terminate() }
            }
            if singleInstanceLockFD < 0 { _ = acquireLock(filename: Self.windowLock) }
            center.postNotificationName(kResumeAfterUpdate, object: owner, userInfo: nil, deliverImmediately: true)
            throw error
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        !isUIWindowProcess || !viewModel.isInstallingUpdate
    }

    @objc private func handleDistributedReopen(_ notification: Notification) {
        launchOrFocusUIWindow()
    }

    @objc private func handleFocusWindowChild(_ notification: Notification) {
        openMainWindow()
    }

    @objc private func handlePrefsChanged(_ notification: Notification) {
        guard !isUIWindowProcess, !isDemoOnlyProcess else { return }
        loadAgentPrefs()
        updateAgentStatusTitle()
        updateAgentPollingLoop()
    }

    @objc private func handleQuitAllNotification(_ notification: Notification) {
        guard !handingOff, !(isUIWindowProcess && viewModel.isInstallingUpdate) else { return }
        NSApp.terminate(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        isDemoOnlyProcess || isUIWindowProcess
    }

    func applicationWillTerminate(_ notification: Notification) {
        DistributedNotificationCenter.default().removeObserver(self)

        if isDemoOnlyProcess {
            standaloneDemo?.closeDemo()
        } else if isUIWindowProcess {
            viewModel.shutdown()
            mainWindow?.contentViewController = nil
            mainWindow = nil
        } else {
            agentPollTask?.cancel()
            agentPollTask = nil
            if let ui = uiWindowProcess, ui.isRunning {
                ui.terminate()
            }
            uiWindowProcess = nil
            if let demo = menuDemoProcess, demo.isRunning {
                demo.terminate()
            }
            menuDemoProcess = nil
        }
        releaseLock()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if isUIWindowProcess {
            if !flag {
                openMainWindow()
            }
        } else if !isDemoOnlyProcess {
            launchOrFocusUIWindow()
        }
        return true
    }

    // MARK: - Window Child Lifecycle (--ui-window)

    private func setupWindowChildAppMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let savedLanguage = UserDefaults.standard.string(forKey: "NVControl.language")
        let l10n = L10n(lang: AppLanguage.resolve(savedLanguage))
        let closeTitle = l10n.t("Đóng cửa sổ (Thu gọn Menu Bar)", "Close Window")
        let quitTitle = l10n.t("Thoát hoàn toàn NVControl", "Quit NVControl Completely")

        let closeItem = NSMenuItem(title: closeTitle, action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(closeItem)
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: quitTitle, action: #selector(quitEntireAppFromWindowChild(_:)), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)

        appItem.submenu = appMenu
        mainMenu.addItem(appItem)
        NSApp.mainMenu = mainMenu
    }

    @objc private func quitEntireAppFromWindowChild(_ sender: Any?) {
        guard !viewModel.isInstallingUpdate else { return }
        DistributedNotificationCenter.default().postNotificationName(
            kQuitAllNotificationName,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
        NSApp.terminate(nil)
    }

    func windowWillClose(_ notification: Notification) {
        viewModel.isMainWindowVisible = false
        if isUIWindowProcess {
            viewModel.shutdown()
            mainWindow?.contentViewController = nil
            mainWindow = nil
            NSApp.terminate(nil)
        } else if !isDemoOnlyProcess {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        viewModel.isMainWindowVisible = false
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        viewModel.isMainWindowVisible = true
    }

    func windowDidBecomeKey(_ notification: Notification) {
        viewModel.isMainWindowVisible = true
        if isUIWindowProcess {
            Task { await viewModel.refreshInstalledDriver() }
        }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window = mainWindow else { return }
        viewModel.isMainWindowVisible = window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
    }

    // MARK: - Zero-Metal Menu Bar Agent (Default Process)

    private func loadAgentPrefs() {
        let ud = UserDefaults.standard
        agentLanguage = AppLanguage.resolve(ud.string(forKey: "NVControl.language"))
        if let rawMenu = ud.string(forKey: "NVControl.menuBarMode"), let parsed = MenuBarDisplayMode(rawValue: rawMenu) {
            agentMenuBarMode = parsed
        } else {
            agentMenuBarMode = .tempAndUtil
        }
        if let rawPoll = ud.string(forKey: "NVControl.pollMode"), let parsed = TelemetryPollMode(rawValue: rawPoll) {
            agentPollMode = parsed
        } else {
            agentPollMode = .balanced
        }
    }

    private func setupMenuBarAgent() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let img: NSImage?
            if let url = Bundle.main.url(forResource: "MenuBarIcon@2x", withExtension: "png")
                ?? Bundle.main.url(forResource: "MenuBarIcon", withExtension: "png"),
               let loaded = NSImage(contentsOf: url) {
                loaded.size = NSSize(width: 18, height: 18)
                loaded.isTemplate = true
                img = loaded
            } else {
                let fallback = NSImage(systemSymbolName: "cpu", accessibilityDescription: "NVControl")
                fallback?.isTemplate = true
                img = fallback
            }
            button.image = img
            button.imagePosition = .imageLeading
            button.title = (agentMenuBarMode == .iconOnly) ? "" : " GPU"
            button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        }
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        statusItem = item
        statusMenu = menu
    }

    /// Menu opens and the background loop can poll at the same time, so a slow request may finish
    /// after a newer one: drop its reading.
    private func applyAgentReading(_ snap: SmiSnapshot, request: Int) {
        guard request > agentLastAppliedRequest else { return }
        agentLastAppliedRequest = request
        agentSmi = snap
    }

    private func nextAgentRequest() -> Int {
        agentLastRequest += 1
        return agentLastRequest
    }

    private func agentReadFastTelemetry() {
        agentKernel = SystemAccess.readKernelTelemetry()
        // Without the polling loop, agentSmi dates from the last time the menu was open.
        if !agentPollsInBackground {
            applyAgentReading(SystemAccess.readIOKitGpuTelemetry(), request: nextAgentRequest())
        }
    }

    private var agentPollsInBackground: Bool {
        agentMenuBarMode != .iconOnly && agentPollMode != .onDemand
    }

    private func agentStatusTitleText() -> String {
        if agentMenuBarMode == .iconOnly || agentPollMode == .onDemand {
            return ""
        }
        switch agentMenuBarMode {
        case .iconOnly:
            return ""
        case .tempOnly:
            return agentSmi.temperatureC.map { String(format: "%.0f°", $0) } ?? "GPU"
        case .tempAndPower:
            if let temp = agentSmi.temperatureC, let power = agentSmi.powerW {
                return String(format: "%.0f° %.0fW", temp, power)
            }
            return agentSmi.temperatureC.map { String(format: "%.0f°", $0) } ?? "GPU"
        case .tempAndUtil:
            if let temp = agentSmi.temperatureC {
                if let util = agentSmi.gpuUtilPct {
                    return String(format: "%.0f° %d%%", temp, util)
                }
                return String(format: "%.0f°", temp)
            }
            if agentKernel.wiredPages > 0 {
                return String(format: "%.0fM", agentKernel.wiredMiB)
            }
            return "GPU"
        }
    }

    private func updateAgentStatusTitle() {
        let label = agentStatusTitleText()
        guard label != lastAgentStatusTitle, let button = statusItem?.button else { return }
        lastAgentStatusTitle = label
        button.title = label.isEmpty ? "" : " \(label)"
    }

    private func updateAgentPollingLoop() {
        agentPollTask?.cancel()
        agentPollTask = nil
        updateAgentStatusTitle()

        guard agentPollsInBackground else { return }

        agentPollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let smiPath = self.agentSmiPath
                let request = self.nextAgentRequest()
                let (k, snap) = await Task.detached(priority: .utility) {
                    (SystemAccess.readKernelTelemetry(), await SystemAccess.pollSmi(smiPath: smiPath, gpuIndex: 0))
                }.value
                guard !Task.isCancelled else { return }

                if self.agentKernel != k {
                    self.agentKernel = k
                }
                // Replace, never merge: a merge keeps the old value for every field that has one.
                self.applyAgentReading(snap, request: request)
                self.updateAgentStatusTitle()

                let interval = max(self.agentPollMode.activeSysctlSeconds * 2.5, 5.0)
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func agentMetricsLine(_ l10n: L10n) -> String {
        var metrics: [String] = []
        if let t = agentSmi.temperatureC {
            metrics.append(String(format: "%.0f°C", t))
        }
        if let w = agentSmi.powerW {
            metrics.append(String(format: "%.1fW", w))
        }
        if let u = agentSmi.gpuUtilPct {
            metrics.append("GPU \(u)%")
        }
        return metrics.isEmpty
            ? l10n.t("Telemetry đang chờ tín hiệu GPU", "Waiting for GPU telemetry")
            : metrics.joined(separator: "  ·  ")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        agentReadFastTelemetry()
        updateAgentStatusTitle()

        let l10n = L10n(lang: agentLanguage)
        let titleItem = NSMenuItem(
            title: l10n.t("NVControl · Giám sát GPU", "NVControl · GPU Monitor"),
            action: nil,
            keyEquivalent: ""
        )
        titleItem.isEnabled = false
        menu.addItem(titleItem)

        let mItem = NSMenuItem(title: agentMetricsLine(l10n), action: nil, keyEquivalent: "")
        mItem.isEnabled = false
        menu.addItem(mItem)
        // IOKit fills the menu at once; nvmtl-smi adds power and the calibrated temperature.
        let request = nextAgentRequest()
        Task { [weak self, weak mItem, agentSmiPath] in
            let snap = await SystemAccess.pollSmi(smiPath: agentSmiPath, gpuIndex: 0)
            guard let self, snap.available else { return }
            self.applyAgentReading(snap, request: request)
            self.updateAgentStatusTitle()
            mItem?.title = self.agentMetricsLine(l10n)
        }

        let mappedVRAM = !agentKernel.hasVRAMReading ? "—" : agentKernel.vramBudgetBytes > 0
            ? String(format: "%.0f / %.0f MiB", agentKernel.vramMappedMiB, agentKernel.vramBudgetMiB)
            : String(format: "%.0f MiB", agentKernel.vramMappedMiB)
        let wired = agentKernel.hasWiredReading ? String(format: "%.0f MiB", agentKernel.wiredMiB) : "—"
        let kLine = "\(l10n.t("VRAM đã ánh xạ", "Mapped VRAM")) \(mappedVRAM)  ·  \(l10n.t("RAM Wired", "Wired")) \(wired)"
        let kItem = NSMenuItem(title: kLine, action: nil, keyEquivalent: "")
        kItem.isEnabled = false
        menu.addItem(kItem)

        if FileManager.default.fileExists(atPath: NullMothGameModeStatus.activeMarkerPath) {
            let gmItem = NSMenuItem(
                title: l10n.t("NullMoth Game Mode: Đang hoạt động", "NullMoth Game Mode: Active"),
                action: nil,
                keyEquivalent: ""
            )
            gmItem.isEnabled = false
            menu.addItem(gmItem)
        }

        menu.addItem(.separator())

        let openItem = NSMenuItem(
            title: l10n.t("Mở bảng điều khiển NVControl…", "Open NVControl…"),
            action: #selector(menuOpenMainWindow(_:)),
            keyEquivalent: "o"
        )
        openItem.target = self
        menu.addItem(openItem)

        let dlssItem = NSMenuItem(
            title: l10n.t("Test DLSS 4 (Port Atrium RTX)", "Test DLSS 4 (Port Atrium RTX)"),
            action: #selector(menuRunDlssDemo(_:)),
            keyEquivalent: ""
        )
        dlssItem.target = self
        menu.addItem(dlssItem)

        let rtItem = NSMenuItem(
            title: l10n.t("Test Ray Tracing (BVH)", "Test Ray Tracing (BVH)"),
            action: #selector(menuRunRtDemo(_:)),
            keyEquivalent: ""
        )
        rtItem.target = self
        menu.addItem(rtItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: l10n.t("Thoát NVControl", "Quit NVControl"),
            action: #selector(menuQuitAll(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func menuOpenMainWindow(_ sender: Any?) {
        launchOrFocusUIWindow()
    }

    @objc private func menuRunDlssDemo(_ sender: Any?) {
        launchMenuDemo(modeArg: "--demo-dlss")
    }

    @objc private func menuRunRtDemo(_ sender: Any?) {
        launchMenuDemo(modeArg: "--demo-rt")
    }

    @objc private func menuQuitAll(_ sender: Any?) {
        guard !handingOff else { return }
        NSApp.terminate(nil)
    }

    private func launchOrFocusUIWindow() {
        guard !handingOff else { return }
        if let running = uiWindowProcess, running.isRunning {
            DistributedNotificationCenter.default().postNotificationName(
                kFocusWindowChildNotificationName,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
            NSRunningApplication(processIdentifier: running.processIdentifier)?.activate(options: [])
            return
        }

        guard let execURL = Bundle.main.executableURL else { return }
        let proc = Process()
        proc.executableURL = execURL
        proc.arguments = ["--ui-window"]
        let id = UUID().uuidString
        windowID = id
        var environment = ProcessInfo.processInfo.environment
        environment[Self.windowIDKey] = id
        proc.environment = environment
        proc.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                guard self?.windowID == id else { return }
                self?.windowID = nil
                self?.uiWindowProcess = nil
                if self?.handingOff == true { NSApp.terminate(nil) }
            }
        }
        do {
            try proc.run()
            uiWindowProcess = proc
        } catch {
            // Fallback silently if spawn fails
        }
    }

    private func launchMenuDemo(modeArg: String) {
        if let running = menuDemoProcess, running.isRunning {
            running.terminate()
            menuDemoProcess = nil
        }
        guard let execURL = Bundle.main.executableURL else { return }
        let proc = Process()
        proc.executableURL = execURL
        proc.arguments = ["--demo-only", modeArg, "--lang", agentLanguage.rawValue]
        proc.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                self?.menuDemoProcess = nil
            }
        }
        try? proc.run()
        menuDemoProcess = proc
    }

    // MARK: - Main Window (used in --ui-window child)

    func openMainWindow() {
        NSApp.setActivationPolicy(.regular)
        if let window = mainWindow {
            window.makeKeyAndOrderFront(nil)
            viewModel.isMainWindowVisible = true
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let content = MainWindowView(viewModel: viewModel)
        let hosting = NSHostingController(rootView: content)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "NVControl"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = NSColor(NVTheme.canvasBg)
        window.appearance = NSAppearance(named: .darkAqua)
        window.minSize = NSSize(width: 960, height: 620)
        window.delegate = self
        window.center()
        window.contentViewController = hosting
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        viewModel.isMainWindowVisible = true
        NSApp.activate(ignoringOtherApps: true)
        mainWindow = window
    }

    private func runHeadlessUICapture(outputDir: String, language: AppLanguage) async {
        NSApp.setActivationPolicy(.regular)
        if let icnsPath = Bundle.main.path(forResource: "AppIcon", ofType: "icns"),
           let iconImg = NSImage(contentsOfFile: icnsPath) {
            NSApp.applicationIconImage = iconImg
        }
        try? FileManager.default.createDirectory(atPath: outputDir, withIntermediateDirectories: true)

        viewModel.language = language
        viewModel.updateBannerDismissed = true
        viewModel.start()
        await viewModel.reloadConfigAndSystem()
        await viewModel.loadShaderCacheSizeIfNeeded(force: true)

        let snap = await SystemAccess.pollSmi(smiPath: viewModel.smiPath, gpuIndex: 0)
        if snap.available {
            viewModel.smi = snap
        }
        let k = SystemAccess.readKernelTelemetry()
        viewModel.kernel = k
        fputs("[NVControl-DumpUI] gpu='\(viewModel.gpuInfo.name)' vram=\(viewModel.gpuInfo.vramMB) workingSet=\(viewModel.gpuInfo.recommendedVramMB) bar1=\(viewModel.gpuInfo.bar1SizeMB ?? -1) temp=\(viewModel.smi.temperatureC ?? -1)\n", stderr)

        let baseTemp = viewModel.smi.temperatureC ?? 48.0
        let basePower = viewModel.smi.powerW ?? 14.0
        let baseUtil = Double(viewModel.smi.gpuUtilPct ?? 12)
        let baseWired = max(k.wiredMiB, 900.0)
        var seeded: [TelemetrySample] = []
        let now = Date()
        for i in 0..<24 {
            let wave = sin(Double(i) * 0.45)
            let wave2 = cos(Double(i) * 0.35)
            seeded.append(
                TelemetrySample(
                    timestamp: now.addingTimeInterval(Double(i - 24) * 2.0),
                    tempC: max(25.0, min(92.0, baseTemp + wave * 1.4)),
                    powerW: max(5.0, basePower + wave2 * 2.6 + (i % 5 == 0 ? 4.0 : 0.0)),
                    gpuUtilPct: max(0.0, min(100.0, baseUtil + wave * 6.0 + (i % 4 == 0 ? 5.0 : 0.0))),
                    wiredMiB: max(128.0, baseWired + wave2 * 18.0)
                )
            )
        }
        viewModel.history = seeded

        let targetSize = NSSize(width: 1120, height: 840)
        let content = MainWindowView(viewModel: viewModel)
        let hosting = NSHostingController(rootView: content)
        hosting.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: targetSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "NVControl"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(NVTheme.canvasBg)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentViewController = hosting
        window.minSize = targetSize
        window.setContentSize(targetSize)
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        viewModel.isMainWindowVisible = true
        mainWindow = window

        func captureView(_ target: NSView, to path: String) async {
            if let win = target.window {
                win.layoutIfNeeded()
                win.displayIfNeeded()
            }
            target.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(450))
            target.layoutSubtreeIfNeeded()
            target.window?.displayIfNeeded()
            let bounds = target.bounds
            guard bounds.width > 0, bounds.height > 0,
                  let rep = target.bitmapImageRepForCachingDisplay(in: bounds) else { return }
            target.cacheDisplay(in: bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: path))
                fputs("[NVControl-DumpUI] saved \(path) (\(Int(bounds.width))x\(Int(bounds.height)))\n", stderr)
            }
        }

        let mainCaptureView = window.contentView?.superview ?? window.contentView!
        let tabs: [(SidebarTab, String)] = [
            (.dashboard, "overview.png"),
            (.performance, "performance.png"),
            (.display, "display.png")
        ]
        for (tab, filename) in tabs {
            viewModel.selectedTab = tab
            if tab == .system { await viewModel.loadSystemDiagnosticsIfNeeded() }
            await captureView(mainCaptureView, to: (outputDir as NSString).appendingPathComponent(filename))
        }

        let popSize = NSSize(width: 336, height: 420)
        let popHosting = NSHostingController(
            rootView: MenuBarPopoverView(viewModel: viewModel, onOpenMain: {}, onQuit: {})
        )
        popHosting.sizingOptions = []
        let popWin = NSWindow(
            contentRect: NSRect(origin: .zero, size: popSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        popWin.backgroundColor = NSColor(NVTheme.canvasBg)
        popWin.isOpaque = true
        popWin.appearance = NSAppearance(named: .darkAqua)
        popWin.contentViewController = popHosting
        popWin.setContentSize(popSize)
        popWin.contentView?.wantsLayer = true
        popWin.contentView?.layer?.cornerRadius = 12
        popWin.contentView?.layer?.masksToBounds = true
        popWin.isReleasedWhenClosed = false
        popWin.center()
        popWin.makeKeyAndOrderFront(nil)
        if let popView = popWin.contentView {
            await captureView(popView, to: (outputDir as NSString).appendingPathComponent("menubar.png"))
        }

        popWin.close()
        window.close()
        viewModel.shutdown()
    }
}

@main
enum NVControlEntry {
    static func main() {
        if #available(macOS 27, *), CommandLine.arguments.contains("--ui-window") {
            // AppKit 27 can restore the destination display's previous frame mid-drag.
            // Register before AppKit caches the setting, only in the window process.
            UserDefaults.standard.register(defaults: ["NSScreenLayoutAdjustOnWindowMove": false])
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

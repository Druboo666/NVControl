import AppKit
import Darwin
import NVControlCore
import SwiftUI

private let kReopenNotificationName = Notification.Name("io.github.geekaudio.NVControl.reopenMainWindow")
private let kFocusWindowChildNotificationName = Notification.Name("io.github.geekaudio.NVControl.focusWindowChild")
private let kQuitAllNotificationName = Notification.Name("io.github.geekaudio.NVControl.quitAll")
private let kPrefsChangedNotificationName = Notification.Name("io.github.geekaudio.NVControl.prefsChanged")

private let kPauseForUpdate = Notification.Name("io.github.geekaudio.NVControl.pauseForUpdate")
private let kAgentPaused = Notification.Name("io.github.geekaudio.NVControl.agentPaused")
private let kNewWindowReady = Notification.Name("io.github.geekaudio.NVControl.newWindowReady")
private let kResumeAfterUpdate = Notification.Name("io.github.geekaudio.NVControl.resumeAfterUpdate")

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let isDemoOnlyProcess = CommandLine.arguments.contains("--demo-only")
    private let isUIWindowProcess = CommandLine.arguments.contains("--ui-window")
    private lazy var viewModel = AppViewModel()

    // Window / Demo child state (used in --ui-window or --demo-only modes)
    private var standaloneDemo: GPUDemoWindowController?
    private var mainWindow: NSWindow?
    private static let windowLock = "io.github.geekaudio.NVControl.ui.lock"
    private static let agentLock = "io.github.geekaudio.NVControl.main.lock"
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
    private var menuSeed: MenuSensors?
    private var agentPollTask: Task<Void, Never>?
    private let vrrWatcher = VRRWatcher()
    private var agentSmiPath: String?
    private var agentLanguage: AppLanguage = .zh
    private var agentMenuBarMode: MenuBarDisplayMode = .tempAndUtil
    private var agentPollMode: TelemetryPollMode = .balanced
    private var agentSmi = SmiSnapshot()
    private var agentKernel = KernelTelemetry()
    private var lastAgentStatusTitle: String?
    private var uiWindowProcess: Process?
    private var menuDemoProcess: Process?
    private var panelProcess: Process?
    private var menuPanel: MenuPanel?
    private static let presetKey = "NVCONTROL_MENU_PRESET"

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

        let args = CommandLine.arguments
        if args.count == 4, args[1] == "--menu-panel", let x = Double(args[2]), let y = Double(args[3]),
           x.isFinite, y.isFinite {
            NSApp.disableRelaunchOnLogin()
            NSApp.setActivationPolicy(.accessory)
            viewModel.gpuInfo = SystemAccess.readGpuHardwareInfo()
            viewModel.menuSensors = SystemAccess.menuPreview(for: viewModel.gpuInfo)
            if let encoded = ProcessInfo.processInfo.environment["NVCONTROL_SENSOR_SEED"],
               let data = Data(base64Encoded: encoded),
               let seed = try? JSONDecoder().decode(MenuSensors.self, from: data) {
                viewModel.menuSensors.fillPreview(from: seed, now: Date())
            }
            viewModel.smi = viewModel.menuSensors.sample
            viewModel.kernel = SystemAccess.readKernelTelemetry()
            let panel = MenuPanel(viewModel: viewModel, anchor: NSPoint(x: x, y: y))
            menuPanel = panel
            panel.makeKeyAndOrderFront(nil)
            return
        }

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
                await self.runHeadlessUICapture(outputDir: outDir, language: AppLanguage.resolve(langCode, fallback: .zh))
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
            let language = AppLanguage.resolve(langCode, fallback: .preferred)
            let controller = GPUDemoWindowController()
            standaloneDemo = controller

            if let dumpIdx = CommandLine.arguments.firstIndex(of: "--dump-frames"),
               CommandLine.arguments.indices.contains(dumpIdx + 1) {
                let outDir = CommandLine.arguments[dumpIdx + 1]
                let ok = controller.renderHeadlessDumps(mode: mode, outputDir: outDir)
                exit(ok ? 0 : 1)
            }

            DistributedNotificationCenter.default().addObserver(
                self,
                selector: #selector(handlePrefsChanged(_:)),
                name: kPrefsChangedNotificationName,
                object: nil
            )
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
                    userInfo: ProcessInfo.processInfo.environment[Self.presetKey].map { ["preset": $0] },
                    deliverImmediately: true
                )
                exit(0)
            }

            viewModel.onLanguageChange = { [weak self] in
                self?.setupWindowChildAppMenu()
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
            if let preset = ProcessInfo.processInfo.environment[Self.presetKey] {
                viewModel.requestMenuPreset(preset)
            }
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
        vrrWatcher.start()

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
        if let preset = notification.userInfo?["preset"] as? String {
            viewModel.requestMenuPreset(preset)
        }
    }

    @objc private func handlePrefsChanged(_ notification: Notification) {
        if isDemoOnlyProcess {
            if let rawLanguage = notification.object as? String,
               let language = AppLanguage(rawValue: rawLanguage) {
                standaloneDemo?.updateLanguage(language)
            }
            return
        }
        guard !isUIWindowProcess else { return }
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

        if menuPanel != nil {
            // Supply a first reading on immediate reopen, even if the panel
            // was open longer than the agent's preview lifetime.
            if let data = try? JSONEncoder().encode(viewModel.menuSensors) {
                FileHandle.standardOutput.write(Data("NVControlSensors:\(data.base64EncodedString())\n".utf8))
            }
        } else if isDemoOnlyProcess {
            standaloneDemo?.closeDemo()
        } else if isUIWindowProcess {
            viewModel.shutdown()
            mainWindow?.contentViewController = nil
            mainWindow = nil
        } else {
            agentPollTask?.cancel()
            agentPollTask = nil
            vrrWatcher.stop()
            if let panelProcess, panelProcess.isRunning { panelProcess.terminate() }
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
        } else if !isDemoOnlyProcess && menuPanel == nil {
            launchOrFocusUIWindow()
        }
        return true
    }

    // MARK: - Window Child Lifecycle (--ui-window)

    private func setupWindowChildAppMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let l10n = viewModel.l10n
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
        agentLanguage = .preferred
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
            button.target = self
            button.action = #selector(menuButtonPressed(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.setAccessibilityLabel("NVControl")
            button.toolTip = "NVControl"
        }
        statusItem = item
    }

    @objc private func menuButtonPressed(_ button: NSStatusBarButton) {
        guard !handingOff, let window = button.window else { return }
        if let panelProcess, panelProcess.isRunning {
            if NSRunningApplication(processIdentifier: panelProcess.processIdentifier)?.terminate() != true {
                panelProcess.terminate()
            }
            return
        }
        guard let executable = Bundle.main.executableURL else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let point = NSScreen.screens.contains { $0.frame.intersects(anchor) }
            ? NSPoint(x: anchor.midX, y: anchor.minY) : NSEvent.mouseLocation
        let panel = Process()
        let response = Pipe()
        panel.executableURL = executable
        panel.arguments = ["--menu-panel", String(Double(point.x)), String(Double(point.y))]
        if let seed = menuSeed, let data = try? JSONEncoder().encode(seed) {
            var environment = ProcessInfo.processInfo.environment
            environment["NVCONTROL_SENSOR_SEED"] = data.base64EncodedString()
            panel.environment = environment
        }
        panel.standardOutput = response
        panel.terminationHandler = { [weak self] child in
            let success = child.terminationReason == .exit && child.terminationStatus == 0
            let data = response.fileHandleForReading.readDataToEndOfFile()
            let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
            let line = lines.first { $0.hasPrefix("NVControlMenu:") }
            let seed = lines.last { $0.hasPrefix("NVControlSensors:") }
                .flatMap { Data(base64Encoded: String($0.dropFirst("NVControlSensors:".count))) }
                .flatMap { try? JSONDecoder().decode(MenuSensors.self, from: $0) }
            Task { @MainActor in
                guard let self, self.panelProcess === child else { return }
                self.panelProcess = nil
                guard success, !self.handingOff else { return }
                if let seed { self.menuSeed = seed }
                guard let line else { return }
                let command = String(line.dropFirst("NVControlMenu:".count))
                switch command {
                case "open": self.launchOrFocusUIWindow()
                case "quit": NSApp.terminate(nil)
                case "dlss": self.launchMenuDemo(modeArg: "--demo-dlss")
                case "rt": self.launchMenuDemo(modeArg: "--demo-rt")
                case "balanced-apps", "max-gaming", "low-latency": self.launchOrFocusUIWindow(preset: command)
                default: break
                }
            }
        }
        do {
            try panel.run()
            panelProcess = panel
        } catch {
            launchOrFocusUIWindow()
        }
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

        guard agentMenuBarMode != .iconOnly, agentPollMode != .onDemand else {
            return
        }

        agentPollTask = Task { [weak self] in
            var sampler = MenuSensorSampler(helper: self?.agentSmiPath)
            while !Task.isCancelled {
                guard let self else { return }
                let (kernel, gpu, fast) = await Task.detached(priority: .utility) {
                    (SystemAccess.readKernelTelemetry(), SystemAccess.soleMenuGPU(), SystemAccess.readIOKitGpuTelemetry())
                }.value
                guard !Task.isCancelled else { return }
                self.agentKernel = kernel
                self.agentSmi = fast
                if let gpu, let seed = self.menuSeed {
                    var preview = SystemAccess.menuPreview(for: gpu)
                    preview.fillPreview(from: seed, now: Date())
                    self.agentSmi = preview.sample
                }
                self.updateAgentStatusTitle()
                // Use the existing idle poll, keeping the status process free of Metal.
                if let gpu, self.panelProcess?.isRunning != true {
                    let sensors = await sampler.sample(for: gpu)
                    guard !Task.isCancelled else { return }
                    self.menuSeed = sensors
                    self.agentSmi = sensors.sample
                    self.updateAgentStatusTitle()
                } else if gpu == nil {
                    self.menuSeed = nil
                }
                try? await Task.sleep(for: .seconds(max(self.agentPollMode.activeSysctlSeconds * 2.5, 5)))
            }
        }
    }

    private func launchOrFocusUIWindow(preset: String? = nil) {
        guard !handingOff else { return }
        if let running = uiWindowProcess, running.isRunning {
            DistributedNotificationCenter.default().postNotificationName(
                kFocusWindowChildNotificationName,
                object: nil,
                userInfo: preset.map { ["preset": $0] },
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
        environment[Self.presetKey] = preset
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

        let viewModel = AppViewModel(language: language)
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
            (.display, "display.png"),
            (.programs, "programs.png"),
            (.system, "system.png")
        ]
        for (tab, filename) in tabs {
            viewModel.selectedTab = tab
            if tab == .system { await viewModel.loadSystemDiagnosticsIfNeeded() }
            await captureView(mainCaptureView, to: (outputDir as NSString).appendingPathComponent(filename))
        }

        var sampler = MenuSensorSampler(helper: viewModel.smiPath)
        viewModel.menuSensors = await sampler.sample(for: viewModel.gpuInfo)
        viewModel.smi = viewModel.menuSensors.sample
        let popView = MenuBarPopoverView(viewModel: viewModel, onAction: { _ in })
        let popHosting = NSHostingController(
            rootView: popView
        )
        let popSize = popHosting.view.fittingSize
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

import AppKit
import NVControlCore
import SwiftUI

private let vrrModeChanged = Notification.Name("io.github.xnpty.NVControl.vrrModeChanged")

/// Applies the saved choice from the menu bar agent, the only NVControl process that is always running.
@MainActor
final class VRRWatcher: NSObject {
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didWakeNotification] {
            center.addObserver(self, selector: #selector(apply), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(apply), name: vrrModeChanged, object: nil,
                                                            suspensionBehavior: .deliverImmediately)
        // An app can go full screen without becoming active or changing space.
        let timer = Timer(timeInterval: 1, target: self, selector: #selector(apply), userInfo: nil, repeats: true)
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        apply()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
    }

    @objc private func apply() {
        guard let current = VRRDriver.policy else { return }
        let mode = VRRMode.saved
        let wanted = mode.policy(fullScreen: mode == .fullScreen && Self.frontAppIsFullScreen())
        if current != wanted { VRRDriver.set(wanted) }
    }

    private static func frontAppIsFullScreen() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier != "com.apple.loginwindow" else { return false }
        return ScreenWindow.isFullScreen(ScreenWindow.onScreen(), front: front.processIdentifier, displays: ScreenWindow.activeDisplays())
    }
}

/// The three choices and what VRR is doing now. Draws nothing when the driver has no live VRR switch.
struct VRRControl: View {
    /// Room the menu panel needs for the compact version, spacing included.
    static let panelHeight: CGFloat = 74
    let l: L10n
    /// In the menu panel; otherwise a card on the Display page.
    var compact = false
    @State private var available = VRRDriver.isAvailable
    @State private var mode = VRRMode.saved
    @State private var running = VRRDriver.isRunning
    @State private var waiting = VRRDriver.isWaitingForSteadyFrames

    private var status: String {
        if running { return l.t("Đang chạy", "Running now") }
        if waiting { return l.t("Chờ khung hình đều", "Waiting for steady frames") }
        switch mode {
        case .off: return l.t("Tần số quét cố định", "Fixed refresh rate")
        case .fullScreen: return l.t("Chờ ứng dụng toàn màn hình", "Waiting for a full-screen app")
        case .always: return l.t("Bắt đầu ở khung hình tiếp theo", "Starts with the next frame")
        }
    }

    private var picker: some View {
        ProPillSelector(options: [(VRRMode.off.rawValue, l.t("Tắt", "Off")),
                                  (VRRMode.fullScreen.rawValue, l.t("Chỉ toàn màn hình", "Full screen only")),
                                  (VRRMode.always.rawValue, l.t("Luôn bật", "Always"))],
                        selection: Binding(get: { mode.rawValue }, set: { choice in
            guard let next = VRRMode(rawValue: choice) else { return }
            mode = next
            UserDefaults.standard.set(next.rawValue, forKey: VRRMode.preferenceKey)
            DistributedNotificationCenter.default().postNotificationName(vrrModeChanged, object: nil, userInfo: nil, deliverImmediately: true)
        }))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(l.t("Tần số quét biến thiên", "Variable refresh"))
    }

    var body: some View {
        Group {
            if available {
                if compact { panel } else { card }
            }
        }
        .task {
            while !Task.isCancelled {
                available = VRRDriver.isAvailable
                running = VRRDriver.isRunning
                waiting = VRRDriver.isWaitingForSteadyFrames
                mode = VRRMode.saved
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(l.t("Tần số quét biến thiên", "Variable refresh"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(NVTheme.textPrimary)
                Spacer()
                Text(status)
                    .font(.system(size: 10.5))
                    .foregroundStyle(running ? NVTheme.accent : NVTheme.textSecondary)
            }
            picker
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelSurface()
    }

    private var card: some View {
        ProCard(padding: 16) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(l.t("Tần số quét biến thiên", "Variable refresh"))
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(NVTheme.textPrimary)
                        StatusPill(text: status, tone: running ? .positive : .neutral)
                    }
                    Text(l.t("Áp dụng ngay, không cần mật khẩu. Không thay đổi HDR hay màu 10-bit. NVControl phải đang chạy trên thanh menu.",
                             "Applies at once, no password needed. HDR and 10-bit color stay as they are. NVControl must be running in the menu bar."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(NVTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                picker
            }
        }
    }
}

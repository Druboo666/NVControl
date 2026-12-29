import CoreGraphics
import Foundation
import IOKit

/// When the display may run at a variable refresh rate. The raw value is stored in the preferences.
public enum VRRMode: String, CaseIterable, Sendable {
    case off, fullScreen, always

    public static let preferenceKey = "NVControl.vrrMode"
    public static var saved: VRRMode {
        UserDefaults.standard.string(forKey: preferenceKey).flatMap(VRRMode.init) ?? .fullScreen
    }

    /// The driver's value: 0 is a fixed refresh rate, 2 a variable one.
    public func policy(fullScreen: Bool) -> Int {
        switch self {
        case .off: 0
        case .fullScreen: fullScreen ? 2 : 0
        case .always: 2
        }
    }
}

public struct ScreenWindow: Sendable {
    public let pid: pid_t
    public let layer: Int
    public let alpha: Double
    public let bounds: CGRect

    public init(pid: pid_t, layer: Int, alpha: Double, bounds: CGRect) {
        self.pid = pid
        self.layer = layer
        self.alpha = alpha
        self.bounds = bounds
    }

    /// Windows on screen now. Position and owner need no Screen Recording permission.
    public static func onScreen() -> [ScreenWindow] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = window[kCGWindowLayer as String] as? Int,
                  let raw = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw) else { return nil }
            return ScreenWindow(pid: pid, layer: layer, alpha: window[kCGWindowAlpha as String] as? Double ?? 1, bounds: bounds)
        }
    }

    /// Full screen means that the app in front owns a visible window covering a whole display, menu bar included.
    /// A maximised window starts below the menu bar, and desktop pictures sit below layer 0.
    public static func isFullScreen(_ windows: [ScreenWindow], front: pid_t, displays: [CGRect]) -> Bool {
        windows.contains { window in
            window.pid == front && window.layer >= 0 && window.alpha > 0 && displays.contains { window.bounds.contains($0) }
        }
    }

    public static func activeDisplays() -> [CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map(CGDisplayBounds)
    }
}

/// The display driver's live VRR switch: a registry property that the logged-in user may set without a password.
/// It changes variable refresh only, never HDR, colour depth or the display mode.
public enum VRRDriver {
    static let property = "NVRMVariableRefresh"

    /// Runs `body` on the first framebuffer that publishes the property. The setting is shared by every display.
    private static func withFramebuffer<T>(_ body: (io_service_t) -> T) -> T? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("NVRMNVDAFramebuffer"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            if IORegistryEntryCreateCFProperty(service, property as CFString, kCFAllocatorDefault, 0) != nil { return body(service) }
        }
        return nil
    }

    /// False with an older driver, or when VRR was not allowed at startup.
    public static var isAvailable: Bool { withFramebuffer { _ in true } ?? false }

    @discardableResult
    public static func set(_ policy: Int) -> Bool {
        withFramebuffer { IORegistryEntrySetCFProperties($0, [property: policy] as CFDictionary) == KERN_SUCCESS } ?? false
    }

    private static func read(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : nil
    }
    public static var policy: Int? { read("debug.nvrmfb_vrr") }
    public static var isRunning: Bool { read("debug.nvrmfb_vrr_active") == 1 }
    /// Allowed, but held at the fixed rate: newer drivers run VRR only while frames come evenly, because an uneven
    /// stream such as the desktop makes the panel flicker. Older drivers have no such switch and start at once.
    public static var isWaitingForSteadyFrames: Bool {
        waitsForSteadyFrames(policy: policy, steadyOnly: read("debug.nvrmfb_vrr_steady"), running: isRunning)
    }
    static func waitsForSteadyFrames(policy: Int?, steadyOnly: Int?, running: Bool) -> Bool {
        policy == 2 && steadyOnly == 1 && !running
    }
}

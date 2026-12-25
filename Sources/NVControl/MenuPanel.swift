import AppKit
import NVControlCore
import SwiftUI

/// A separate process keeps the menu agent free of persistent Metal allocations.
/// Only explicit button actions return a command to the launching agent.
@MainActor
final class MenuPanel: NSPanel {
    static let width: CGFloat = 356
    private static let height: CGFloat = 596
    private var outsideClick: Any?
    private var anchor = NSPoint.zero
    private var available = NSRect.zero
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(viewModel: AppViewModel, anchor: NSPoint) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.height),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.anchor = anchor
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: anchor.x, y: anchor.y - 1)) }
        available = (screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1024, height: 768)
        level = .popUpMenu
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        hasShadow = true
        backgroundColor = .clear
        appearance = NSAppearance(named: .darkAqua)
        let content = ScrollView {
            MenuBarPopoverView(viewModel: viewModel, onAction: { [weak self] in self?.finish($0) })
                .fixedSize(horizontal: false, vertical: true)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(NVTheme.canvasBg)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(NVTheme.hairline))
        .task { await viewModel.loadMenuPresets() }
        .task { await viewModel.pollMenuSensors() }
        let host = NSHostingController(rootView: content)
        host.sizingOptions = []
        contentViewController = host
        // Pick a stable height once, before ordering the window on screen.
        // Short displays and extra fan controllers can scroll inside the panel.
        resize(to: Self.height + (VRRDriver.isAvailable ? VRRControl.panelHeight : 0))
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] _ in self?.close()
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(dismissPanel),
                                                          name: NSWorkspace.willSleepNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(dismissPanel),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    @objc private func dismissPanel(_ note: Notification) { close() }

    private func resize(to requested: CGFloat) {
        let top = min(anchor.y, available.maxY) - 5
        let height = min(ceil(requested), top - available.minY - 6)
        guard height > 0 else { return }
        let x = min(max(available.minX + 6, anchor.x - Self.width / 2), available.maxX - Self.width - 6)
        let target = NSRect(x: x.rounded(), y: top - height, width: Self.width, height: height)
        if frame != target { setFrame(target, display: true) }
    }

    override func cancelOperation(_ sender: Any?) { close() }

    private func finish(_ command: String) {
        FileHandle.standardOutput.write(Data("NVControlMenu:\(command)\n".utf8))
        close()
    }

    override func close() {
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        outsideClick = nil
        super.close()
        NSApp.terminate(nil)
    }
}

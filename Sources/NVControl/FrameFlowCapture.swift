import AppKit
import NVControlCore
import SwiftUI

/// Local visual smoke test. Keep the panel off the desktop and never save
/// WindowServer log messages, identifiers, or raw command-buffer records.
@MainActor
func captureFlowPanel(at directory: URL, language: AppLanguage) async -> Bool {
    NSApp.setActivationPolicy(.prohibited)
    let model = FrameFlowModel()
    model.timings = CommandLine.arguments.contains("--with-submission-timing")
    let panel = FrameFlowPanel(model: model, l: L10n(lang: language), visible: true)
    let hosted = NSHostingView(rootView: panel)
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: hosted.fittingSize),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = hosted
    defer { window.close() }
    func capture(_ name: String) throws {
        hosted.layoutSubtreeIfNeeded()
        guard let rep = hosted.bitmapImageRepForCachingDisplay(in: hosted.bounds) else { throw CocoaError(.fileWriteUnknown) }
        hosted.cacheDisplay(in: hosted.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: directory.appendingPathComponent(name + ".png"), options: .atomic)
    }
    do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        hosted.layoutSubtreeIfNeeded()
        for _ in 0..<65 where model.samples.count < 4 { try await Task.sleep(for: .milliseconds(100)) }
        guard let update = model.update else { throw CocoaError(.fileReadUnknown) }
        print("Live samples", model.samples.count, "displays",update.displays.count,
              "heads", update.displays.compactMap(\.head), "CPU", update.timings.commit.count,
              "accepted", update.timings.acceptance.count, "GPU", update.timings.completion.count,
              "copy ms", update.interval?.copyMS ?? -1, "flips", update.interval?.latched ?? 0)
        try capture("live")
        try await Task.sleep(for: .milliseconds(280))
        try capture("live-next")
        model.paused = true
        model.selectedIndex = 1
        try await Task.sleep(for: .milliseconds(300))
        try capture("paused")
        model.archive = true
        try await Task.sleep(for: .milliseconds(730))
        try capture("replay")
        return true
    } catch {
        print("Flow capture failed", error)
        return false
    }
}

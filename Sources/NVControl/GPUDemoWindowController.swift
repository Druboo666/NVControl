import AppKit
import ImageIO
import Metal
import MetalFX
import NVControlCore
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers
import simd

private struct SceneBVHRig {
    let instanceCount: Int
    let instanceBlasIndices: [Int]
    let instanceTriOffsets: [UInt32]
    let totalTriangles: Int
    let blasList: [MTLAccelerationStructure]
    let tlasList: [MTLAccelerationStructure]
    let tlasScratches: [MTLBuffer]
    let tlasArgBufs: [MTLBuffer]
    let triNormalsBuf: MTLBuffer
    let instBuffers: [MTLBuffer]
    let metaBuffers: [MTLBuffer]
}

private final class InteractiveMetalView: NSView {
    let metalLayer = CAMetalLayer()
    var onDragDelta: ((Float, Float, Float) -> Void)?
    var onScrollZoom: ((Float) -> Void)?
    var onDoubleClick: (() -> Void)?
    private var lastDragPt: NSPoint = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = metalLayer
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        lastDragPt = pt
        if event.clickCount == 2 {
            onDoubleClick?()
        } else {
            let normX = Float(pt.x / max(1.0, bounds.width))
            onDragDelta?(0, 0, min(max(normX, 0.02), 0.98))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let dx = Float(pt.x - lastDragPt.x)
        let dy = Float(pt.y - lastDragPt.y)
        lastDragPt = pt
        let normX = Float(pt.x / max(1.0, bounds.width))
        onDragDelta?(dx, dy, min(max(normX, 0.02), 0.98))
    }

    override func scrollWheel(with event: NSEvent) {
        onScrollZoom?(Float(event.scrollingDeltaY))
    }
}

private final class TelemetryOverlayView: NSView {
    private var samples: [Float] = []
    private var fpsText: String = "—"
    private var detailText: String = ""
    private var subText: String = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.backgroundColor = NSColor(red: 0.055, green: 0.063, blue: 0.075, alpha: 0.80).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 1.0, alpha: 0.11).cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(fps: Double, frameMs: Double, mrays: Double, backend: String, detail: String) {
        fpsText = String(format: "%.0f FPS", fps)
        detailText = String(format: "%.1f ms  ·  %.1f MRays/s", frameMs, mrays)
        subText = "\(backend)  ·  \(detail)"
        samples.append(Float(frameMs))
        if samples.count > 64 {
            samples.removeFirst(samples.count - 64)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let fpsAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .bold),
            .foregroundColor: NSColor(red: 0.463, green: 0.725, blue: 0.0, alpha: 1.0)
        ]
        (fpsText as NSString).draw(at: NSPoint(x: 12, y: bounds.height - 29), withAttributes: fpsAttrs)

        let detAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor(white: 0.90, alpha: 1.0)
        ]
        (detailText as NSString).draw(at: NSPoint(x: 108, y: bounds.height - 24), withAttributes: detAttrs)

        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor(white: 0.62, alpha: 1.0)
        ]
        (subText as NSString).draw(at: NSPoint(x: 12, y: bounds.height - 46), withAttributes: subAttrs)

        let graphRect = CGRect(x: 12, y: 10, width: bounds.width - 24, height: 28)
        ctx.setFillColor(NSColor(white: 1.0, alpha: 0.04).cgColor)
        ctx.fill(graphRect)

        guard samples.count >= 2 else { return }
        let maxMs = max(33.3, samples.max() ?? 33.3)
        let path = CGMutablePath()
        let fill = CGMutablePath()

        for (i, ms) in samples.enumerated() {
            let x = graphRect.minX + graphRect.width * CGFloat(i) / CGFloat(max(samples.count - 1, 1))
            let norm = CGFloat(min(max(ms / maxMs, 0.04), 1.0))
            let y = graphRect.minY + norm * (graphRect.height - 3)
            if i == 0 {
                path.move(to: CGPoint(x: x, y: y))
                fill.move(to: CGPoint(x: x, y: graphRect.minY))
                fill.addLine(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
                fill.addLine(to: CGPoint(x: x, y: y))
            }
        }
        fill.addLine(to: CGPoint(x: graphRect.maxX, y: graphRect.minY))
        fill.closeSubpath()

        ctx.setFillColor(NSColor(red: 0.463, green: 0.725, blue: 0.0, alpha: 0.22).cgColor)
        ctx.addPath(fill)
        ctx.fillPath()

        ctx.setStrokeColor(NSColor(red: 0.463, green: 0.725, blue: 0.0, alpha: 0.92).cgColor)
        ctx.setLineWidth(1.5)
        ctx.addPath(path)
        ctx.strokePath()
    }
}

@MainActor
final class GPUDemoWindowController: NSObject, NSWindowDelegate {
    private static let lowW = 640
    private static let lowH = 360
    private static let outW = 1440
    private static let outH = 810
    private static let bloomW = 360
    private static let bloomH = 202
    private static let maxInFlight = 3
    private static let benchmarkDurationSec: Double = 20.0
    private static let stressLoopDurationSec: Double = 10.0
    private static let stressTargetLoops: Int = 20

    private var window: NSWindow?
    private var metalView: InteractiveMetalView?
    private var hudOverlay: TelemetryOverlayView?
    private var resultHostView: NSHostingView<BenchmarkResultView>?

    private var statusLabel: NSTextField?
    private var hintLabel: NSTextField?
    private var modeSegment: NSSegmentedControl?
    private var rtToggleButton: NSButton?
    private var benchButton: NSButton?
    private var stressButton: NSButton?
    private var timer: Timer?

    private var l10n = L10n(lang: .en)
    private var mode: GPUDemoMode = .dlssSplit
    private var rtEffectsEnabled: Bool = true
    private var manualSplit: Bool = false
    private var manualSplitX: Float = 0.5
    private var forceScalerReset: Bool = true
    private var lastCameraCut: Int = -1

    // Free orbit camera overrides (active when user drags in fullscreen modes)
    private var userOrbitActive: Bool = false
    private var userYaw: Float = 0.0
    private var userPitch: Float = 0.20
    private var userDistance: Float = 5.4

    // 3DMark-style Benchmark & 20-Loop Stress Test state + Live Telemetry Recorder
    private var benchmarkActive: Bool = false
    private var stressTestActive: Bool = false
    private var benchmarkStartTime: Double = 0
    private var benchmarkFrameTimesMs: [Double] = []
    private var benchmarkPeakMrays: Double = 0
    private var stressLoopIndex: Int = 0
    private var stressLoopFrameTimesMs: [Double] = []
    private var stressLoopAvgFpsList: [Double] = []
    private var telemetryPoints: [BenchmarkTelemetryPoint] = []
    private var telemetryTask: Task<Void, Never>?
    private var latestSmiSnap: SmiSnapshot = SmiSnapshot()
    private var smiBinaryPath: String? = nil
    private var lastTelemetrySampleTime: Double = 0
    private var recentFpsWindow: Double = 0
    private var recentFrameMsWindow: Double = 16.6
    private var previousRunCompare: (fps: Double, label: String)? = nil
    private var lastFrameTimestamp: Double = 0

    // Metal / Ray Tracing / PBR Textures / Bloom / DLSS state
    private var device: MTLDevice?
    private var queue: MTLCommandQueue?
    private var horizonPSO: MTLComputePipelineState?
    private var fallbackPSO: MTLComputePipelineState?
    private var bloomDownPSO: MTLComputePipelineState?
    private var bloomBlurHPSO: MTLComputePipelineState?
    private var bloomBlurVPSO: MTLComputePipelineState?
    private var blitPSO: MTLRenderPipelineState?
    private var scaler: MTLFXTemporalScaler?
    private var scalerClassName: String = "Unavailable"

    private var horizonRig: SceneBVHRig?
    private var helmetUVBuf: MTLBuffer?
    private var helmetAlbedoTex: MTLTexture?
    private var helmetMRTex: MTLTexture?
    private var helmetEmissiveTex: MTLTexture?

    private var lowColorTex: MTLTexture?
    private var lowDepthTex: MTLTexture?
    private var lowMotionTex: MTLTexture?
    private var dlssOutTex: MTLTexture?
    private var nativeColorTex: MTLTexture?
    private var nativeDepthTex: MTLTexture?
    private var nativeMotionTex: MTLTexture?
    private var bloomTexA: MTLTexture?
    private var bloomTexB: MTLTexture?

    private let frameSemaphore = DispatchSemaphore(value: maxInFlight)
    private var ringIndex: Int = 0
    private var frameIndex: UInt32 = 0
    private var startTime: Double = 0
    private var prevTime: Double = 0
    private var prevModels: [simd_float4x4] = []
    private var prevCamera: CameraBasis = CameraBasis.lookAt(eye: SIMD3(-2.5, 1.1, -2.5), target: SIMD3(0.35, 0.8, 2.15))
    private var fpsAccumStart: Double = 0
    private var fpsFrames: Int = 0
    private var raysAccum: Double = 0
    private var lastErrorMessage: String?

    private var usingBVHRayTracing: Bool {
        horizonRig != nil && horizonPSO != nil
    }

    private var totalTriangles: Int {
        horizonRig?.totalTriangles ?? 0
    }

    func present(mode initialMode: GPUDemoMode, language: AppLanguage) {
        l10n = L10n(lang: language)
        self.mode = initialMode
        self.rtEffectsEnabled = true
        self.manualSplit = false
        self.userOrbitActive = false
        self.benchmarkActive = false
        self.stressTestActive = false
        self.forceScalerReset = true
        self.lastCameraCut = -1

        if let existing = window {
            dismissResultOverlay()
            modeSegment?.selectedSegment = initialMode.rawValue
            rtToggleButton?.state = .on
            resetTemporalState()
            updateLocalizedChrome()
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        smiBinaryPath = SystemAccess.locateSmiBinary()
        guard setupMetalPipeline() else {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = l10n.t("Không thể khởi tạo GPU Benchmark", "Unable to Initialize GPU Benchmark")
            alert.informativeText = lastErrorMessage ?? l10n.t("Không tìm thấy thiết bị Metal tương thích.", "No compatible Metal device was found.")
            alert.addButton(withTitle: l10n.t("OK", "OK"))
            alert.runModal()
            return
        }

        buildWindow()
        startRenderLoop()
    }

    func closeDemo() {
        if let win = window {
            win.close()
        } else {
            teardown()
        }
    }

    func updateLanguage(_ language: AppLanguage) {
        guard l10n.lang != language else { return }
        l10n = L10n(lang: language)
        updateLocalizedChrome()
        resultHostView?.rootView.l10n = l10n
    }

    /// Headless visual verification helper: renders 4 converged cinema cuts through the exact live
    /// RTX Metal BVH + DLSS 4 + Bloom + ACES Blit pipeline and writes PNG screenshots to `outputDir`.
    func renderHeadlessDumps(mode dumpMode: GPUDemoMode, outputDir: String) -> Bool {
        self.mode = dumpMode
        self.rtEffectsEnabled = true
        self.manualSplit = true
        self.manualSplitX = 0.52
        self.userOrbitActive = false
        self.benchmarkActive = false
        self.stressTestActive = false
        guard setupMetalPipeline(),
              let dev = device,
              let q = queue else {
            return false
        }

        let td = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: Self.outW,
            height: Self.outH,
            mipmapped: false
        )
        td.storageMode = .managed
        td.usage = [.renderTarget, .shaderRead]
        guard let outTex = dev.makeTexture(descriptor: td) else { return false }

        try? FileManager.default.createDirectory(atPath: outputDir, withIntermediateDirectories: true)
        let samples: [(String, Float)] = [
            ("cut0_corridor.png", 1.8),
            ("cut1_iondrive.png", 7.2),
            ("cut2_pbr_artifacts.png", 12.1),
            ("cut3_reverse.png", 17.4)
        ]

        var allOk = true
        for (filename, targetT) in samples {
            // Warm up 10 frames so NVIDIA DLSS 4 temporal accumulation & motion vectors converge!
            lastCameraCut = -1
            forceScalerReset = true
            frameIndex = 0
            for step in 0..<10 {
                let t = max(0.05, targetT - Float(9 - step) * 0.0166)
                guard let cb = q.makeCommandBuffer() else { return false }
                encodePipelineFrame(cb: cb, drawableTex: outTex, t: t, pt: max(0.0, t - 0.0166), splitX: 0.52)
                if step == 9, let be = cb.makeBlitCommandEncoder() {
                    be.synchronize(resource: outTex)
                    be.endEncoding()
                }
                cb.commit()
                cb.waitUntilCompleted()
                if cb.error != nil {
                    fputs("[NVControl-GPUDemo] dump commandBuffer error: \(cb.error!.localizedDescription)\n", stderr)
                    allOk = false
                }
            }
            let outPath = (outputDir as NSString).appendingPathComponent(filename)
            if !writeBGRA8TexturePNG(outTex, to: outPath) {
                allOk = false
            } else {
                fputs("[NVControl-GPUDemo] dumped \(outPath)\n", stderr)
            }
        }
        teardown()
        return allOk
    }

    private func writeBGRA8TexturePNG(_ tex: MTLTexture, to path: String) -> Bool {
        let w = tex.width
        let h = tex.height
        let bpr = w * 4
        var bgra = [UInt8](repeating: 0, count: h * bpr)
        tex.getBytes(&bgra, bytesPerRow: bpr, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        // Convert BGRA -> RGBA for CGImage
        var i = 0
        while i + 3 < bgra.count {
            let b = bgra[i]
            bgra[i] = bgra[i + 2]
            bgra[i + 2] = b
            bgra[i + 3] = 255
            i += 4
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(bgra) as CFData),
              let cgImg = CGImage(
                width: w,
                height: h,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: bpr,
                space: cs,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ),
              let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(dest, cgImg, nil)
        return CGImageDestinationFinalize(dest)
    }

    // MARK: - Window & Pro 3DMark Benchmark Chrome

    private func buildWindow() {
        let frame = NSRect(x: 0, y: 0, width: 1320, height: 816)
        let win = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.delegate = self
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = NSColor(red: 0.055, green: 0.063, blue: 0.075, alpha: 1.0)
        win.minSize = NSSize(width: 1080, height: 660)
        win.center()

        guard let root = win.contentView else { return }
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor(red: 0.055, green: 0.063, blue: 0.075, alpha: 1.0).cgColor

        let benchBtn = NSButton(title: "", target: self, action: #selector(toggleBenchmarkRun(_:)))
        benchBtn.bezelStyle = .rounded
        benchBtn.font = .systemFont(ofSize: 11.5, weight: .semibold)
        benchBtn.contentTintColor = NSColor(red: 0.463, green: 0.725, blue: 0.0, alpha: 1.0)
        benchButton = benchBtn

        let stressBtn = NSButton(title: "", target: self, action: #selector(toggleStressTestRun(_:)))
        stressBtn.bezelStyle = .rounded
        stressBtn.font = .systemFont(ofSize: 11.5, weight: .medium)
        stressButton = stressBtn

        let rtBtn = NSButton(checkboxWithTitle: "", target: self, action: #selector(rtToggleChanged(_:)))
        rtBtn.state = rtEffectsEnabled ? .on : .off
        rtBtn.font = .systemFont(ofSize: 11.5, weight: .medium)
        rtToggleButton = rtBtn

        let seg = NSSegmentedControl(
            labels: ["", "", "", ""],
            trackingMode: .selectOne,
            target: self,
            action: #selector(modeSegmentChanged(_:))
        )
        seg.selectedSegment = mode.rawValue
        modeSegment = seg

        let topBar = BenchmarkToolbar(
            benchmarkButton: benchBtn,
            stressButton: stressBtn,
            rayTracingButton: rtBtn,
            modeControl: seg
        )
        root.addSubview(topBar)
        statusLabel = topBar.statusLabel
        hintLabel = topBar.hintLabel

        let view = InteractiveMetalView(frame: .zero)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.metalLayer.device = device
        view.metalLayer.pixelFormat = .bgra8Unorm
        view.metalLayer.framebufferOnly = true
        view.metalLayer.displaySyncEnabled = true
        view.metalLayer.drawableSize = CGSize(width: Self.outW, height: Self.outH)
        view.onDragDelta = { [weak self] dx, dy, normX in
            guard let self else { return }
            if self.mode == .dlssSplit {
                self.manualSplit = true
                self.manualSplitX = normX
            } else if !self.benchmarkActive {
                self.userOrbitActive = true
                self.userYaw -= dx * 0.0085
                self.userPitch = min(max(self.userPitch + dy * 0.0065, -0.05), 0.72)
            }
        }
        view.onScrollZoom = { [weak self] deltaY in
            guard let self, !self.benchmarkActive, self.mode != .dlssSplit else { return }
            self.userOrbitActive = true
            self.userDistance = min(max(self.userDistance - deltaY * 0.06, 2.6), 11.0)
        }
        view.onDoubleClick = { [weak self] in
            guard let self else { return }
            if self.mode == .dlssSplit {
                self.manualSplit = false
            } else {
                self.userOrbitActive = false
            }
        }
        root.addSubview(view)
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: root.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            view.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
        metalView = view

        let hud = TelemetryOverlayView(frame: NSRect(x: 16, y: 16, width: 316, height: 84))
        hud.autoresizingMask = [.maxXMargin, .maxYMargin]
        root.addSubview(hud)
        hudOverlay = hud

        window = win
        updateLocalizedChrome()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func dismissResultOverlay() {
        resultHostView?.removeFromSuperview()
        resultHostView = nil
    }

    private func showResultOverlay(report: BenchmarkRunReport) {
        dismissResultOverlay()
        guard let root = window?.contentView, let metalView else { return }
        let view = BenchmarkResultView(
            report: report,
            l10n: l10n,
            onCompareAlternate: { [weak self] in
                guard let self else { return }
                self.previousRunCompare = (
                    fps: report.avgFps,
                    label: report.isNativeRT ? "Native RT" : "DLSS 4"
                )
                let nextMode: GPUDemoMode = (self.mode == .rtNative) ? .rtDlss : .rtNative
                self.mode = nextMode
                self.modeSegment?.selectedSegment = nextMode.rawValue
                self.startTimedRun(stressTest: false)
            },
            onRunStressTest: { [weak self] in
                self?.startTimedRun(stressTest: true)
            },
            onClose: { [weak self] in
                self?.dismissResultOverlay()
            }
        )
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(host)
        let height = host.heightAnchor.constraint(equalToConstant: view.preferredHeight)
        height.priority = .defaultHigh
        NSLayoutConstraint.activate([
            host.centerXAnchor.constraint(equalTo: metalView.centerXAnchor),
            host.centerYAnchor.constraint(equalTo: metalView.centerYAnchor),
            host.topAnchor.constraint(greaterThanOrEqualTo: metalView.topAnchor, constant: 12),
            host.bottomAnchor.constraint(lessThanOrEqualTo: metalView.bottomAnchor, constant: -12),
            host.widthAnchor.constraint(equalToConstant: BenchmarkResultView.panelWidth),
            height
        ])
        resultHostView = host
    }

    private func updateLocalizedChrome() {
        window?.title = l10n.t(
            "NVControl — Port Horizon RTX · NVIDIA DLSS 4 & Dò tia Metal BVH",
            "NVControl — Port Horizon RTX · NVIDIA DLSS 4 & Metal BVH Ray Tracing"
        )
        rtToggleButton?.title = l10n.t("GGX RT + RTAO", "GGX RT + RTAO")

        if benchmarkActive && !stressTestActive {
            benchButton?.title = l10n.t("Dừng Benchmark", "Stop Benchmark")
        } else {
            benchButton?.title = l10n.t("Benchmark (20s)", "Benchmark (20s)")
        }

        if benchmarkActive && stressTestActive {
            stressButton?.title = l10n.t("Dừng Stress", "Stop Stress")
        } else {
            stressButton?.title = l10n.t("Stress (20×)", "Stress (20×)")
        }

        let labels: [String] = [
            l10n.t("Chia đôi", "Split"),
            l10n.t("RT + DLSS 4", "RT + DLSS 4"),
            l10n.t("RT Gốc", "Native RT"),
            l10n.t("Gốc 360p", "Raw 360p")
        ]
        for (idx, text) in labels.enumerated() {
            modeSegment?.setLabel(text, forSegment: idx)
        }
        updateHintLine()
    }

    private func updateHintLine() {
        let rtTag = usingBVHRayTracing
            ? l10n.t(
                "Port Horizon BVH (\(totalTriangles.formatted()) tris · Space Ship Hallway + Primary Ion Drive + DamagedHelmet PBR + Rồng Chrome)",
                "Port Horizon BVH (\(totalTriangles.formatted()) tris · Space Ship Hallway + Primary Ion Drive + PBR Helmet + Chrome Dragon)")
            : l10n.t("Chế độ dự phòng", "Fallback mode")

        if benchmarkActive {
            if stressTestActive {
                hintLabel?.stringValue = l10n.t(
                    "Đang chạy Stress Test 20 vòng (đo ổn định nhiệt & xung nhịp, bấm Dừng sau ≥2 vòng để xem bảng điểm) · \(rtTag)",
                    "Running 20-loop Thermal Stress Test (stop after ≥2 loops to inspect stability) · \(rtTag)")
            } else {
                hintLabel?.stringValue = l10n.t(
                    "Đang chạy 4 góc quay điện ảnh (20s) + ghi biểu đồ Nhiệt / Xung / Điện… · \(rtTag)",
                    "Running 4-cut cinema benchmark (20s) + recording Temp / Clock / Power telemetry… · \(rtTag)")
            }
            return
        }

        switch mode {
        case .dlssSplit:
            hintLabel?.stringValue = l10n.t(
                "TRÁI: NVIDIA DLSS 4 (1440×810) | PHẢI: Gốc 640×360 · Kéo vạch so sánh · \(rtTag)",
                "LEFT: NVIDIA DLSS 4 (1440×810) | RIGHT: Raw 640×360 · Drag divider · \(rtTag)")
        case .rtDlss:
            hintLabel?.stringValue = l10n.t(
                "Kéo xoay camera, cuộn zoom, nhấp đúp 4 góc quay điện ảnh · \(rtTag)",
                "Drag to orbit, scroll to zoom, double-click for 4-cut cinema camera · \(rtTag)")
        case .rtNative:
            hintLabel?.stringValue = l10n.t(
                "Ray Tracing gốc 1440×810 (5× số tia) · Bấm 'Benchmark (20s)' hoặc 'Stress (20×)' · \(rtTag)",
                "Native 1440×810 RT (5× rays) · Click 'Benchmark (20s)' or 'Stress (20×)' · \(rtTag)")
        case .rawLowRes:
            hintLabel?.stringValue = l10n.t(
                "Đầu vào 640×360 chưa qua DLSS · Kéo chuột xoay camera tự do · \(rtTag)",
                "Raw 640×360 input without DLSS · Drag to orbit camera · \(rtTag)")
        }
    }

    @objc private func modeSegmentChanged(_ sender: NSSegmentedControl) {
        if let next = GPUDemoMode(rawValue: sender.selectedSegment) {
            cancelActiveRun(showReport: false)
            dismissResultOverlay()
            mode = next
            forceScalerReset = true
            updateLocalizedChrome()
        }
    }

    @objc private func rtToggleChanged(_ sender: NSButton) {
        rtEffectsEnabled = (sender.state == .on)
    }

    @objc private func toggleBenchmarkRun(_ sender: NSButton) {
        if benchmarkActive {
            cancelActiveRun(showReport: stressTestActive && stressLoopAvgFpsList.count >= 2)
            return
        }
        startTimedRun(stressTest: false)
    }

    @objc private func toggleStressTestRun(_ sender: NSButton) {
        if benchmarkActive {
            cancelActiveRun(showReport: stressTestActive && stressLoopAvgFpsList.count >= 2)
            return
        }
        startTimedRun(stressTest: true)
    }

    private func startTimedRun(stressTest: Bool) {
        if mode == .dlssSplit || mode == .rawLowRes {
            mode = .rtDlss
            modeSegment?.selectedSegment = GPUDemoMode.rtDlss.rawValue
        }
        dismissResultOverlay()
        userOrbitActive = false
        rtEffectsEnabled = true
        rtToggleButton?.state = .on
        metalView?.metalLayer.displaySyncEnabled = false
        benchmarkActive = true
        stressTestActive = stressTest
        benchmarkStartTime = CACurrentMediaTime()
        lastTelemetrySampleTime = benchmarkStartTime
        benchmarkFrameTimesMs.removeAll(keepingCapacity: true)
        benchmarkPeakMrays = 0
        stressLoopIndex = 0
        stressLoopFrameTimesMs.removeAll(keepingCapacity: true)
        stressLoopAvgFpsList.removeAll(keepingCapacity: true)
        telemetryPoints.removeAll(keepingCapacity: true)
        lastCameraCut = -1
        forceScalerReset = true
        startTelemetryRecorder()
        updateLocalizedChrome()
    }

    private func cancelActiveRun(showReport: Bool) {
        let wasStress = stressTestActive
        benchmarkActive = false
        stressTestActive = false
        stopTelemetryRecorder()
        metalView?.metalLayer.displaySyncEnabled = true
        updateLocalizedChrome()
        if showReport && wasStress && !benchmarkFrameTimesMs.isEmpty {
            finishBenchmark(wasStressTest: true)
        }
    }

    private func startTelemetryRecorder() {
        telemetryTask?.cancel()
        let path = smiBinaryPath
        telemetryTask = Task { [weak self] in
            while !Task.isCancelled {
                let snap = await SystemAccess.pollSmi(smiPath: path, gpuIndex: 0)
                await MainActor.run {
                    if snap.available {
                        self?.latestSmiSnap = snap
                    }
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func stopTelemetryRecorder() {
        telemetryTask?.cancel()
        telemetryTask = nil
    }

    private func finishBenchmark(wasStressTest: Bool) {
        let runDuration = max(1.0, CACurrentMediaTime() - benchmarkStartTime)
        benchmarkActive = false
        stressTestActive = false
        stopTelemetryRecorder()
        metalView?.metalLayer.displaySyncEnabled = true
        updateLocalizedChrome()
        guard !benchmarkFrameTimesMs.isEmpty else { return }

        let sorted = benchmarkFrameTimesMs.sorted()
        let avgMs = sorted.reduce(0, +) / Double(sorted.count)
        let avgFps = avgMs > 0 ? (1000.0 / avgMs) : 0
        let p99Idx = min(sorted.count - 1, Int(Double(sorted.count) * 0.99))
        let p999Idx = min(sorted.count - 1, Int(Double(sorted.count) * 0.999))
        let onePercentLowFps = sorted[p99Idx] > 0 ? (1000.0 / sorted[p99Idx]) : 0
        let zeroPointOneLowFps = sorted[p999Idx] > 0 ? (1000.0 / sorted[p999Idx]) : 0
        let maxFps = (sorted.first ?? avgMs) > 0 ? (1000.0 / (sorted.first ?? avgMs)) : avgFps

        let resMultiplier: Double = (mode == .rtNative) ? 1.85 : 1.0
        let score = Int((avgFps * 52.0 * resMultiplier + onePercentLowFps * 20.0 * resMultiplier).rounded())

        let grade: String
        if score >= 8500 { grade = "LEGENDARY" }
        else if score >= 5500 { grade = "EXCELLENT" }
        else if score >= 3200 { grade = "GREAT" }
        else { grade = "SOLID" }

        let modeName: String = (mode == .rtNative)
            ? l10n.t("RT Gốc 1440×810 (Native)", "Native 1440×810 RT")
            : "RT + NVIDIA DLSS 4 (640×360 → 1440×810)"

        var stabilityPct: Double? = nil
        var bestLoop: Double? = nil
        var worstLoop: Double? = nil
        if wasStressTest && stressLoopAvgFpsList.count >= 2 {
            let best = stressLoopAvgFpsList.max() ?? avgFps
            let worst = stressLoopAvgFpsList.min() ?? avgFps
            bestLoop = best
            worstLoop = worst
            stabilityPct = best > 0 ? min(100.0, (worst / best) * 100.0) : 100.0
        }

        let iso = ISO8601DateFormatter().string(from: Date())
        let report = BenchmarkRunReport(
            timestamp: iso,
            sceneTitle: "Port Horizon RTX",
            modeTitle: modeName,
            isNativeRT: mode == .rtNative,
            isStressTest: wasStressTest,
            score: score,
            gradeLabel: grade,
            avgFps: avgFps,
            onePercentLowFps: onePercentLowFps,
            zeroPointOnePercentLowFps: zeroPointOneLowFps,
            peakFps: maxFps,
            avgFrameMs: avgMs,
            peakMrays: benchmarkPeakMrays,
            totalTriangles: totalTriangles,
            gpuName: device?.name ?? "NVIDIA GPU",
            scalerName: (mode == .rtNative) ? "Native RT" : scalerClassName,
            durationSec: runDuration,
            stressLoopsCompleted: stressLoopAvgFpsList.count,
            stressLoopsTarget: Self.stressTargetLoops,
            stressStabilityPct: stabilityPct,
            stressBestLoopFps: bestLoop,
            stressWorstLoopFps: worstLoop,
            previousCompareFps: previousRunCompare?.fps,
            previousCompareLabel: previousRunCompare?.label,
            telemetry: telemetryPoints
        )

        showResultOverlay(report: report)
    }

    func windowWillClose(_ notification: Notification) {
        teardown()
    }

    private func teardown() {
        timer?.invalidate()
        timer = nil
        stopTelemetryRecorder()
        benchmarkActive = false
        stressTestActive = false
        if let q = queue, let syncCB = q.makeCommandBuffer() {
            syncCB.commit()
            syncCB.waitUntilCompleted()
        }
        dismissResultOverlay()
        window?.delegate = nil
        metalView = nil
        hudOverlay = nil
        statusLabel = nil
        hintLabel = nil
        modeSegment = nil
        rtToggleButton = nil
        benchButton = nil
        stressButton = nil
        window = nil
        scaler = nil
        horizonRig = nil
        helmetUVBuf = nil
        helmetAlbedoTex = nil
        helmetMRTex = nil
        helmetEmissiveTex = nil
        lowColorTex = nil
        lowDepthTex = nil
        lowMotionTex = nil
        dlssOutTex = nil
        nativeColorTex = nil
        nativeDepthTex = nil
        nativeMotionTex = nil
        bloomTexA = nil
        bloomTexB = nil
        horizonPSO = nil
        bloomDownPSO = nil
        bloomBlurHPSO = nil
        bloomBlurVPSO = nil
        fallbackPSO = nil
        blitPSO = nil
        queue = nil
        device = nil
    }

    // MARK: - Metal / BVH / PBR / MetalFX DLSS Setup

    private func pickPreferredDevice() -> MTLDevice? {
        let all = MTLCopyAllDevices()
        return all.first(where: {
            $0.name.localizedCaseInsensitiveContains("nvidia")
                || $0.name.localizedCaseInsensitiveContains("rtx")
                || $0.name.localizedCaseInsensitiveContains("gtx")
                || $0.name.localizedCaseInsensitiveContains("quadro")
        }) ?? all.first(where: { !$0.isLowPower }) ?? MTLCreateSystemDefaultDevice()
    }

    private func setupMetalPipeline() -> Bool {
        lastErrorMessage = nil
        guard let dev = pickPreferredDevice(), let q = dev.makeCommandQueue() else {
            lastErrorMessage = l10n.t("Không tìm thấy thiết bị Metal.", "No Metal device available.")
            return false
        }
        self.device = dev
        self.queue = q

        do {
            let baseLib = try dev.makeLibrary(source: Self.baseShadersMSL, options: nil)
            if let fn = baseLib.makeFunction(name: "render_analytic") {
                fallbackPSO = try dev.makeComputePipelineState(function: fn)
            }
            let rpd = MTLRenderPipelineDescriptor()
            rpd.vertexFunction = baseLib.makeFunction(name: "blit_vs")
            rpd.fragmentFunction = baseLib.makeFunction(name: "blit_fs")
            rpd.colorAttachments[0].pixelFormat = .bgra8Unorm
            blitPSO = try dev.makeRenderPipelineState(descriptor: rpd)

            let bloomLib = try dev.makeLibrary(source: RTPostShaders.bloomShadersMSL, options: nil)
            if let fDown = bloomLib.makeFunction(name: "bloom_downsample"),
               let fH = bloomLib.makeFunction(name: "bloom_blur_h"),
               let fV = bloomLib.makeFunction(name: "bloom_blur_v") {
                bloomDownPSO = try dev.makeComputePipelineState(function: fDown)
                bloomBlurHPSO = try dev.makeComputePipelineState(function: fH)
                bloomBlurVPSO = try dev.makeComputePipelineState(function: fV)
            }
        } catch {
            lastErrorMessage = l10n.t("Lỗi shader: \(error.localizedDescription)", "Shader error: \(error.localizedDescription)")
            return false
        }

        if dev.supportsRaytracing {
            setupPortHorizonRayTracing(device: dev, queue: q)
        }
        fputs("[NVControl-GPUDemo] device=\(dev.name) portHorizonRT=\(usingBVHRayTracing) tris=\(totalTriangles)\n", stderr)

        if MTLFXTemporalScalerDescriptor.supportsDevice(dev) {
            let desc = MTLFXTemporalScalerDescriptor()
            desc.inputWidth = Self.lowW
            desc.inputHeight = Self.lowH
            desc.outputWidth = Self.outW
            desc.outputHeight = Self.outH
            desc.colorTextureFormat = .rgba16Float
            desc.depthTextureFormat = .r32Float
            desc.motionTextureFormat = .rg16Float
            desc.outputTextureFormat = .rgba16Float
            desc.isAutoExposureEnabled = true
            if let sc = desc.makeTemporalScaler(device: dev) {
                scaler = sc
                scalerClassName = NSStringFromClass(type(of: sc))
            } else {
                scalerClassName = "Unavailable"
            }
        } else {
            scalerClassName = "Unsupported"
        }
        fputs("[NVControl-GPUDemo] scaler=\(scalerClassName)\n", stderr)

        func makeTex(_ fmt: MTLPixelFormat, _ w: Int, _ h: Int, extra: MTLTextureUsage = []) -> MTLTexture? {
            let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: fmt, width: w, height: h, mipmapped: false)
            td.storageMode = .private
            td.usage = MTLTextureUsage([.shaderRead, .shaderWrite]).union(extra)
            return dev.makeTexture(descriptor: td)
        }

        lowColorTex = makeTex(.rgba16Float, Self.lowW, Self.lowH, extra: scaler?.colorTextureUsage ?? [])
        lowDepthTex = makeTex(.r32Float, Self.lowW, Self.lowH, extra: scaler?.depthTextureUsage ?? [])
        lowMotionTex = makeTex(.rg16Float, Self.lowW, Self.lowH, extra: scaler?.motionTextureUsage ?? [])
        dlssOutTex = makeTex(.rgba16Float, Self.outW, Self.outH, extra: scaler?.outputTextureUsage ?? [])

        nativeColorTex = makeTex(.rgba16Float, Self.outW, Self.outH)
        nativeDepthTex = makeTex(.r32Float, Self.outW, Self.outH)
        nativeMotionTex = makeTex(.rg16Float, Self.outW, Self.outH)

        bloomTexA = makeTex(.rgba16Float, Self.bloomW, Self.bloomH)
        bloomTexB = makeTex(.rgba16Float, Self.bloomW, Self.bloomH)

        if let sc = scaler {
            sc.colorTexture = lowColorTex
            sc.depthTexture = lowDepthTex
            sc.motionTexture = lowMotionTex
            sc.outputTexture = dlssOutTex
            sc.motionVectorScaleX = 1.0
            sc.motionVectorScaleY = 1.0
        }

        return lowColorTex != nil && dlssOutTex != nil && nativeColorTex != nil
    }

    private func setupPortHorizonRayTracing(device dev: MTLDevice, queue q: MTLCommandQueue) {
        helmetUVBuf = NVMeshLoader.loadBundledUVBuffer(named: "damaged_helmet_uv", device: dev)
        helmetAlbedoTex = NVMeshLoader.loadBundledTexture(filename: "helmet_albedo.jpg", srgb: true, device: dev, fallbackRGBA: [180, 180, 180, 255])
        helmetMRTex = NVMeshLoader.loadBundledTexture(filename: "helmet_mr.jpg", srgb: false, device: dev, fallbackRGBA: [0, 128, 180, 255])
        helmetEmissiveTex = NVMeshLoader.loadBundledTexture(filename: "helmet_emissive.jpg", srgb: true, device: dev, fallbackRGBA: [0, 0, 0, 255])

        do {
            let phLib = try dev.makeLibrary(source: PortHorizonSceneBuilder.rtShaderMSL, options: nil)
            guard let fn = phLib.makeFunction(name: "trace_rt_horizon") else { return }
            horizonPSO = try dev.makeComputePipelineState(function: fn)
        } catch {
            fputs("[NVControl-GPUDemo] Port Horizon RT shader/PSO error: \(error.localizedDescription)\n", stderr)
            return
        }

        // Release temporary BLAS staging vertex buffers immediately inside autoreleasepool!
        autoreleasepool {
            let built = PortHorizonSceneBuilder.buildMeshes()
            horizonRig = buildSceneBVHRig(
                device: dev,
                queue: q,
                blasMeshes: built.blasMeshes,
                instanceBlasIndices: built.instanceBlasIndices
            )
        }
    }

    private func buildSceneBVHRig(
        device dev: MTLDevice,
        queue q: MTLCommandQueue,
        blasMeshes: [RTMeshData],
        instanceBlasIndices: [Int]
    ) -> SceneBVHRig? {
        var allNormals: [TriVertexNormals] = []
        var blasTriOffsets: [UInt32] = []
        var builtBlases: [MTLAccelerationStructure] = []
        var blasDescs: [MTLPrimitiveAccelerationStructureDescriptor] = []
        var blasScratches: [MTLBuffer] = []
        var retainedVertexBufs: [MTLBuffer] = []

        for mesh in blasMeshes {
            blasTriOffsets.append(UInt32(allNormals.count))
            allNormals.append(contentsOf: mesh.normals)
            let vBytes = mesh.vertices.count * MemoryLayout<SIMD3<Float>>.stride
            guard let vb = dev.makeBuffer(bytes: mesh.vertices, length: vBytes, options: .storageModeShared) else {
                return nil
            }
            retainedVertexBufs.append(vb)

            let geom = MTLAccelerationStructureTriangleGeometryDescriptor()
            geom.vertexBuffer = vb
            geom.vertexStride = MemoryLayout<SIMD3<Float>>.stride
            geom.triangleCount = mesh.vertices.count / 3

            let primDesc = MTLPrimitiveAccelerationStructureDescriptor()
            primDesc.geometryDescriptors = [geom]

            let sizes = dev.accelerationStructureSizes(descriptor: primDesc)
            guard let blas = dev.makeAccelerationStructure(size: sizes.accelerationStructureSize),
                  let scratch = dev.makeBuffer(length: max(sizes.buildScratchBufferSize, 256), options: .storageModePrivate) else {
                return nil
            }
            builtBlases.append(blas)
            blasDescs.append(primDesc)
            blasScratches.append(scratch)
        }

        let instCount = instanceBlasIndices.count
        let instTriOffsets = instanceBlasIndices.map { blasTriOffsets[$0] }
        let instTotalTris = instanceBlasIndices.reduce(0) { $0 + blasMeshes[$1].normals.count }

        guard let normBuf = dev.makeBuffer(
            bytes: allNormals,
            length: allNormals.count * MemoryLayout<TriVertexNormals>.stride,
            options: .storageModeShared
        ) else {
            return nil
        }

        guard let bcb = q.makeCommandBuffer(),
              let bce = bcb.makeAccelerationStructureCommandEncoder() else {
            return nil
        }
        for i in 0..<builtBlases.count {
            bce.build(
                accelerationStructure: builtBlases[i],
                descriptor: blasDescs[i],
                scratchBuffer: blasScratches[i],
                scratchBufferOffset: 0
            )
        }
        bce.endEncoding()
        bcb.commit()
        bcb.waitUntilCompleted()
        _ = retainedVertexBufs.count
        if bcb.error != nil { return nil }

        let instStride = MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride
        let metaStride = MemoryLayout<InstanceMeta>.stride
        let instBufs = (0..<Self.maxInFlight).compactMap { _ in
            dev.makeBuffer(length: instStride * instCount, options: .storageModeShared)
        }
        let metaBufs = (0..<Self.maxInFlight).compactMap { _ in
            dev.makeBuffer(length: metaStride * instCount, options: .storageModeShared)
        }
        guard instBufs.count == Self.maxInFlight, metaBufs.count == Self.maxInFlight else {
            return nil
        }

        let tlasDesc = MTLInstanceAccelerationStructureDescriptor()
        tlasDesc.instancedAccelerationStructures = builtBlases
        tlasDesc.instanceCount = instCount
        tlasDesc.instanceDescriptorBuffer = instBufs[0]

        let tSizes = dev.accelerationStructureSizes(descriptor: tlasDesc)
        var builtTlas: [MTLAccelerationStructure] = []
        var builtScratches: [MTLBuffer] = []
        var builtArgs: [MTLBuffer] = []
        for _ in 0..<Self.maxInFlight {
            guard let tlasObj = dev.makeAccelerationStructure(size: tSizes.accelerationStructureSize),
                  let tScratch = dev.makeBuffer(length: max(tSizes.buildScratchBufferSize, 256), options: .storageModePrivate) else {
                return nil
            }
            var rid = tlasObj.gpuResourceID
            guard let argBuf = dev.makeBuffer(bytes: &rid, length: MemoryLayout<MTLResourceID>.size, options: .storageModeShared) else {
                return nil
            }
            builtTlas.append(tlasObj)
            builtScratches.append(tScratch)
            builtArgs.append(argBuf)
        }

        return SceneBVHRig(
            instanceCount: instCount,
            instanceBlasIndices: instanceBlasIndices,
            instanceTriOffsets: instTriOffsets,
            totalTriangles: instTotalTris,
            blasList: builtBlases,
            tlasList: builtTlas,
            tlasScratches: builtScratches,
            tlasArgBufs: builtArgs,
            triNormalsBuf: normBuf,
            instBuffers: instBufs,
            metaBuffers: metaBufs
        )
    }

    // MARK: - Frame Loop

    private func resetTemporalState() {
        let now = CACurrentMediaTime()
        let t = Float(max(0, now - startTime))
        prevModels = PortHorizonSceneBuilder.computeDynamicState(t: t).models
        let res = PortHorizonSceneBuilder.computeCamera(
            t: t,
            benchmarkDuration: Self.benchmarkDurationSec,
            benchmarkActive: benchmarkActive,
            userOrbitActive: userOrbitActive,
            userYaw: userYaw,
            userPitch: userPitch,
            userDistance: userDistance,
            mode: mode
        )
        prevCamera = res.camera
        lastCameraCut = res.cutIndex
        forceScalerReset = true
    }

    private func startRenderLoop() {
        startTime = CACurrentMediaTime()
        lastFrameTimestamp = startTime
        prevTime = 0
        fpsAccumStart = startTime
        fpsFrames = 0
        raysAccum = 0
        frameIndex = 0
        resetTemporalState()

        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.renderFrame()
            }
        }
    }

    private func renderFrame() {
        autoreleasepool {
            renderFrameBody()
        }
    }

    private func renderFrameBody() {
        guard let win = window,
              win.isVisible,
              !win.isMiniaturized,
              win.occlusionState.contains(.visible),
              let view = metalView,
              let q = queue,
              blitPSO != nil,
              lowColorTex != nil,
              dlssOutTex != nil,
              nativeColorTex != nil else {
            return
        }

        guard frameSemaphore.wait(timeout: .now()) == .success else { return }
        guard let drawable = view.metalLayer.nextDrawable(),
              let cb = q.makeCommandBuffer() else {
            frameSemaphore.signal()
            return
        }

        let sem = frameSemaphore
        cb.addCompletedHandler { _ in
            sem.signal()
        }

        let now = CACurrentMediaTime()
        let frameDeltaMs = max(0.1, (now - lastFrameTimestamp) * 1000.0)
        lastFrameTimestamp = now

        let t: Float
        if benchmarkActive {
            let elapsedBench = now - benchmarkStartTime
            t = Float(elapsedBench)
            if elapsedBench > 0.35 {
                benchmarkFrameTimesMs.append(frameDeltaMs)
                if stressTestActive {
                    stressLoopFrameTimesMs.append(frameDeltaMs)
                }
            }
            if now - lastTelemetrySampleTime >= 0.50 {
                lastTelemetrySampleTime = now
                let smi = latestSmiSnap
                telemetryPoints.append(BenchmarkTelemetryPoint(
                    elapsedSec: elapsedBench,
                    fps: recentFpsWindow > 0 ? recentFpsWindow : (1000.0 / max(frameDeltaMs, 0.1)),
                    frameMs: recentFrameMsWindow > 0 ? recentFrameMsWindow : frameDeltaMs,
                    tempC: smi.temperatureC,
                    clockMHz: smi.graphicsClockMHz,
                    powerW: smi.powerW,
                    gpuUtilPct: smi.gpuUtilPct
                ))
            }
            if stressTestActive {
                let completedLoop = Int(elapsedBench / Self.stressLoopDurationSec)
                if completedLoop > stressLoopIndex {
                    if !stressLoopFrameTimesMs.isEmpty {
                        let lAvgMs = stressLoopFrameTimesMs.reduce(0, +) / Double(stressLoopFrameTimesMs.count)
                        stressLoopAvgFpsList.append(lAvgMs > 0 ? (1000.0 / lAvgMs) : 0)
                    }
                    stressLoopFrameTimesMs.removeAll(keepingCapacity: true)
                    stressLoopIndex = completedLoop
                    if stressLoopIndex >= Self.stressTargetLoops {
                        finishBenchmark(wasStressTest: true)
                    }
                }
            } else if elapsedBench >= Self.benchmarkDurationSec {
                finishBenchmark(wasStressTest: false)
            }
        } else {
            t = Float(now - startTime)
        }

        let pt = Float(prevTime)
        let splitX: Float = manualSplit ? manualSplitX : (0.5 + 0.34 * sin(t * 0.65))
        let isNativeMode = (mode == .rtNative)
        let rW = isNativeMode ? Self.outW : Self.lowW
        let rH = isNativeMode ? Self.outH : Self.lowH

        encodePipelineFrame(cb: cb, drawableTex: drawable.texture, t: t, pt: pt, splitX: splitX)

        cb.present(drawable)
        cb.commit()

        prevTime = Double(t)
        fpsFrames += 1
        let avgRaysPerPixel: Double = rtEffectsEnabled ? 3.85 : 1.0
        raysAccum += Double(rW * rH) * avgRaysPerPixel

        let elapsed = now - fpsAccumStart
        if elapsed >= 0.30 {
            let fps = Double(fpsFrames) / elapsed
            let avgMs = 1000.0 / max(fps, 0.1)
            recentFpsWindow = fps
            recentFrameMsWindow = avgMs
            let mrays = (raysAccum / elapsed) / 1_000_000.0
            if benchmarkActive && mrays > benchmarkPeakMrays {
                benchmarkPeakMrays = mrays
            }
            let resTag: String = isNativeMode ? l10n.t("1440×810 Gốc", "1440×810 Native") : "640×360 → 1440×810 (2.25×)"
            let dlssTag: String = isNativeMode
                ? l10n.t("DLSS Tắt", "DLSS Off")
                : l10n.catalog(scalerClassName)
            let benchCountdown: String
            if benchmarkActive && stressTestActive {
                let stabTxt: String
                if stressLoopAvgFpsList.count >= 2, let hi = stressLoopAvgFpsList.max(), let lo = stressLoopAvgFpsList.min(), hi > 0 {
                    stabTxt = String(format: " · %.1f%%", min(100.0, (lo / hi) * 100.0))
                } else {
                    stabTxt = ""
                }
                let progress = "\(min(stressLoopIndex + 1, Self.stressTargetLoops))/\(Self.stressTargetLoops)\(stabTxt)"
                benchCountdown = l10n.t("  ·  STRESS \(progress)", "  ·  STRESS \(progress)")
            } else if benchmarkActive {
                let cut = lastCameraCut + 1
                let cutTag = cut > 0 ? l10n.t(" Cảnh \(cut)/4", " Cut \(cut)/4") : ""
                benchCountdown = l10n.format(
                    "  ·  Còn %.1f giây%@", "  ·  BENCH %.1fs%@",
                    max(0, Self.benchmarkDurationSec - (now - benchmarkStartTime)), cutTag
                )
            } else {
                benchCountdown = ""
            }
            statusLabel?.stringValue = l10n.format(
                "%@  ·  BVH RT %.1f MRays/s  ·  %.0f FPS  ·  %@%@",
                "%@  ·  BVH RT %.1f MRays/s  ·  %.0f FPS  ·  %@%@",
                dlssTag, mrays, fps, resTag, benchCountdown
            )
            hudOverlay?.update(fps: fps, frameMs: avgMs, mrays: mrays, backend: dlssTag, detail: resTag)
            fpsFrames = 0
            raysAccum = 0
            fpsAccumStart = now
        }
    }

    private func encodePipelineFrame(cb: MTLCommandBuffer, drawableTex: MTLTexture, t: Float, pt: Float, splitX: Float) {
        guard let blit = blitPSO,
              let lowCol = lowColorTex,
              let lowDep = lowDepthTex,
              let lowMot = lowMotionTex,
              let dlssOut = dlssOutTex,
              let natCol = nativeColorTex,
              let natDep = nativeDepthTex,
              let natMot = nativeMotionTex else {
            return
        }

        let slot = ringIndex % Self.maxInFlight
        ringIndex += 1

        let isNativeMode = (mode == .rtNative)
        let rW = isNativeMode ? Self.outW : Self.lowW
        let rH = isNativeMode ? Self.outH : Self.lowH
        let jx: Float = isNativeMode ? 0.0 : (RTMath.halton((frameIndex % 16) + 1, base: 2) - 0.5)
        let jy: Float = isNativeMode ? 0.0 : (RTMath.halton((frameIndex % 16) + 1, base: 3) - 0.5)

        let dyn = PortHorizonSceneBuilder.computeDynamicState(t: t)
        let curModels = dyn.models
        let camRes = PortHorizonSceneBuilder.computeCamera(
            t: t,
            benchmarkDuration: Self.benchmarkDurationSec,
            benchmarkActive: benchmarkActive,
            userOrbitActive: userOrbitActive,
            userYaw: userYaw,
            userPitch: userPitch,
            userDistance: userDistance,
            mode: mode
        )
        let curCam = camRes.camera
        if camRes.cutIndex != lastCameraCut {
            lastCameraCut = camRes.cutIndex
            prevCamera = curCam
            forceScalerReset = true
        }
        if prevModels.count != curModels.count {
            prevModels = curModels
        }

        var uniforms = SceneUniforms(
            time: t,
            prevTime: pt,
            jitter: SIMD2<Float>(jx, jy),
            renderSize: SIMD2<Float>(Float(rW), Float(rH)),
            outSize: SIMD2<Float>(Float(Self.outW), Float(Self.outH)),
            camPos: SIMD4<Float>(curCam.pos, 1.0),
            camRight: SIMD4<Float>(curCam.right, 0.0),
            camUp: SIMD4<Float>(curCam.up, 0.0),
            camForward: SIMD4<Float>(curCam.forward, 0.0),
            prevCamPos: SIMD4<Float>(prevCamera.pos, 1.0),
            prevCamRight: SIMD4<Float>(prevCamera.right, 0.0),
            prevCamUp: SIMD4<Float>(prevCamera.up, 0.0),
            prevCamForward: SIMD4<Float>(prevCamera.forward, 0.0),
            keyLightPos: SIMD4<Float>(dyn.keyLightPos, 1.0),
            carLightA: .zero,
            carLightB: .zero,
            heroCarPos: dyn.reactorPos,
            viewMode: Int32(mode.rawValue),
            rtEffects: rtEffectsEnabled ? 1 : 0,
            splitX: splitX,
            frameIndex: frameIndex
        )

        let targetColor = isNativeMode ? natCol : lowCol
        let targetDepth = isNativeMode ? natDep : lowDep
        let targetMotion = isNativeMode ? natMot : lowMot

        if let rig = horizonRig,
           let rtPipeline = horizonPSO,
           let uvBuf = helmetUVBuf,
           slot < rig.tlasList.count,
           slot < rig.tlasScratches.count,
           slot < rig.tlasArgBufs.count {
            let tlasObj = rig.tlasList[slot]
            let tScratch = rig.tlasScratches[slot]
            let argBuf = rig.tlasArgBufs[slot]
            let instCount = rig.instanceCount

            let instPtr = rig.instBuffers[slot].contents().bindMemory(to: MTLAccelerationStructureInstanceDescriptor.self, capacity: instCount)
            let metaPtr = rig.metaBuffers[slot].contents().bindMemory(to: InstanceMeta.self, capacity: instCount)

            for i in 0..<instCount {
                let m = curModels[i]
                var d = MTLAccelerationStructureInstanceDescriptor()
                d.transformationMatrix = RTMath.packed4x3(from: m)
                d.options = .opaque
                d.mask = 0xff
                d.intersectionFunctionTableOffset = 0
                d.accelerationStructureIndex = UInt32(rig.instanceBlasIndices[i])
                instPtr[i] = d

                let inv = m.inverse
                metaPtr[i] = InstanceMeta(
                    curModel: m,
                    invCurModel: inv,
                    prevModel: prevModels[i],
                    normalMat: inv.transpose,
                    triOffset: rig.instanceTriOffsets[i],
                    materialId: UInt32(i)
                )
            }

            let tlasDesc = MTLInstanceAccelerationStructureDescriptor()
            tlasDesc.instancedAccelerationStructures = rig.blasList
            tlasDesc.instanceCount = instCount
            tlasDesc.instanceDescriptorBuffer = rig.instBuffers[slot]

            if let bce = cb.makeAccelerationStructureCommandEncoder() {
                bce.build(
                    accelerationStructure: tlasObj,
                    descriptor: tlasDesc,
                    scratchBuffer: tScratch,
                    scratchBufferOffset: 0
                )
                bce.endEncoding()
            }

            if let ce = cb.makeComputeCommandEncoder() {
                ce.setComputePipelineState(rtPipeline)
                for b in rig.blasList {
                    ce.useResource(b, usage: .read)
                }
                ce.useResource(tlasObj, usage: .read)
                ce.setBuffer(argBuf, offset: 0, index: 0)
                ce.setBuffer(rig.triNormalsBuf, offset: 0, index: 1)
                ce.setBuffer(rig.metaBuffers[slot], offset: 0, index: 2)
                ce.setBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 3)
                ce.setBuffer(uvBuf, offset: 0, index: 4)
                ce.setTexture(targetColor, index: 0)
                ce.setTexture(targetDepth, index: 1)
                ce.setTexture(targetMotion, index: 2)
                ce.setTexture(helmetAlbedoTex, index: 3)
                ce.setTexture(helmetMRTex, index: 4)
                ce.setTexture(helmetEmissiveTex, index: 5)
                ce.dispatchThreads(
                    MTLSize(width: rW, height: rH, depth: 1),
                    threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)
                )
                ce.endEncoding()
            }
        } else if let fb = fallbackPSO, let ce = cb.makeComputeCommandEncoder() {
            ce.setComputePipelineState(fb)
            ce.setTexture(targetColor, index: 0)
            ce.setTexture(targetDepth, index: 1)
            ce.setTexture(targetMotion, index: 2)
            ce.setBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 0)
            ce.dispatchThreads(
                MTLSize(width: rW, height: rH, depth: 1),
                threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)
            )
            ce.endEncoding()
        }

        if !isNativeMode, mode != .rawLowRes, let sc = scaler {
            sc.reset = (frameIndex == 0) || forceScalerReset
            forceScalerReset = false
            sc.jitterOffsetX = -jx
            sc.jitterOffsetY = -jy
            sc.encode(commandBuffer: cb)
        }

        let mainDisplayTex = isNativeMode ? natCol : dlssOut

        if let bDown = bloomDownPSO,
           let bH = bloomBlurHPSO,
           let bV = bloomBlurVPSO,
           let bA = bloomTexA,
           let bB = bloomTexB,
           let ce = cb.makeComputeCommandEncoder() {
            let bloomGrid = MTLSize(width: Self.bloomW, height: Self.bloomH, depth: 1)
            let tg = MTLSize(width: 16, height: 16, depth: 1)

            ce.setComputePipelineState(bDown)
            ce.setTexture(mainDisplayTex, index: 0)
            ce.setTexture(bA, index: 1)
            ce.dispatchThreads(bloomGrid, threadsPerThreadgroup: tg)

            ce.setComputePipelineState(bH)
            ce.setTexture(bA, index: 0)
            ce.setTexture(bB, index: 1)
            ce.dispatchThreads(bloomGrid, threadsPerThreadgroup: tg)

            ce.setComputePipelineState(bV)
            ce.setTexture(bB, index: 0)
            ce.setTexture(bA, index: 1)
            ce.dispatchThreads(bloomGrid, threadsPerThreadgroup: tg)
            ce.endEncoding()
        }

        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = drawableTex
        rpd.colorAttachments[0].loadAction = .dontCare
        rpd.colorAttachments[0].storeAction = .store
        if let re = cb.makeRenderCommandEncoder(descriptor: rpd) {
            re.setRenderPipelineState(blit)
            re.setFragmentTexture(mainDisplayTex, index: 0)
            re.setFragmentTexture(lowCol, index: 1)
            re.setFragmentTexture(bloomTexA ?? mainDisplayTex, index: 2)
            re.setFragmentBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 0)
            re.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            re.endEncoding()
        }

        prevModels = curModels
        prevCamera = curCam
        frameIndex &+= 1
    }

    // MARK: - Presentation & ACES Filmic Tone-Mapping Shaders

    private static let baseShadersMSL = """
    #include <metal_stdlib>
    using namespace metal;

    struct SceneUniforms {
        float time;
        float prevTime;
        float2 jitter;
        float2 renderSize;
        float2 outSize;
        float4 camPos;
        float4 camRight;
        float4 camUp;
        float4 camForward;
        float4 prevCamPos;
        float4 prevCamRight;
        float4 prevCamUp;
        float4 prevCamForward;
        float4 keyLightPos;
        float4 carLightA;
        float4 carLightB;
        float4 heroCarPos;
        int viewMode;
        int rtEffects;
        float splitX;
        uint frameIndex;
    };

    kernel void render_analytic(
        texture2d<half, access::write> colorTex [[texture(0)]],
        texture2d<float, access::write> depthTex [[texture(1)]],
        texture2d<half, access::write> motionTex [[texture(2)]],
        constant SceneUniforms &u [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]])
    {
        if (gid.x >= uint(u.renderSize.x) || gid.y >= uint(u.renderSize.y)) return;
        float2 uv = (float2(gid) + 0.5f + u.jitter) / u.renderSize;
        float3 col = mix(float3(0.03f, 0.04f, 0.06f), float3(0.10f, 0.16f, 0.22f), 1.0f - uv.y);
        colorTex.write(half4(half3(col), 1.0h), gid);
        depthTex.write(1.0f, gid);
        motionTex.write(half4(0.0h), gid);
    }

    struct VSOut { float4 pos [[position]]; float2 uv; };

    vertex VSOut blit_vs(uint vid [[vertex_id]]) {
        float2 p = float2((vid << 1) & 2, vid & 2);
        VSOut o;
        o.pos = float4(p * 2.0f - 1.0f, 0.0f, 1.0f);
        o.uv = float2(p.x, 1.0f - p.y);
        return o;
    }

    fragment float4 blit_fs(
        VSOut in [[stage_in]],
        texture2d<half> mainTex [[texture(0)]],
        texture2d<half> lowTex [[texture(1)]],
        texture2d<half> bloomTex [[texture(2)]],
        constant SceneUniforms &u [[buffer(0)]])
    {
        constexpr sampler sLin(filter::linear, address::clamp_to_edge);
        constexpr sampler sNear(filter::nearest, address::clamp_to_edge);

        float3 hiCol = float3(mainTex.sample(sLin, in.uv).rgb);
        float3 loCol = float3(lowTex.sample(sNear, in.uv).rgb);
        float3 wideBloom = float3(bloomTex.sample(sLin, in.uv).rgb);

        // Subtle anamorphic horizontal studio lens flare from the pre-blurred bloom map
        float2 bOff = float2(14.0f / max(u.outSize.x, 1.0f), 0.0f);
        float3 streak = (float3(bloomTex.sample(sLin, in.uv - bOff).rgb)
                       + float3(bloomTex.sample(sLin, in.uv + bOff).rgb)) * 0.5f;
        float3 bloom = wideBloom * 0.46f + streak * 0.14f;

        float3 col = hiCol + bloom;
        if (u.viewMode == 3) {
            col = loCol;
        } else if (u.viewMode == 0) {
            col = (in.uv.x < u.splitX) ? (hiCol + bloom) : loCol;
            float line = smoothstep(0.0020f, 0.0004f, abs(in.uv.x - u.splitX));
            col = mix(col, float3(0.46f, 0.88f, 0.08f), line);
        }

        // ACES Filmic Tone Mapping + subtle cinematic vignette + sRGB gamma
        col = (col * (2.51f * col + 0.03f)) / (col * (2.43f * col + 0.59f) + 0.14f);
        float2 vq = in.uv * 2.0f - 1.0f;
        float vig = 1.0f - dot(vq, vq) * 0.13f;
        col *= clamp(vig, 0.74f, 1.0f);
        col = pow(clamp(col, 0.0f, 1.0f), float3(1.0f / 2.2f));
        return float4(col, 1.0f);
    }
    """
}

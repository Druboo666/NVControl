import Foundation

public enum SettingGroup: String, CaseIterable, Codable, Sendable, Identifiable {
    case display = "Display"
    case performance = "3D & Performance"
    case video = "Video & Codecs"
    case kernel = "Kernel & Memory"

    public var id: String { rawValue }
}

public enum SettingStorage: String, Codable, Sendable {
    case confUserBlock
    case confTopLevel
    case bootArg
    case bootArgFlag
}

public enum SettingEffect: String, Codable, Sendable {
    case relaunchApp = "Relaunch App"
    case relogin = "Log Out / WindowServer"
    case reboot = "Reboot Required"
}

public struct EnumOption: Identifiable, Hashable, Codable, Sendable {
    public let value: String
    public let label: String
    public let detail: String?

    public var id: String { value }

    public init(value: String, label: String, detail: String? = nil) {
        self.value = value
        self.label = label
        self.detail = detail
    }
}

public enum SettingKind: Hashable, Codable, Sendable {
    case toggle
    case choice([EnumOption])
    case integer(min: Int, max: Int, step: Int, unit: String)
    case fpsMap
    case cardMap
    case csvList
}

public struct SettingDescriptor: Identifiable, Hashable, Sendable {
    public let id: String
    public let group: SettingGroup
    public let title: String
    public let subtitle: String
    public let storage: SettingStorage
    public let key: String
    public let kind: SettingKind
    public let effect: SettingEffect
    public let defaultDescription: String
    public let archNote: String?

    public init(
        id: String,
        group: SettingGroup,
        title: String,
        subtitle: String,
        storage: SettingStorage,
        key: String,
        kind: SettingKind,
        effect: SettingEffect,
        defaultDescription: String = "Driver Default",
        archNote: String? = nil
    ) {
        self.id = id
        self.group = group
        self.title = title
        self.subtitle = subtitle
        self.storage = storage
        self.key = key
        self.kind = kind
        self.effect = effect
        self.defaultDescription = defaultDescription
        self.archNote = archNote
    }
}

public enum DriverCatalog {
    public static let confPath = "/Library/GPUBundles/nvmtl/nvrm610.conf"
    public static let blockStart = "# --- my settings, kept on update ---"
    public static let blockEnd = "# --- end my settings ---"

    public static let all: [SettingDescriptor] = [
        // MARK: Display (boot-args)
        SettingDescriptor(
            id: "hdr",
            group: .display,
            title: "HDR10 Output",
            subtitle: "Advertise HDR10 to monitors whose EDID supports PQ transfer.",
            storage: .bootArg,
            key: "nvfbhdr",
            kind: .toggle,
            effect: .reboot
        ),
        SettingDescriptor(
            id: "10bit",
            group: .display,
            title: "10-bit Color (30-bit Scanout)",
            subtitle: "Expose 30-bit color modes and scan out 10-bit surfaces on supported displays.",
            storage: .bootArg,
            key: "nvfb10bit",
            kind: .toggle,
            effect: .reboot
        ),
        SettingDescriptor(
            id: "vrr",
            group: .display,
            title: "Variable Refresh Rate (G-Sync Compatible)",
            subtitle: "Allow WindowServer to request Adaptive-Sync / VRR on capable panels.",
            storage: .bootArg,
            key: "nvfbvrr",
            kind: .toggle,
            effect: .reboot
        ),
        SettingDescriptor(
            id: "bpc",
            group: .display,
            title: "Output Color Depth",
            subtitle: "Bits per color channel sent over the DisplayPort / HDMI link.",
            storage: .bootArg,
            key: "nvfbbpc",
            kind: .choice([
                EnumOption(value: "6", label: "6 bpc"),
                EnumOption(value: "8", label: "8 bpc"),
                EnumOption(value: "10", label: "10 bpc"),
                EnumOption(value: "12", label: "12 bpc")
            ]),
            effect: .reboot,
            defaultDescription: "Auto"
        ),
        SettingDescriptor(
            id: "format",
            group: .display,
            title: "Output Color Format",
            subtitle: "Wire pixel encoding on the display link.",
            storage: .bootArg,
            key: "nvfbformat",
            kind: .choice([
                EnumOption(value: "0", label: "RGB"),
                EnumOption(value: "1", label: "YCbCr 4:2:2"),
                EnumOption(value: "2", label: "YCbCr 4:4:4")
            ]),
            effect: .reboot,
            defaultDescription: "Auto"
        ),
        SettingDescriptor(
            id: "range",
            group: .display,
            title: "Output Dynamic Range",
            subtitle: "Full (0–255) for monitors or Limited (16–235) for TVs.",
            storage: .bootArg,
            key: "nvfbrange",
            kind: .choice([
                EnumOption(value: "1", label: "Full (0–255)"),
                EnumOption(value: "2", label: "Limited (16–235)")
            ]),
            effect: .reboot,
            defaultDescription: "Auto"
        ),
        SettingDescriptor(
            id: "hidpi",
            group: .display,
            title: "HiDPI Scaled Modes",
            subtitle: "Generate Retina 'looks like' scaled modes up to 2x panel raster.",
            storage: .bootArg,
            key: "nvfbhidpi",
            kind: .toggle,
            effect: .reboot
        ),
        SettingDescriptor(
            id: "surround",
            group: .display,
            title: "Surround Display Bitmask",
            subtitle: "Combine multiple framebuffers into one logical desktop (e.g. 3 = displays 0+1).",
            storage: .bootArg,
            key: "nvfbsurround",
            kind: .integer(min: 1, max: 255, step: 1, unit: "mask"),
            effect: .reboot,
            defaultDescription: "Off"
        ),
        SettingDescriptor(
            id: "edp-backlight",
            group: .display,
            title: "Laptop eDP AUX Backlight",
            subtitle: "Enable internal laptop panel brightness over DisplayPort AUX (nvfbedpbl=1) when ACPI control does not apply.",
            storage: .bootArg,
            key: "nvfbedpbl",
            kind: .toggle,
            effect: .reboot,
            defaultDescription: "Off"
        ),
        SettingDescriptor(
            id: "startup-hz",
            group: .display,
            title: "Preferred Startup Refresh Rate",
            subtitle: "Target refresh rate for WindowServer's initial display modeset (24–360 Hz).",
            storage: .bootArg,
            key: "nvfbhz",
            kind: .integer(min: 24, max: 360, step: 1, unit: "Hz"),
            effect: .reboot,
            defaultDescription: "EDID Preferred"
        ),

        // MARK: 3D & Performance (nvrm610.conf user block)
        SettingDescriptor(
            id: "color-compression",
            group: .performance,
            title: "VRAM Color & Depth Compression (DCC)",
            subtitle: "Enable lossless GPU render-target, MSAA, and depth compression for apps (WindowServer stays pooled).",
            storage: .confUserBlock,
            key: "NVMTL_COLOR_COMPRESSION",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "Off"
        ),
        SettingDescriptor(
            id: "local-map-sysmem",
            group: .performance,
            title: "BAR1 VRAM Placement (NVK_LOCAL_MAP_SYSMEM)",
            subtitle: "Place app shader heaps & descriptor tables in BAR1 VRAM instead of system RAM.",
            storage: .confUserBlock,
            key: "NVK_LOCAL_MAP_SYSMEM",
            kind: .choice([
                EnumOption(value: "1", label: "System RAM (Safe)", detail: "All processes use system RAM"),
                EnumOption(value: "apps", label: "Apps in BAR1 VRAM", detail: "Apps use BAR1; WindowServer stays in RAM"),
                EnumOption(value: "0", label: "All in BAR1 VRAM", detail: "Requires full-BAR1; desktop risk")
            ]),
            effect: .relogin,
            defaultDescription: "System RAM",
            archNote: "Requires full BAR1 (Resizable BAR >= VRAM); auto-falls back to System RAM on Small-BAR cards."
        ),
        SettingDescriptor(
            id: "shared-vram",
            group: .performance,
            title: "Shared Buffer VRAM Staging (NVMTL_SHARED_VRAM)",
            subtitle: "Keep hot Metal Shared buffers in VRAM with dirty-page diffing and read-only copyback elision.",
            storage: .confUserBlock,
            key: "NVMTL_SHARED_VRAM",
            kind: .choice([
                EnumOption(value: "0", label: "Off"),
                EnumOption(value: "apps", label: "Apps Only (Recommended)"),
                EnumOption(value: "1", label: "All Processes")
            ]),
            effect: .relaunchApp,
            defaultDescription: "Off"
        ),
        SettingDescriptor(
            id: "shared-vram-budget",
            group: .performance,
            title: "Shared VRAM Budget",
            subtitle: "Maximum VRAM reserved per process for Shared buffer staging.",
            storage: .confUserBlock,
            key: "NVMTL_SHARED_VRAM_BUDGET_MB",
            kind: .integer(min: 64, max: 4096, step: 64, unit: "MB"),
            effect: .relaunchApp,
            defaultDescription: "512 MB"
        ),
        SettingDescriptor(
            id: "hazard",
            group: .performance,
            title: "Metal Hazard Tracking & Dynamic Rendering",
            subtitle: "Use Vulkan 1.3 dynamic rendering and precise resource barriers instead of conservative order barriers.",
            storage: .confUserBlock,
            key: "NVMTL_HAZARD",
            kind: .choice([
                EnumOption(value: "0", label: "Off (Legacy)"),
                EnumOption(value: "apps", label: "Apps Only (Recommended)"),
                EnumOption(value: "1", label: "All Processes")
            ]),
            effect: .relaunchApp,
            defaultDescription: "Off"
        ),
        SettingDescriptor(
            id: "hazard-dispatch",
            group: .performance,
            title: "Intra-Encoder Compute Overlap",
            subtitle: "Track per-dispatch dependencies within Metal compute encoders to eliminate redundant barriers.",
            storage: .confUserBlock,
            key: "NVMTL_HAZARD_DISPATCH",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "Off"
        ),
        SettingDescriptor(
            id: "image-layout-general",
            group: .performance,
            title: "Unified GENERAL Image Layout",
            subtitle: "Reduce layout transition barriers between render passes and compute shaders.",
            storage: .confUserBlock,
            key: "NVMTL_IMAGE_LAYOUT_GENERAL",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "Off"
        ),
        SettingDescriptor(
            id: "gdq-dq",
            group: .performance,
            title: "Hardware Dependent-QMD Chaining (GDQ)",
            subtitle: "Chain back-to-back compute dispatches directly on GPU hardware across barriers.",
            storage: .confUserBlock,
            key: "NVMTL_GDQ_DQ",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "Off",
            archNote: "Active on Ampere, Ada, and Blackwell; safely bypassed on Turing and Hopper."
        ),
        SettingDescriptor(
            id: "pretranslate",
            group: .performance,
            title: "Background Shader Pre-Translation",
            subtitle: "Compile Metal shaders to SPIR-V ahead of draw time to cut gameplay stutter.",
            storage: .confUserBlock,
            key: "NVMTL_PRETRANSLATE",
            kind: .choice([
                EnumOption(value: "0", label: "Off"),
                EnumOption(value: "apps", label: "Apps Only (Recommended)"),
                EnumOption(value: "1", label: "All Processes")
            ]),
            effect: .relaunchApp,
            defaultDescription: "Off"
        ),
        SettingDescriptor(
            id: "pretranslate-threads",
            group: .performance,
            title: "Pre-Translation Worker Threads",
            subtitle: "Background threads dedicated to ahead-of-time shader translation.",
            storage: .confUserBlock,
            key: "NVMTL_PRETRANSLATE_THREADS",
            kind: .integer(min: 1, max: 16, step: 1, unit: "threads"),
            effect: .relaunchApp,
            defaultDescription: "4"
        ),
        SettingDescriptor(
            id: "pipeline-threads",
            group: .performance,
            title: "Pipeline Compilation Threads",
            subtitle: "Parallel threads used when building Vulkan graphics and compute pipelines.",
            storage: .confUserBlock,
            key: "NVMTL_PIPELINE_THREADS",
            kind: .integer(min: 1, max: 32, step: 1, unit: "threads"),
            effect: .relaunchApp,
            defaultDescription: "Auto"
        ),
        SettingDescriptor(
            id: "private-pool",
            group: .performance,
            title: "Private Buffer Sub-Allocation Pool",
            subtitle: "Pool small Private GPU buffers to cut RM allocation overhead.",
            storage: .confUserBlock,
            key: "NVMTL_PRIVATE_POOL",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "Off"
        ),
        SettingDescriptor(
            id: "image-pool",
            group: .performance,
            title: "Image Sub-Allocation Pool",
            subtitle: "Pool transient textures for lower allocation latency (beneficial for WindowServer too).",
            storage: .confUserBlock,
            key: "NVMTL_IMAGE_POOL",
            kind: .toggle,
            effect: .relogin,
            defaultDescription: "Off"
        ),
        SettingDescriptor(
            id: "queue-depth",
            group: .performance,
            title: "Low-Latency Mode (Max In-Flight Submissions)",
            subtitle: "Limit GPU command buffers queued ahead (lower cuts input lag; default 16).",
            storage: .confUserBlock,
            key: "NVMTL_GSUB_INFLIGHT",
            kind: .integer(min: 1, max: 32, step: 1, unit: "frames"),
            effect: .relogin,
            defaultDescription: "16"
        ),
        SettingDescriptor(
            id: "shader-cache-mb",
            group: .performance,
            title: "Shader Cache Size Limit",
            subtitle: "Trim SPIR-V / AIR shader cache above this size (0 disables trimming).",
            storage: .confUserBlock,
            key: "NVMTL_SPVCACHE_MAX_MB",
            kind: .integer(min: 0, max: 100000, step: 256, unit: "MB"),
            effect: .relaunchApp,
            defaultDescription: "2048 MB"
        ),
        SettingDescriptor(
            id: "fps-limit",
            group: .performance,
            title: "Frame Rate Limit",
            subtitle: "Global or per-app frame cap (10–1000; 0 = unlimited; WindowServer excluded).",
            storage: .confUserBlock,
            key: "NVMTL_FPS_LIMIT",
            kind: .fpsMap,
            effect: .relaunchApp,
            defaultDescription: "Unlimited"
        ),
        SettingDescriptor(
            id: "app-profiles",
            group: .performance,
            title: "Built-in Per-App Profiles",
            subtitle: "Enable shipped game/app compatibility and tuning profiles.",
            storage: .confUserBlock,
            key: "NVMTL_APP_PROFILE",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "On"
        ),
        SettingDescriptor(
            id: "gpu-accounting",
            group: .performance,
            title: "Activity Monitor GPU Usage %",
            subtitle: "Report per-process Metal GPU % and GPU Time to Activity Monitor (slight CPU overhead).",
            storage: .confUserBlock,
            key: "NVMTL_GPU_ACCOUNTING",
            kind: .toggle,
            effect: .relogin,
            defaultDescription: "Off"
        ),
        SettingDescriptor(
            id: "angle-metal",
            group: .performance,
            title: "Chromium / Electron ANGLE Metal Backend (NVMTL_ANGLE_METAL)",
            subtitle: "Allow Chrome, Edge, Discord, and Electron apps to use GPU-accelerated ANGLE over Metal; turn Off to isolate browser glitches.",
            storage: .confUserBlock,
            key: "NVMTL_ANGLE_METAL",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "On"
        ),
        SettingDescriptor(
            id: "metal4",
            group: .performance,
            title: "macOS 26 Metal 4 API Layer (NVMTL_METAL4)",
            subtitle: "Expose Metal 4 family & command queue support on macOS 26 Tahoe; turn Off if a specific app fails on Metal 4.",
            storage: .confUserBlock,
            key: "NVMTL_METAL4",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "On"
        ),
        SettingDescriptor(
            id: "gpu-boost",
            group: .performance,
            title: "GPU Clock Boost Policy (NVRM_610_BOOST)",
            subtitle: "Control when NVK boosts GPU clocks: Apps avoids keeping WindowServer at high clocks.",
            storage: .confUserBlock,
            key: "NVRM_610_BOOST",
            kind: .choice([
                EnumOption(value: "0", label: "Off (Idle Policy)"),
                EnumOption(value: "apps", label: "Apps Only (Recommended)"),
                EnumOption(value: "1", label: "Burst (All Processes)"),
                EnumOption(value: "hold", label: "Hold Max Clocks")
            ]),
            effect: .relogin,
            defaultDescription: "Burst"
        ),
        SettingDescriptor(
            id: "nvenc-dynamic-boost",
            group: .performance,
            title: "Dynamic H.264 Encode Boost",
            subtitle: "Boost only while hardware H.264 encoding is active. Releases automatically when encoding stops. Requires a compatible driver.",
            storage: .confUserBlock,
            key: "NVMTL_NVENC_DYNAMIC_BOOST",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "Off"
        ),
        SettingDescriptor(
            id: "vram-headroom",
            group: .performance,
            title: "WindowServer VRAM Headroom",
            subtitle: "VRAM kept reserved for macOS WindowServer & display scanout under heavy GPU load.",
            storage: .confUserBlock,
            key: "NVMTL_VRAM_HEADROOM_MB",
            kind: .integer(min: 128, max: 4096, step: 128, unit: "MB"),
            effect: .relogin,
            defaultDescription: "256 MB (v3.4)"
        ),
        SettingDescriptor(
            id: "surfin-stage-batch",
            group: .performance,
            title: "Staged IOSurface Upload Batch (NVMTL_SURFIN_STAGE_BATCH)",
            subtitle: "Batch-stage Metal IOSurface uploads for faster WindowServer, video, and app texture ingestion (v3.4+).",
            storage: .confUserBlock,
            key: "NVMTL_SURFIN_STAGE_BATCH",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "Auto (v3.4+)"
        ),
        SettingDescriptor(
            id: "vram-spill",
            group: .performance,
            title: "VRAM System-RAM Spill (NVK_VRAM_SPILL)",
            subtitle: "Allow overflowing VRAM allocations to system RAM instead of failing OOM on 6–8 GB cards.",
            storage: .confUserBlock,
            key: "NVK_VRAM_SPILL",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "Off"
        ),
        SettingDescriptor(
            id: "nvk-bar-vram",
            group: .performance,
            title: "BAR1 Host-Visible VRAM (NVK_BAR_VRAM)",
            subtitle: "Place host-visible Vulkan buffers in BAR1 VRAM; turn Off to force GART System RAM on Small-BAR 256 MB GPUs.",
            storage: .confUserBlock,
            key: "NVK_BAR_VRAM",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "On",
            archNote: "Set Off (0) when troubleshooting 256 MB Small-BAR Turing/Ampere cards without Resizable BAR."
        ),
        SettingDescriptor(
            id: "maxpower-mw",
            group: .performance,
            title: "Desktop GPU Power Limit (NVRM_610_MAXPOWER_MW)",
            subtitle: "Request a maximum GPU power budget in milliwatts for desktop cards (e.g. 250000 = 250 W; 0 = VBIOS default).",
            storage: .confUserBlock,
            key: "NVRM_610_MAXPOWER_MW",
            kind: .integer(min: 0, max: 600000, step: 5000, unit: "mW"),
            effect: .relaunchApp,
            defaultDescription: "VBIOS Default",
            archNote: "Desktop Ampere / Ada / Blackwell power budget control (laptops use nvrmtgp=1 instead)."
        ),
        SettingDescriptor(
            id: "event-wait",
            group: .performance,
            title: "Event-Driven GPU Sync Wait (NVRM_EVENT_WAIT)",
            subtitle: "Use kernel event interrupts when waiting on GPU work; Off (0) polls for lower latency at slightly higher CPU use.",
            storage: .confUserBlock,
            key: "NVRM_EVENT_WAIT",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "Auto",
            archNote: "Tuned for Blackwell (RTX 50), Ada, Ampere, and Turing; Off (0) cuts dispatch latency in compute/games."
        ),
        SettingDescriptor(
            id: "nvk-zcull",
            group: .performance,
            title: "Hardware ZCULL Early-Z",
            subtitle: "Use GPU ZCULL early depth rejection reported by NVRM.",
            storage: .confUserBlock,
            key: "NVK_NVRM_ZCULL",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "On"
        ),
        SettingDescriptor(
            id: "nvk-depth-compr",
            group: .performance,
            title: "Compressed Depth/Stencil PTE Kinds",
            subtitle: "Enable lossless depth/stencil VRAM compression in NVK (D32F, D24S8, D16, S8).",
            storage: .confUserBlock,
            key: "NVK_NVRM_DEPTH_COMPR",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "On"
        ),
        SettingDescriptor(
            id: "nvk-transfer-queue",
            group: .performance,
            title: "Async Copy Engine Transfer Queue",
            subtitle: "Expose dedicated async DMA Copy Engine queue for overlapped Vulkan uploads.",
            storage: .confUserBlock,
            key: "NVK_NVRM_TRANSFER_QUEUE",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "On"
        ),
        SettingDescriptor(
            id: "game-priority",
            group: .performance,
            title: "Foreground Game GPU Priority",
            subtitle: "Elevate GPU channel scheduling priority for game processes; set Off (0) to force disable even if NullMoth Game Mode is installed.",
            storage: .confUserBlock,
            key: "NVMTL_GAME_GPU_PRIORITY",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "Auto (On if Game Mode installed)"
        ),
        SettingDescriptor(
            id: "game-lower-bg",
            group: .performance,
            title: "Lower Background Apps GPU Priority (Game Mode)",
            subtitle: "Lower GPU channel scheduling priority of background Metal apps while a fullscreen game is active; set Off (0) to disable.",
            storage: .confUserBlock,
            key: "NVMTL_GAME_LOWER_BACKGROUND",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "Auto (On if Game Mode installed)"
        ),
        SettingDescriptor(
            id: "dlss",
            group: .performance,
            title: "NVIDIA DLSS Super Resolution (MetalFX Bridge)",
            subtitle: "Route MetalFX temporal upscaling to NVIDIA DLSS when NGX libraries are installed.",
            storage: .confUserBlock,
            key: "NVMTL_DLSS",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "Auto (On if installed)"
        ),
        SettingDescriptor(
            id: "dlss-preset",
            group: .performance,
            title: "DLSS Transformer / CNN Model Preset",
            subtitle: "Pin a specific DLSS quality model across all modes (Preset K / J = Transformer).",
            storage: .confUserBlock,
            key: "NVMTL_DLSS_PRESET",
            kind: .choice([
                EnumOption(value: "5", label: "Preset E (CNN)"),
                EnumOption(value: "6", label: "Preset F (CNN)"),
                EnumOption(value: "10", label: "Preset J (Transformer)"),
                EnumOption(value: "11", label: "Preset K (Transformer)")
            ]),
            effect: .relaunchApp,
            defaultDescription: "Auto"
        ),
        SettingDescriptor(
            id: "dlss-rr",
            group: .performance,
            title: "DLSS Ray Reconstruction",
            subtitle: "Enable AI denoising for ray-traced scenes when supported by the game and NGX.",
            storage: .confUserBlock,
            key: "NVMTL_DLSS_RR",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "Auto"
        ),
        SettingDescriptor(
            id: "dlss-fg",
            group: .performance,
            title: "DLSS Frame Generation",
            subtitle: "Enable DLSS optical-flow frame generation on Ada (RTX 40) and Blackwell (RTX 50).",
            storage: .confUserBlock,
            key: "NVMTL_DLSS_FG",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "Off",
            archNote: "Requires Ada (RTX 40) or Blackwell (RTX 50) hardware optical flow."
        ),
        SettingDescriptor(
            id: "hwrt",
            group: .performance,
            title: "Hardware Ray Tracing (RT Cores)",
            subtitle: "Opt in to hardware BVH ray traversal for supported profiles (e.g. Cyberpunk 2077).",
            storage: .confUserBlock,
            key: "NVMTL_HWRT",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "Off"
        ),
        SettingDescriptor(
            id: "nvk-hwrt-query",
            group: .performance,
            title: "NVK Hardware RT Query (NVK_HWRT_QUERY)",
            subtitle: "Enable hardware ray-query acceleration inside NVK Vulkan shaders (v3.4+).",
            storage: .confUserBlock,
            key: "NVK_HWRT_QUERY",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "Off",
            archNote: "Uses Ada / Blackwell TTU hardware ray query in NVK (v3.4+); safely ignored on older drivers."
        ),
        SettingDescriptor(
            id: "nvk-curves",
            group: .performance,
            title: "Hardware RT Curve Primitives (NVK_CURVES)",
            subtitle: "Enable Metal-style ray-traced hair & curve geometry acceleration in NVK.",
            storage: .confUserBlock,
            key: "NVK_CURVES",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "Off",
            archNote: "Designed for Ada (RTX 40) and Blackwell (RTX 50) ray-tracing pipelines."
        ),
        SettingDescriptor(
            id: "nvconv",
            group: .performance,
            title: "Verified MPS Convolution Fast Path (NVMTL_NVCONV)",
            subtitle: "Accelerate Metal Performance Shaders (CoreML) 2D convolutions with runtime-verified NVIDIA kernels.",
            storage: .confUserBlock,
            key: "NVMTL_NVCONV",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "On"
        ),
        SettingDescriptor(
            id: "nvconv-tc64",
            group: .performance,
            title: "Vectorized FP32 & 64×64 Tensor-Core Kernels (NVMTL_NVCONV_TC64)",
            subtitle: "Enable expanded float4 FP32 (bv128/bv64/c4k1) and 64×64 cooperative-matrix Tensor-Core conv candidates.",
            storage: .confUserBlock,
            key: "NVMTL_NVCONV_TC64",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "On",
            archNote: "Supports Turing SM75 through Blackwell SM120 (<= 27.1 KB shared mem); requires driver with PR #56."
        ),
        SettingDescriptor(
            id: "nvconv-mma",
            group: .performance,
            title: "NVConv Tensor-Core HMMA Path (NVMTL_NVCONV_MMA)",
            subtitle: "Use cooperative-matrix Tensor-Core kernels inside NVConv; turn Off to force pure float4 FP32 kernels.",
            storage: .confUserBlock,
            key: "NVMTL_NVCONV_MMA",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "On",
            archNote: "Turn Off on GTX 16xx / Turing T-series (no Tensor Cores) to run pure FP32 float4 tiles cleanly."
        ),
        SettingDescriptor(
            id: "nvconv-tf32",
            group: .performance,
            title: "CoreML / MPS Tensor-Core Precision (NVMTL_NVCONV_TF32)",
            subtitle: "Opt-in FP16-input / FP32-accum Tensor-Core tolerance (strictly locked to FP32-verified epilogue) for huge ML gains.",
            storage: .confUserBlock,
            key: "NVMTL_NVCONV_TF32",
            kind: .choice([
                EnumOption(value: "0", label: "Strict FP32 (Default)"),
                EnumOption(value: "1", label: "TF32 Tight"),
                EnumOption(value: "2", label: "TF32 Balanced"),
                EnumOption(value: "3", label: "TF32 Fast (Max ML)")
            ]),
            effect: .relaunchApp,
            defaultDescription: "Strict FP32 (0)",
            archNote: "Requires RTX Tensor Cores (RTX 20 / 30 / 40 / 50); safely ignored on GTX 16xx or stock drivers."
        ),
        SettingDescriptor(
            id: "ws-rt-gate",
            group: .performance,
            title: "Ray Tracing Working-Set Floor (NVMTL_WS_RT_GATE_MB)",
            subtitle: "Minimum VRAM working-set reported to games that hide Ray Tracing menus below a threshold.",
            storage: .confUserBlock,
            key: "NVMTL_WS_RT_GATE_MB",
            kind: .integer(min: 1024, max: 24576, step: 256, unit: "MB"),
            effect: .relaunchApp,
            defaultDescription: "Auto"
        ),
        SettingDescriptor(
            id: "card",
            group: .performance,
            title: "Multi-GPU App Assignment",
            subtitle: "Assign GPU index globally (0..7) or per app (e.g. Blender=1,*=0).",
            storage: .confUserBlock,
            key: "NVMTL_CARD",
            kind: .cardMap,
            effect: .relaunchApp,
            defaultDescription: "Primary (0)"
        ),

        // MARK: Video & Codecs (nvrm610.conf)
        SettingDescriptor(
            id: "nvencvt",
            group: .video,
            title: "NVENC VideoToolbox Hardware Encoding",
            subtitle: "Enable bundled NVIDIA hardware video encoder codecs for VideoToolbox.",
            storage: .confUserBlock,
            key: "NVMTL_NVENCVT",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "On"
        ),
        SettingDescriptor(
            id: "webkit-nvdec",
            group: .video,
            title: "WebKit Hardware Video Decode (NVDEC)",
            subtitle: "Enable hardware video decoding via optional NVWebKitFixup helper.",
            storage: .confUserBlock,
            key: "NVMTL_WEBKIT_NVDEC",
            kind: .toggle,
            effect: .relaunchApp,
            defaultDescription: "On"
        ),
        SettingDescriptor(
            id: "sandbox-nvdec",
            group: .video,
            title: "Sandboxed App NVDEC Allowlist",
            subtitle: "Comma-separated process names allowed to decode video on GPU inside sandbox.",
            storage: .confTopLevel,
            key: "NVMTL_SANDBOX_NVDEC",
            kind: .csvList,
            effect: .relaunchApp,
            defaultDescription: "None"
        ),

        // MARK: Kernel & Memory (boot-args)
        SettingDescriptor(
            id: "wired-cap",
            group: .kernel,
            title: "Kernel Wired System-RAM Cap",
            subtitle: "Limit GPU wired RAM in MiB (0 = unlimited; default = 1/3 host RAM, min 1024 MiB).",
            storage: .bootArg,
            key: "nvrmsyscap",
            kind: .integer(min: 0, max: 131072, step: 512, unit: "MiB"),
            effect: .reboot,
            defaultDescription: "Auto (1/3 RAM)"
        ),
        SettingDescriptor(
            id: "notebook-tgp",
            group: .kernel,
            title: "Notebook Dynamic TGP Boost",
            subtitle: "Raise laptop GPU power budget automatically on AC power (`nvrmtgp=1`).",
            storage: .bootArg,
            key: "nvrmtgp",
            kind: .toggle,
            effect: .reboot,
            defaultDescription: "Off"
        ),
        SettingDescriptor(
            id: "rtd3",
            group: .kernel,
            title: "Runtime D3 GPU Power Saving (nvrtd3)",
            subtitle: "Allow laptop GPU to enter deep idle power state when unused.",
            storage: .bootArg,
            key: "nvrtd3",
            kind: .toggle,
            effect: .reboot,
            defaultDescription: "Off"
        ),
        SettingDescriptor(
            id: "acpi-backlight",
            group: .kernel,
            title: "Laptop ACPI Backlight Control (nvrmacpibl)",
            subtitle: "Route internal laptop panel brightness through ACPI backlight methods.",
            storage: .bootArg,
            key: "nvrmacpibl",
            kind: .toggle,
            effect: .reboot,
            defaultDescription: "Off"
        ),
        SettingDescriptor(
            id: "aspm",
            group: .kernel,
            title: "PCIe ASPM L1 Link Power Saving (nvrmaspm)",
            subtitle: "Ask NVRM to enable PCIe ASPM L1 on the upstream port (leave Default on desktops unless tested).",
            storage: .bootArg,
            key: "nvrmaspm",
            kind: .toggle,
            effect: .reboot,
            defaultDescription: "Firmware Default"
        ),
        SettingDescriptor(
            id: "nvrm-noflip",
            group: .kernel,
            title: "Safe Copy-Path Scanout (-nvrmnoflip)",
            subtitle: "Keep desktop compositing on the finished-copy path instead of zero-copy flip to fix cursor flicker or 60s black screen.",
            storage: .bootArgFlag,
            key: "-nvrmnoflip",
            kind: .toggle,
            effect: .reboot,
            defaultDescription: "Off",
            archNote: "Recommended fallback for Turing, Small-BAR (256 MB), and hybrid iGPU machines experiencing flashing."
        ),
        SettingDescriptor(
            id: "nvrm-settle",
            group: .kernel,
            title: "Turing Firmware Settle Delay (nvrmsettle)",
            subtitle: "Extra delay in milliseconds before enabling display output (10000 ms fixes Turing AppleKeyStore boot loops).",
            storage: .bootArg,
            key: "nvrmsettle",
            kind: .integer(min: 0, max: 30000, step: 1000, unit: "ms"),
            effect: .reboot,
            defaultDescription: "Auto",
            archNote: "Essential on GTX 16 / RTX 20 (Turing) cards that loop at AppleKeyStore during startup."
        ),
        SettingDescriptor(
            id: "nvrm-s3-fix",
            group: .kernel,
            title: "Universal S3 Wake Recovery (nvrms3fix=1)",
            subtitle: "Enables PCIe D0 settle, dynamic ACPI eDP MUX recovery, and display EDID/hotplug restore on S3 wake (requires S3-eDP-Wake-Fix patched NVRM).",
            storage: .bootArg,
            key: "nvrms3fix",
            kind: .toggle,
            effect: .reboot,
            defaultDescription: "Off",
            archNote: "Works across laptops (Intel/AMD with ACPI MUX or dGPU-only) and desktops with external DP/HDMI monitors."
        ),
        SettingDescriptor(
            id: "nvrm-nopm",
            group: .kernel,
            title: "Disable NVRM Sleep / PM Hooks (-nvrmnopm)",
            subtitle: "Keep NVRM out of macOS power-management sleep transitions on desktops with unstable sleep/wake.",
            storage: .bootArgFlag,
            key: "-nvrmnopm",
            kind: .toggle,
            effect: .reboot,
            defaultDescription: "Off",
            archNote: "Useful on desktop Turing / Ampere / Blackwell rigs that lose display output after sleep."
        ),
        SettingDescriptor(
            id: "multigpu",
            group: .kernel,
            title: "Multi-GPU Acceleration (Experimental)",
            subtitle: "Initialize acceleration across multiple NVIDIA GPUs.",
            storage: .bootArg,
            key: "nvmultigpu",
            kind: .toggle,
            effect: .reboot,
            defaultDescription: "Off"
        )
    ]

    // System-only controls are intentionally excluded from performance presets,
    // generic search and portable profiles. They use the same reviewed write plan.
    public static let readySubmitKey = "NVMTL_WS_READY_SUBMIT"
    public static let singleSurfaceKey = "NVMTL_WS_SINGLE_SURFACE"
    public static let desktopTroubleshootingKeys: Set<String> = [readySubmitKey, singleSurfaceKey]

    public static func troubleshootingEnabledValue(for key: String) -> String? {
        if desktopTroubleshootingKeys.contains(key) { return "WindowServer" }
        return key == VTDPolicy.sweep.rawValue ? "1" : nil
    }

    public static let windowServer: [SettingDescriptor] = {
        let off = EnumOption(value: "0", label: "Off")
        let vtd = EnumOption(value: "applevtd", label: "AppleVTD")
        func setting(_ key: String, _ title: String, _ modes: [EnumOption], description: String? = nil) -> SettingDescriptor {
            SettingDescriptor(id: key, group: .performance, title: title, subtitle: description ?? key,
                              storage: .confUserBlock, key: key, kind: .choice([off] + modes), effect: .relogin)
        }
        let metal = VTDPolicy.allCases.map { policy in
            let title = switch policy {
            case .p010: "P010 linear VRAM"
            case .surface: "IOSurface linear VRAM"
            case .submit: "Early submission thread"
            case .followup: "Adjacent submissions"
            case .readyBatch: "Ready batches"
            case .peer: "Paired callbacks"
            case .sweep: "P010 active sweep"
            }
            if policy == .sweep {
                return setting(policy.rawValue, title, [EnumOption(value: "1", label: "On")],
                               description: "Keep active P010 mappings reusable during 10-bit video playback. Turning this off does not disable asynchronous P010 upload.")
            }
            return setting(policy.rawValue, title, [vtd])
        }
        return metal + [setting(DriverSettings.reservedTail, "Reserved tail submission", [vtd]),
                        setting(NVKFenceDiagnostics.key, "NVK · Single binary fence wait",
                                [vtd, EnumOption(value: "WindowServer", label: "WindowServer")]),
                        setting(readySubmitKey, "Ready queue submission", [EnumOption(value: "WindowServer", label: "On")],
                                description: "Let WindowServer submit eligible work directly behind already-submitted work. Turn off to test desktop stutter; idle submission is unchanged."),
                        setting(singleSurfaceKey, "Single-surface handoff", [EnumOption(value: "WindowServer", label: "On")],
                                description: "Use the fast handoff for a single eligible IOSurface. Turn off to use the general surface handoff path.")]
    }()

    public static let stutterControls: [SettingDescriptor] = [readySubmitKey, singleSurfaceKey, VTDPolicy.sweep.rawValue]
        .compactMap { key in windowServer.first { $0.key == key } }
    public static let vtdGroup = windowServer.filter {
        $0.key != VTDPolicy.sweep.rawValue && !desktopTroubleshootingKeys.contains($0.key)
    }
    public static let editable = all + windowServer
    public static let byId: [String: SettingDescriptor] = Dictionary(uniqueKeysWithValues: editable.map { ($0.id, $0) })
}

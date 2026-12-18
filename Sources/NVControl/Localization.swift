import Foundation
import NVControlCore

extension AppLanguage {
    static let preferenceKey = "NVControl.language"

    static var preferred: Self {
        let systemLanguage = Locale.preferredLanguages.first?.lowercased() ?? ""
        return resolve(UserDefaults.standard.string(forKey: preferenceKey),
                       fallback: systemLanguage.hasPrefix("en") ? .en : .zh)
    }
}

struct L10n: Sendable {
    let lang: AppLanguage

    var isZH: Bool { lang == .zh }
    var isVI: Bool { lang == .vi }

    /// Missing translations fall back to the English source.
    func t(_ vi: String, _ en: LocalizedText) -> String {
        switch lang {
        case .vi: return vi
        case .en: return en.english
        case .bn: return en.translated(using: BanglaStrings.table)
        case .ru: return en.translated(using: RussianStrings.table)
        case .zh: return en.translated(using: ChineseStrings.table)
        }
    }

    /// `t` for `String(format:)` patterns: the pattern is translated before the values go in.
    func format(_ vi: String, _ en: String, _ arguments: CVarArg...) -> String {
        String(format: t(vi, LocalizedText(en)), arguments: arguments)
    }

    /// Translate English labels supplied by the driver or benchmark.
    func catalog(_ english: String) -> String {
        t(english, LocalizedText(english))
    }

    func pstateHelp(_ state: String) -> String {
        format("Trạng thái hiệu năng GPU: %@. P0 là mức hiệu năng cao nhất; P8 thường dành cho tải nhẹ. Trình điều khiển tự chuyển trạng thái. Hãy xem công suất và xung bộ nhớ khi đánh giá điện năng lúc nhàn rỗi.",
               "GPU performance state: %@. P0 is the highest performance state; P8 is usually a light-load state. The driver changes states automatically. For idle power, check watts and memory clock.", state)
    }

    func tabTitle(_ tab: SidebarTab) -> String {
        switch tab {
        case .dashboard: return t("Tổng quan", "Overview")
        case .display: return t("Màn hình", "Display")
        case .performance: return t("3D & Hiệu năng", "3D & Performance")
        case .programs: return t("Theo ứng dụng", "Programs")
        case .system: return t("Hệ thống", "System")
        }
    }

    func tabSubtitle(_ tab: SidebarTab) -> String {
        switch tab {
        case .dashboard:
            return t("Giám sát GPU thời gian thực, xung nhịp, điện năng và cấu hình nhanh", "Real-time GPU telemetry, clocks, power, and quick profiles")
        case .display:
            return t("HDR, màu sắc, VRR / G-Sync, ColorSync LUT và độ phân giải HiDPI", "HDR, color output, VRR / G-Sync, ColorSync LUT, and HiDPI scaling")
        case .performance:
            return t("Chọn cấu hình có sẵn hoặc tùy chỉnh từng tính năng", "Choose a preset or adjust individual settings")
        case .programs:
            return t("Giới hạn FPS riêng từng game/app, giải mã video NVDEC và Multi-GPU", "Per-app FPS caps, NVDEC video decode allowlist, and Multi-GPU routing")
        case .system:
            return t("Kext đang nạp, kiểm tra binary, sao lưu/khôi phục và xuất báo cáo lỗi sạch", "Loaded kexts, driver binaries, backups, rollback, and sanitized diagnostics")
        }
    }

    func effectLabel(_ effect: SettingEffect) -> String {
        switch effect {
        case .relaunchApp: return t("Mở lại app", "Relaunch App")
        case .relogin: return t("Đăng xuất lại", "Log Out")
        case .reboot: return t("Cần khởi động lại", "Reboot")
        }
    }

    func archLabel(_ arch: GpuArchitecture) -> String {
        switch arch {
        case .turing: return "Turing · RTX 20 / GTX 16"
        case .ampere: return "Ampere · RTX 30"
        case .ada: return "Ada Lovelace · RTX 40"
        case .hopper: return "Hopper"
        case .blackwell: return "Blackwell · RTX 50"
        case .unknown: return "NVIDIA GPU"
        }
    }

    func bar1Summary(_ bar: Bar1Info) -> String {
        if let expansion = bar.driverExpansion {
            return t("ReBAR đang hoạt động · Trình điều khiển đã mở rộng \(expansion)",
                     "ReBAR active · Driver expanded \(expansion)")
        }
        let status: String
        switch bar.runtimeState {
        case .active: status = t("ReBAR đang hoạt động", "ReBAR active")
        case .supported: status = t("Hỗ trợ ReBAR", "ReBAR supported")
        case .unavailable: status = t("Không phát hiện hỗ trợ ReBAR", "ReBAR support not detected")
        case .unknown:
            guard bar.sizeLabel != nil else { return "" }
            status = t("Chưa rõ trạng thái ReBAR", "ReBAR state unknown")
        }
        guard let size = bar.sizeLabel else { return status }
        return "BAR1 \(size)  ·  \(status)"
    }

    func bar1Mapping(_ bar: Bar1Info) -> String {
        let unknown = t("Chưa rõ", "Unknown")
        let address = bar.addressLabel ?? unknown
        let mapped = bar.above4G.map { $0 ? t("Có", "Yes") : t("Không", "No") } ?? unknown
        return t("Địa chỉ BAR1 \(address)  ·  Above 4G \(mapped)",
                 "BAR1 base \(address)  ·  Above 4G \(mapped)")
    }

    var bar1MappingHelp: String {
        t("BAR1 là địa chỉ vật lý CPU. Above 4G cho biết trình điều khiển có quan sát thấy cửa sổ PCI ở địa chỉ từ 4 GiB trở lên hay không. Cần kiểm tra riêng thiết lập BIOS.",
          "BAR1 shows the CPU physical base address. Above 4G reports whether the driver observed a PCI window at or above 4 GiB. Check the BIOS setting separately.")
    }

    func presetName(_ preset: PerformancePreset) -> String {
        switch preset.id {
        case "balanced-apps": return t("Cân bằng", "Balanced")
        case "max-gaming": return t("Chơi game", "Gaming")
        case "low-latency": return t("Độ trễ thấp", "Low Latency")
        case "safe-stock": return t("Mặc định", "Driver Default")
        default: return preset.name
        }
    }

    func presetSubtitle(_ preset: PerformancePreset) -> String {
        switch preset.id {
        case "balanced-apps":
            return t("Phù hợp cho công việc hằng ngày và nhiều ứng dụng cùng lúc.",
                     "A good starting point for everyday work and multitasking.")
        case "max-gaming":
            return t("Điều chỉnh cách GPU xử lý khung hình khi chơi game.",
                     "Tune how the GPU processes frames for games.")
        case "low-latency":
            return t("Giới hạn hàng đợi ở 4 khung hình để chuột và phím phản hồi nhanh hơn.",
                     "Queue up to 4 frames for quicker mouse and keyboard response.")
        case "safe-stock":
            return t("Đưa các mục trong cấu hình nhanh về mặc định của driver.",
                     "Reset only the settings managed by these presets.")
        default: return preset.subtitle
        }
    }

    var unavailable: String { t("Không khả dụng với driver này", "Unavailable with this driver") }
    var configChanged: String {
        t("Cấu hình driver đã thay đổi hoặc không đọc được. Hãy kiểm tra lại trước khi lưu.",
          "Driver settings changed or could not be read. Review them again before saving.")
    }
    var notVerified: String {
        t("Không xác nhận được thay đổi. Hãy kiểm tra lại trạng thái driver.",
          "Could not verify the change. Check the driver settings again.")
    }

    func settingUnit(_ unit: String) -> String {
        guard lang == .zh else { return unit }
        switch unit {
        case "mask": return "位掩码"
        case "threads": return "线程"
        case "frames": return "帧"
        default: return unit
        }
    }

    func reviewValue(_ value: String?, for d: SettingDescriptor) -> String {
        guard let value else { return t("Mặc định", "default") }
        switch d.kind {
        case .toggle:
            if value == "1" { return t("Bật", "On") }
            if value == "0" { return t("Tắt", "Off") }
        case .choice(let options):
            if let option = options.first(where: { $0.value == value }) {
                return optionLabel(d, option)
            }
        case .integer(_, _, _, let unit):
            return "\(value) \(settingUnit(unit))"
        default: break
        }
        return value
    }

    func settingTitle(_ d: SettingDescriptor) -> String {
        if isVI {
            switch d.key {
            case VTDPolicy.p010.rawValue: return "VRAM tuyến tính cho P010"
            case VTDPolicy.surface.rawValue: return "VRAM tuyến tính cho IOSurface"
            case VTDPolicy.submit.rawValue: return "Luồng gửi lệnh sớm"
            case VTDPolicy.followup.rawValue: return "Gửi lệnh kế tiếp"
            case VTDPolicy.readyBatch.rawValue: return "Gửi theo lô đã sẵn sàng"
            case VTDPolicy.peer.rawValue: return "Ghép cặp lệnh gọi lại"
            case VTDPolicy.sweep.rawValue: return "Dọn dẹp chủ động P010"
            case DriverSettings.reservedTail: return "Gửi phần cuối đã dành chỗ"
            case NVKFenceDiagnostics.key: return "NVK · Chờ một hàng rào nhị phân"
            default: break
            }
        }
        switch d.id {
        case "app-profiles": return t("Cấu hình sẵn cho từng game", "Built-in game profiles")
        case "game-priority": return t("Ưu tiên game đang chơi", "Prioritize the active game")
        case "game-lower-bg": return t("Giảm ưu tiên ứng dụng nền", "Limit background GPU priority")
        default: break
        }
        guard isVI else { return catalog(d.title) }
        switch d.id {
        case "hdr": return "Xuất hình HDR10"
        case "10bit": return "Màu 10-bit (Scanout 30-bit)"
        case "vrr": return "Tần số quét biến thiên (VRR / G-Sync)"
        case "bpc": return "Độ sâu màu đầu ra"
        case "format": return "Định dạng điểm ảnh"
        case "range": return "Dải động màu (Dynamic Range)"
        case "hidpi": return "Chế độ HiDPI Retina"
        case "surround": return "Ghép nhiều màn hình (Surround)"
        case "edp-backlight": return "Điều chỉnh độ sáng màn laptop (eDP AUX)"
        case "startup-hz": return "Tần số quét ưu tiên khi khởi động"
        case "color-compression": return "Nén màu & độ sâu VRAM (DCC)"
        case "nvenc-dynamic-boost": return "Tăng xung động khi mã hóa H.264"
        case "gpu-boost": return "Chính sách tăng xung GPU (NVRM_610_BOOST)"
        case "vram-headroom": return "VRAM dự phòng cho WindowServer"
        case "surfin-stage-batch": return "Gom batch tải lên IOSurface (v3.4+)"
        case "vram-spill": return "Tràn VRAM sang System RAM (NVK_VRAM_SPILL)"
        case "nvk-bar-vram": return "Đặt Buffer Host-Visible lên BAR1 VRAM"
        case "maxpower-mw": return "Giới hạn công suất GPU Desktop (mW)"
        case "event-wait": return "Chờ đồng bộ sự kiện GPU (NVRM_EVENT_WAIT)"
        case "nvk-zcull": return "Loại bỏ chiều sâu phần cứng ZCULL"
        case "nvk-depth-compr": return "Nén Depth / Stencil trên VRAM"
        case "nvk-transfer-queue": return "Hàng đợi Copy Engine bất đồng bộ"
        case "dlss": return "NVIDIA DLSS Super Resolution (MetalFX)"
        case "dlss-preset": return "Mô hình DLSS (Transformer / CNN)"
        case "dlss-rr": return "DLSS Ray Reconstruction"
        case "dlss-fg": return "DLSS Frame Generation"
        case "hwrt": return "Ray Tracing phần cứng (RT Cores)"
        case "nvk-hwrt-query": return "Truy vấn Ray Tracing phần cứng NVK (v3.4+)"
        case "nvk-curves": return "Ray Tracing tóc & đường cong (NVK_CURVES)"
        case "nvconv": return "Tăng tốc tích chập MPS / CoreML (NVConv)"
        case "nvconv-tc64": return "Nhân FP32 vector & Tensor-Core 64×64 (PR #56)"
        case "nvconv-mma": return "Nhánh Tensor-Core HMMA trong NVConv"
        case "nvconv-tf32": return "Độ chính xác Tensor-Core AI / CoreML (TF32)"
        case "ws-rt-gate": return "Ngưỡng VRAM mở khóa menu Ray Tracing"
        case "local-map-sysmem": return "Đặt Shader & Descriptor lên BAR1 VRAM"
        case "shared-vram": return "Đệm bộ nhớ Shared trên VRAM"
        case "shared-vram-budget": return "Giới hạn VRAM cho Shared Buffer"
        case "hazard": return "Metal Hazard Tracking & Dynamic Rendering"
        case "hazard-dispatch": return "Chồng lấp Compute trong cùng Encoder"
        case "image-layout-general": return "Thống nhất Image Layout GENERAL"
        case "gdq-dq": return "Nối chuỗi Compute phần cứng (GDQ)"
        case "pretranslate": return "Dịch sẵn Shader chạy nền"
        case "pretranslate-threads": return "Số luồng dịch Shader nền"
        case "pipeline-threads": return "Số luồng biên dịch Pipeline"
        case "private-pool": return "Pool cấp phát Private Buffer"
        case "image-pool": return "Pool cấp phát Texture / Image"
        case "queue-depth": return "Chế độ độ trễ thấp (Hàng đợi GPU)"
        case "shader-cache-mb": return "Giới hạn dung lượng Shader Cache"
        case "fps-limit": return "Giới hạn khung hình (FPS)"
        case "angle-metal": return "Tăng tốc trình duyệt Chrome/Electron ANGLE Metal"
        case "metal4": return "Lớp API Metal 4 trên macOS 26 Tahoe"
        case "gpu-accounting": return "Báo % GPU lên Activity Monitor"
        case "card": return "Chọn GPU cho từng ứng dụng"
        case "nvencvt": return "Mã hóa video phần cứng NVENC (VideoToolbox)"
        case "webkit-nvdec": return "Giải mã video WebKit / Safari (NVDEC)"
        case "sandbox-nvdec": return "Danh sách app Sandbox dùng NVDEC"
        case "wired-cap": return "Giới hạn RAM Wired của Kernel"
        case "notebook-tgp": return "Tăng công suất động TGP cho Laptop"
        case "rtd3": return "Tiết kiệm điện Runtime D3 khi GPU nhàn rỗi"
        case "acpi-backlight": return "Điều chỉnh sáng màn hình qua ACPI"
        case "aspm": return "Tiết kiệm điện liên kết PCIe ASPM L1"
        case "nvrm-noflip": return "Xuất hình Copy-Path an toàn (-nvrmnoflip)"
        case "nvrm-settle": return "Độ trễ khởi tạo Firmware Turing (nvrmsettle)"
        case "nvrm-s3-fix": return "Phục hồi màn hình sau Sleep S3 (nvrms3fix=1)"
        case "nvrm-nopm": return "Tắt móc Sleep / Power Management (-nvrmnopm)"
        case "multigpu": return "Hỗ trợ đa GPU NVIDIA (Thử nghiệm)"
        default: return d.title
        }
    }

    func settingSubtitle(_ d: SettingDescriptor) -> String {
        switch d.id {
        case "app-profiles": return t("Dùng thiết lập tương thích đi kèm driver cho các game được hỗ trợ.",
                                      "Use the driver's compatibility settings for supported games.")
        case "game-priority": return t("Cho game dùng GPU trước các ứng dụng khác. Mặc định bật khi đã cài Game Mode.",
                                       "Give the game first access to the GPU. Auto enables this with Game Mode.")
        case "game-lower-bg": return t("Ứng dụng nền có thể chạy chậm hơn khi bạn chơi toàn màn hình.",
                                       "Background apps may run slower while you play in full screen.")
        default: break
        }
        guard isVI else { return catalog(d.subtitle) }
        switch d.id {
        case "hdr": return "Bật tín hiệu HDR10 cho màn hình hỗ trợ PQ trong EDID."
        case "10bit": return "Hiển thị bề mặt 30-bit và mở chế độ màu 10-bit trên màn hình tương thích."
        case "vrr": return "Cho phép WindowServer bật Adaptive-Sync / G-Sync Compatible."
        case "bpc": return "Số bit mỗi kênh màu truyền qua cáp DisplayPort / HDMI."
        case "format": return "Chuẩn mã hóa màu truyền ra màn hình (RGB hoặc YCbCr)."
        case "range": return "Full (0–255) cho màn máy tính hoặc Limited (16–235) cho TV."
        case "hidpi": return "Tạo các mức phân giải sắc nét kiểu Retina gấp đôi mật độ điểm ảnh."
        case "surround": return "Bitmask gộp nhiều màn thành một màn lớn (ví dụ 3 = màn 0 + màn 1)."
        case "edp-backlight": return "Bật điều khiển độ sáng màn laptop qua DisplayPort AUX (nvfbedpbl=1) nếu ACPI không hoạt động."
        case "startup-hz": return "Đặt tần số quét mong muốn (24–360 Hz) ngay khi WindowServer khởi tạo màn hình."
        case "color-compression": return "Bật nén không mất dữ liệu cho render target, MSAA và depth (WindowServer tự bỏ qua an toàn)."
        case "nvenc-dynamic-boost": return "Tăng xung khi mã hóa H.264 theo lô bằng phần cứng, không áp dụng cho thời gian thực. Cần trình điều khiển tương thích."
        case "gpu-boost": return "Chọn chế độ đẩy xung GPU: 'Chỉ ứng dụng' giúp WindowServer không giữ xung cao gây nóng máy."
        case "vram-headroom": return "Dung lượng VRAM giữ trống cho macOS WindowServer & xuất hình khi game dùng gần đầy VRAM."
        case "surfin-stage-batch": return "Gom các lượt tải lên IOSurface theo batch để tăng tốc WindowServer, video và ứng dụng Metal (v3.4+)."
        case "vram-spill": return "Cho phép đẩy bớt dữ liệu VRAM sang RAM hệ thống thay vì báo hết bộ nhớ (hữu ích cho card 6–8 GB)."
        case "nvk-bar-vram": return "Đặt buffer Vulkan host-visible lên BAR1 VRAM; tắt (0) để ép về GART System RAM trên card Small-BAR 256 MB."
        case "maxpower-mw": return "Yêu cầu trần công suất GPU theo milliwatt cho card desktop RTX 30/40/50 (vd 250000 = 250 W; 0 = mặc định VBIOS)."
        case "event-wait": return "Dùng ngắt sự kiện kernel khi chờ GPU; tắt (0) để chuyển sang polling giảm độ trễ (tối ưu cho Blackwell/Ada/Ampere)."
        case "nvk-zcull": return "Dùng khối ZCULL loại bỏ sớm pixel bị che khuất từ thông số NVRM."
        case "nvk-depth-compr": return "Bật nén không mất dữ liệu cho depth/stencil (D32F, D24S8, D16, S8) trong NVK."
        case "nvk-transfer-queue": return "Mở hàng đợi DMA Copy Engine riêng để tải texture/buffer song song với đồ họa."
        case "dlss": return "Chuyển MetalFX Temporal Upscaling sang NVIDIA DLSS khi đã cài thư viện NGX."
        case "dlss-preset": return "Ghim cố định phiên bản mô hình DLSS (Preset K / J dùng mô hình Transformer mới nhất)."
        case "dlss-rr": return "Bật khử nhiễu AI cho cảnh dò tia Ray Tracing khi game và NGX hỗ trợ."
        case "dlss-fg": return "Bật tạo khung hình bằng Optical Flow (DLSS Frame Generation)."
        case "hwrt": return "Bật tăng tốc Ray Tracing bằng nhân RT phần cứng cho các profile hỗ trợ (vd: Cyberpunk 2077)."
        case "nvk-hwrt-query": return "Bật tăng tốc phần cứng cho ray query ngay trong driver Vulkan NVK (v3.4+)."
        case "nvk-curves": return "Bật tăng tốc phần cứng cho hình học dạng đường cong / tóc trong Ray Tracing NVK."
        case "nvconv": return "Tăng tốc lớp tích chập 2D của Metal Performance Shaders (CoreML) bằng nhân NVIDIA tự xác minh độ chính xác."
        case "nvconv-tc64": return "Bật bộ nhân FP32 float4 (bv128/bv64/c4k1) và Tensor-Core 64×64 (s64v/f64vf) từ PR #56."
        case "nvconv-mma": return "Dùng nhân Tensor Core HMMA trong NVConv; tắt (0) trên GTX 16xx để chỉ chạy nhánh FP32 float4."
        case "nvconv-tf32": return "Tuỳ chọn nạp FP16 / tích luỹ FP32 trên Tensor Core (vẫn khóa epilogue theo FP32) giúp tăng mạnh tốc độ ML & Geekbench."
        case "ws-rt-gate": return "Mức working-set tối thiểu báo về cho game để mở khóa tùy chọn Ray Tracing trong menu game."
        case "local-map-sysmem": return "Đặt shader heap & descriptor lên BAR1 VRAM cho ứng dụng; máy Small-BAR tự rơi về RAM an toàn."
        case "shared-vram": return "Giữ Metal Shared buffer nóng trên VRAM, bỏ qua copyback chỉ đọc và gộp batch chuyển dữ liệu."
        case "shared-vram-budget": return "Mức VRAM tối đa mỗi tiến trình được dùng cho bộ nhớ Shared."
        case "hazard": return "Dùng Vulkan 1.3 dynamic rendering và rào chắn chính xác thay cho barrier thô."
        case "hazard-dispatch": return "Theo dõi phụ thuộc từng lệnh dispatch trong compute encoder để bỏ barrier thừa."
        case "image-layout-general": return "Giảm chuyển đổi layout giữa render pass và compute shader."
        case "gdq-dq": return "Nối chuỗi các lệnh compute liên tiếp trực tiếp trên phần cứng GPU."
        case "pretranslate": return "Biên dịch Metal shader sang SPIR-V trước khi vẽ để giảm khựng khung hình."
        case "pretranslate-threads": return "Số luồng CPU chạy nền để dịch sẵn shader."
        case "pipeline-threads": return "Số luồng song song khi dựng Vulkan graphics/compute pipeline."
        case "private-pool": return "Tái sử dụng vùng nhớ Private buffer nhỏ để giảm tải gọi kernel RM."
        case "image-pool": return "Tái sử dụng texture tạm thời (hữu ích cho cả WindowServer)."
        case "queue-depth": return "Số lệnh GPU tối đa được xếp hàng trước (thấp hơn giảm input lag, mặc định 16)."
        case "shader-cache-mb": return "Tự dọn bộ nhớ đệm SPIR-V / AIR khi vượt ngưỡng này (0 = không tự cắt)."
        case "fps-limit": return "Giới hạn FPS chung hoặc riêng từng app (10–1000; 0 = không giới hạn)."
        case "angle-metal": return "Cho phép Chrome, Edge, Discord, Electron dùng ANGLE Metal phần cứng; tắt (0) khi cần khoanh vùng lỗi trình duyệt."
        case "metal4": return "Bật hỗ trợ Metal 4 family & command queue trên macOS 26; tắt (0) nếu có app bị lỗi riêng với Metal 4."
        case "gpu-accounting": return "Hiển thị mức dùng GPU % theo từng app trong Activity Monitor (tốn nhẹ CPU)."
        case "card": return "Chỉ định card chạy cho app trên máy nhiều GPU (0 = card chính, 1..7 = card phụ)."
        case "nvencvt": return "Bật bộ mã hóa video phần cứng NVIDIA cho VideoToolbox."
        case "webkit-nvdec": return "Bật giải mã video phần cứng trên Safari / WebKit qua NVWebKitFixup."
        case "sandbox-nvdec": return "Tên tiến trình các app chạy trong Sandbox được phép giải mã video GPU."
        case "wired-cap": return "Chặn trần RAM wired GPU tính bằng MiB (0 = không giới hạn, mặc định = 1/3 RAM máy)."
        case "notebook-tgp": return "Tự động mở trần công suất GPU laptop khi cắm nguồn sạc (nvrmtgp=1)."
        case "rtd3": return "Đưa GPU laptop vào trạng thái ngủ sâu D3 khi không sử dụng để mát máy & tiết kiệm pin."
        case "acpi-backlight": return "Điều khiển độ sáng màn hình laptop thông qua ACPI (nvrmacpibl=1)."
        case "aspm": return "Bật PCIe ASPM L1 trên cổng gắn card (máy bàn nên giữ Mặc định tránh rơi card khi idle)."
        case "nvrm-noflip": return "Giữ WindowServer ở đường copy an toàn thay vì zero-copy flip để sửa nháy con trỏ hoặc màn đen sau 60 giây."
        case "nvrm-settle": return "Tăng độ trễ chờ firmware (ms) trước khi bật màn hình — đặt 10000 ms để sửa lỗi lặp AppleKeyStore trên Turing."
        case "nvrm-s3-fix": return "Bật PCIe D0 settle, khôi phục ACPI eDP MUX động và EDID/hotplug màn hình khi wake từ Sleep S3 (cần NVRM đã vá S3-eDP-Wake-Fix)."
        case "nvrm-nopm": return "Tách NVRM khỏi cây quản lý nguồn ngủ của macOS trên máy bàn bị mất màn hình sau khi sleep/wake."
        case "multigpu": return "Khởi tạo tăng tốc phần cứng cho nhiều card NVIDIA cùng lúc."
        default: return d.subtitle
        }
    }

    func settingArchNote(_ d: SettingDescriptor) -> String? {
        guard let note = d.archNote else { return nil }
        guard isVI else { return catalog(note) }
        switch d.id {
        case "local-map-sysmem":
            return "Cần Resizable BAR (BAR1 ≥ VRAM); máy Small-BAR sẽ tự động giữ trên System RAM an toàn."
        case "gdq-dq":
            return "Hoạt động trên Ampere, Ada và Blackwell; tự động bỏ qua an toàn trên Turing và Hopper."
        case "dlss-fg":
            return "Chỉ hoạt động trên GPU Ada (RTX 40) và Blackwell (RTX 50) có phần cứng Optical Flow."
        case "nvk-hwrt-query":
            return "Dùng nhân TTU phần cứng trên Ada / Blackwell trong NVK (v3.4+); tự động bỏ qua an toàn trên driver cũ."
        case "nvk-bar-vram":
            return "Nên tắt (0) khi xử lý sự cố card Turing/Ampere Small-BAR 256 MB không có Resizable BAR."
        case "maxpower-mw":
            return "Dành cho card máy bàn Ampere / Ada / Blackwell (laptop dùng boot-arg nvrmtgp=1)."
        case "event-wait":
            return "Tinh chỉnh cho Blackwell (RTX 50), Ada, Ampere và Turing; tắt (0) giúp giảm độ trễ dispatch."
        case "nvk-curves":
            return "Thiết kế cho pipeline Ray Tracing trên Ada (RTX 40) và Blackwell (RTX 50)."
        case "nvconv-tc64":
            return "Tương thích mọi đời từ Turing SM75 đến Blackwell SM120 (<= 27.1 KB shared mem); cần driver có PR #56."
        case "nvconv-mma":
            return "Tắt (0) trên GTX 16xx / Turing dòng T (không có Tensor Core) để chạy thuần FP32 float4 ổn định."
        case "nvconv-tf32":
            return "Cần Tensor Core (RTX 20 / 30 / 40 / 50); tự động bỏ qua an toàn trên GTX 16xx hoặc driver chưa có PR #56."
        case "nvrm-noflip":
            return "Giải pháp chính thức cho máy Turing, Small-BAR (256 MB) hoặc laptop hybrid bị chớp màn."
        case "nvrm-settle":
            return "Rất quan trọng cho dòng GTX 16 / RTX 20 (Turing) bị kẹt AppleKeyStore khi khởi động."
        case "nvrm-s3-fix":
            return "Hỗ trợ đa máy: laptop Intel/AMD có ACPI MUX, laptop dGPU-only không iGPU và máy bàn dùng màn hình DP/HDMI."
        case "nvrm-nopm":
            return "Hữu ích cho PC dùng Turing / Ampere / Blackwell bị lỗi đánh thức sau khi ngủ (sleep/wake)."
        default:
            return note
        }
    }

    func optionLabel(_ d: SettingDescriptor, _ opt: EnumOption) -> String {
        if opt.label == "Off" { return t("Tắt", "Off") }
        if opt.label == "On" { return t("Bật", "On") }
        if lang == .zh {
            if d.id == "bpc" { return "每通道 \(opt.value) 位" }
            if d.id == "dlss-preset" { return opt.label.replacingOccurrences(of: "Preset ", with: "预设 ") }
        }
        guard isVI else { return catalog(opt.label) }
        switch (d.id, opt.value) {
        case ("range", "1"): return "Đầy đủ (0–255)"
        case ("range", "2"): return "Giới hạn (16–235)"
        case ("local-map-sysmem", "1"): return "System RAM (An toàn)"
        case ("local-map-sysmem", "apps"): return "Ứng dụng lên BAR1"
        case ("local-map-sysmem", "0"): return "Tất cả lên BAR1"
        case ("shared-vram", "0"), ("hazard", "0"), ("pretranslate", "0"): return "Tắt"
        case ("shared-vram", "apps"), ("hazard", "apps"), ("pretranslate", "apps"): return "Chỉ ứng dụng (Khuyên dùng)"
        case ("shared-vram", "1"), ("hazard", "1"), ("pretranslate", "1"): return "Tất cả tiến trình"
        case ("gpu-boost", "0"): return "Tắt (Mặc định idle)"
        case ("gpu-boost", "apps"): return "Chỉ ứng dụng (Khuyên dùng)"
        case ("gpu-boost", "1"): return "Theo đợt (Burst)"
        case ("gpu-boost", "hold"): return "Giữ xung tối đa (Hold)"
        case ("nvconv-tf32", "0"): return "FP32 chặt (Mặc định)"
        case ("nvconv-tf32", "1"): return "TF32 Chính xác cao (1)"
        case ("nvconv-tf32", "2"): return "TF32 Cân bằng (2)"
        case ("nvconv-tf32", "3"): return "TF32 Nhanh nhất · Max ML (3)"
        default: return opt.label
        }
    }

    func defaultDesc(_ d: SettingDescriptor) -> String {
        guard isVI else { return catalog(d.defaultDescription) }
        switch d.defaultDescription {
        case "Driver Default": return "Mặc định"
        case "Auto": return "Tự động"
        case "Off": return "Tắt"
        case "On": return "Bật"
        case "System RAM": return "System RAM"
        case "Unlimited": return "Không giới hạn"
        case "Primary (0)": return "GPU chính (0)"
        case "None": return "Trống"
        case "Auto (1/3 RAM)": return "Tự động (1/3 RAM)"
        case "EDID Preferred": return "Theo EDID màn hình"
        case "Burst": return "Theo đợt (Burst)"
        case "Auto (On if installed)": return "Tự động (Bật nếu có NGX)"
        case "Firmware Default": return "Theo BIOS/Firmware"
        default: return d.defaultDescription
        }
    }

    func updateFailure(_ error: AppUpdateError?) -> String {
        switch error {
        case .unavailable:
            return t("Bản phát hành thiếu gói ZIP hoặc mã SHA-256. Hãy xem ghi chú phát hành.",
                     "This release needs a ZIP and SHA-256 digest. See Release Notes.")
        case .readOnly:
            return t("Không thể thay thế ứng dụng ở đây. Hãy mở NVControl từ thư mục có quyền ghi.",
                     "Cannot replace the app here. Open NVControl from a writable folder.")
        case .integrity, .invalidApp:
            return t("Không xác minh được bản cập nhật. Bản đang dùng được giữ nguyên.",
                     "Update verification failed. The current app is unchanged.")
        case .restart:
            return t("Không thể mở bản mới. Đã khôi phục bản cũ.",
                     "The new app could not start. The previous version was restored.")
        case .recoveryNeeded(let backup):
            return t("Hãy khôi phục bản cũ từ \(backup.path)", "Restore the previous app from \(backup.path)")
        case .download, nil:
            return t("Cập nhật thất bại. Hãy thử lại.", "Update failed. Please try again.")
        }
    }

    func s3InstallStatus(_ stage: S3KextInstallStage, version: String, progress: Double?) -> String {
        let verLabel = version.isEmpty ? "" : " (v\(version))"
        switch stage {
        case .checkingRelease:
            return t(
                "Bước 1/6: Đang kiểm tra bản phát hành S3\(verLabel)...",
                "Step 1/6: Checking matching S3 release\(verLabel)..."
            )
        case let .downloading(received, total, bytesPerSec):
            let receivedMiB = Double(received) / (1024.0 * 1024.0)
            let speedMiB = bytesPerSec / (1024.0 * 1024.0)
            if let progress {
                let totalMiB = Double(total) / (1024.0 * 1024.0)
                let pct = Int((progress * 100.0).rounded())
                return format(
                    "Bước 2/6: Đang tải %.1f / %.1f MiB (%d%% · %.1f MiB/s)...",
                    "Step 2/6: Downloading %.1f / %.1f MiB (%d%% · %.1f MiB/s)...",
                    receivedMiB, totalMiB, pct, speedMiB
                )
            } else {
                return format(
                    "Bước 2/6: Đang tải %.1f MiB (%.1f MiB/s)...",
                    "Step 2/6: Downloading %.1f MiB (%.1f MiB/s)...",
                    receivedMiB, speedMiB
                )
            }
        case .verifyingChecksum:
            return t(
                "Bước 3/6: Đang kiểm tra SHA-256 của gói kext...",
                "Step 3/6: Verifying archive SHA-256..."
            )
        case .extracting:
            return t(
                "Bước 4/6: Đang giải nén & kiểm tra chữ ký kext...",
                "Step 4/6: Extracting & verifying kext signatures..."
            )
        case .preflightCheck:
            return t(
                "Bước 5/6: Đang kiểm tra tương thích AuxKC & driver...",
                "Step 5/6: Checking AuxKC & driver compatibility..."
            )
        case .installingPrivileged:
            return t(
                "Bước 6/6: Nhập mật khẩu Admin & đang rebuild AuxKC (có thể mất 15–45s)...",
                "Step 6/6: Enter Admin password & rebuilding AuxKC (may take 15–45s)..."
            )
        }
    }

    func errorDetail(_ error: Error) -> String {
        guard isZH else { return error.localizedDescription }
        if let installError = error as? S3KextInstallError {
            return s3ErrorDetail(installError)
        }
        guard let validation = error as? ConfigValidationError else {
            return error.localizedDescription
        }

        let setting: String
        let detail: String
        switch validation {
        case let .unsafeCharacter(name):
            setting = name
            detail = "包含不允许使用的字符"
        case let .invalidValue(name, reason):
            setting = name
            switch reason {
            case "Expected on, off, or default": detail = "应为开启、关闭或默认"
            case "FPS limit must be 0 or 10–1000": detail = "帧率上限须为 0 或 10–1000"
            case "Empty FPS rule list": detail = "帧率规则列表为空"
            case "Expected App=FPS format": detail = "应使用 App=FPS（应用名=帧率）格式"
            case "GPU index must be 0–7": detail = "GPU 编号须为 0–7"
            case "Expected App=Index format": detail = "应使用 App=Index（应用名=GPU 编号）格式"
            case _ where reason.hasPrefix("Allowed values: "):
                detail = "可用值：\(reason.dropFirst("Allowed values: ".count))"
            case _ where reason.hasPrefix("Invalid entry "):
                detail = "无效条目：\(reason.dropFirst("Invalid entry ".count))"
            default:
                if let descriptor = DriverCatalog.all.first(where: { $0.title == name }),
                   case let .integer(min, max, _, _) = descriptor.kind {
                    detail = "须在 \(min) 至 \(max) 之间"
                } else {
                    detail = reason
                }
            }
        }

        let title = DriverCatalog.all.first { $0.title == setting }.map(settingTitle) ?? setting
        return "\(title)：\(detail)"
    }

    private func s3ErrorDetail(_ error: S3KextInstallError) -> String {
        switch error {
        case let .unsupportedDriverVersion(version):
            let label = version.isEmpty ? "未知" : "v\(version)"
            return "找不到适用于当前驱动（\(label)）的 S3-eDP-Wake-Fix 安装包。"
        case .invalidReleaseData:
            return "无法解析 GitHub 上的 S3-eDP-Wake-Fix 发布信息。"
        case let .downloadFailed(detail):
            return "下载失败：\(detail)"
        case let .checksumMismatch(expected, actual):
            return "S3 Kext 压缩包的 SHA-256 校验失败（预期 \(expected.prefix(12))…，实际 \(actual.prefix(12))…）。"
        case .missingInstallerInArchive:
            return "S3-eDP-Wake-Fix 压缩包缺少 kit.json 或所需的 Kext。"
        case let .preflightFailed(output):
            return "安装前检查未通过：\n\(output)"
        case let .installFailed(detail):
            return "S3 Kext 安装失败：\(detail)"
        }
    }
}

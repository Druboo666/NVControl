import CoreServices
import XCTest
@testable import NVControlCore

final class NVControlCoreTests: XCTestCase {
    @MainActor
    func testFastDiagnosticCommandsAndPipeTimeout() async {
        let fast = await SystemAccess.runProcess(executable: "/bin/sh", arguments: ["-c", "printf out; printf err >&2"])
        XCTAssertEqual(fast.exitCode, 0)
        XCTAssertEqual(fast.stdout, "out")
        XCTAssertEqual(fast.stderr, "err")
        let pending = await SystemAccess.runProcess(executable: "/bin/sh", arguments: ["-c", "sleep 2 & printf partial"])
        XCTAssertEqual(pending.exitCode, -2)
        XCTAssertTrue(pending.stdout.isEmpty)
    }

    func testOnlyLoginItemOpenEventStartsInMenuBar() {
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEOpenApplication),
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        XCTAssertFalse(SystemAccess.isBackgroundLaunch(arguments: [], event: event))

        event.setParam(NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)),
                       forKeyword: AEKeyword(keyAEPropData))
        XCTAssertTrue(SystemAccess.isBackgroundLaunch(arguments: [], event: event))
    }

    func testCommandLineLaunchRequiresExplicitBackgroundFlag() {
        XCTAssertFalse(SystemAccess.isBackgroundLaunch(arguments: ["NVControl"], event: nil))
        XCTAssertTrue(SystemAccess.isBackgroundLaunch(arguments: ["NVControl", "--background"], event: nil))
    }

    func testConfUserBlockPreservesOutsideLinesAndUpdatesAtomically() throws {
        let initial = """
        NVMTL_VRAM_HEADROOM_MB=768
        NVMTL_NVENCVT=1

        # --- my settings, kept on update ---
        NVMTL_COLOR_COMPRESSION=1
        NVMTL_PIPELINE_THREADS=8
        # --- end my settings ---
        """

        let updated = ConfigEngine.confSetUserBlock(in: initial, key: "NVMTL_HAZARD", value: "apps")
        XCTAssertTrue(updated.contains("NVMTL_VRAM_HEADROOM_MB=768"))
        XCTAssertEqual(ConfigEngine.confGetUserBlock(from: updated, key: "NVMTL_COLOR_COMPRESSION"), "1")
        XCTAssertEqual(ConfigEngine.confGetUserBlock(from: updated, key: "NVMTL_HAZARD"), "apps")

        let removed = ConfigEngine.confSetUserBlock(in: updated, key: "NVMTL_HAZARD", value: nil)
        XCTAssertNil(ConfigEngine.confGetUserBlock(from: removed, key: "NVMTL_HAZARD"))
        XCTAssertEqual(ConfigEngine.confGetUserBlock(from: removed, key: "NVMTL_COLOR_COMPRESSION"), "1")
    }

    func testConfUserBlockCreatedAndRemovedCleanlyWhenEmpty() {
        let initial = "NVMTL_VRAM_HEADROOM_MB=768\n"
        let withOne = ConfigEngine.confSetUserBlock(in: initial, key: "NVMTL_COLOR_COMPRESSION", value: "1")
        XCTAssertTrue(withOne.contains(DriverCatalog.blockStart))
        XCTAssertTrue(withOne.contains("NVMTL_COLOR_COMPRESSION=1"))

        let cleared = ConfigEngine.confSetUserBlock(in: withOne, key: "NVMTL_COLOR_COMPRESSION", value: nil)
        XCTAssertFalse(cleared.contains(DriverCatalog.blockStart))
        XCTAssertTrue(cleared.contains("NVMTL_VRAM_HEADROOM_MB=768"))
    }

    func testBootArgsPreservesAllUnrelatedHackintoshArgs() {
        let line = "keepsyms=1 alcid=11 -lilubetaall nvfb=1 nvfbhidpi=1 nvrmtgp=1"
        let added = ConfigEngine.bootArgSet(in: line, key: "nvfbhdr", value: "1")
        XCTAssertEqual(added, "keepsyms=1 alcid=11 -lilubetaall nvfb=1 nvfbhidpi=1 nvrmtgp=1 nvfbhdr=1")

        let replaced = ConfigEngine.bootArgSet(in: added, key: "nvfbhidpi", value: "0")
        XCTAssertEqual(ConfigEngine.bootArgGet(from: replaced, key: "nvfbhidpi"), "0")
        XCTAssertEqual(ConfigEngine.bootArgGet(from: replaced, key: "alcid"), "11")
        XCTAssertTrue(replaced.contains("-lilubetaall"))

        let removed = ConfigEngine.bootArgSet(in: replaced, key: "nvfbhdr", value: nil)
        XCTAssertNil(ConfigEngine.bootArgGet(from: removed, key: "nvfbhdr"))
        XCTAssertTrue(removed.contains("nvrmtgp=1"))
    }

    func testValidationRejectsInjectionAndOutOfRangeValues() {
        let fpsDesc = DriverCatalog.byId["fps-limit"]!
        XCTAssertEqual(try ConfigEngine.normalize(fpsDesc, rawValue: "Minecraft=144,*=0"), "Minecraft=144,*=0")
        XCTAssertEqual(try ConfigEngine.normalize(fpsDesc, rawValue: "60"), "60")
        XCTAssertNil(try ConfigEngine.normalize(fpsDesc, rawValue: "default"))
        XCTAssertThrowsError(try ConfigEngine.normalize(fpsDesc, rawValue: "Game=60;rm -rf /"))
        XCTAssertThrowsError(try ConfigEngine.normalize(fpsDesc, rawValue: "5"))
        XCTAssertThrowsError(try ConfigEngine.normalize(fpsDesc, rawValue: "1001"))

        let hzDesc = DriverCatalog.byId["startup-hz"]!
        XCTAssertEqual(try ConfigEngine.normalize(hzDesc, rawValue: "144"), "144")
        XCTAssertThrowsError(try ConfigEngine.normalize(hzDesc, rawValue: "500"))
        XCTAssertThrowsError(try ConfigEngine.normalize(hzDesc, rawValue: "-1"))

        let localMapDesc = DriverCatalog.byId["local-map-sysmem"]!
        XCTAssertEqual(try ConfigEngine.normalize(localMapDesc, rawValue: "apps"), "apps")
        XCTAssertEqual(try ConfigEngine.normalize(localMapDesc, rawValue: "0"), "0")
        XCTAssertThrowsError(try ConfigEngine.normalize(localMapDesc, rawValue: "apps;id"))
    }

    func testFpsRulesRoundTrip() {
        let encoded = ConfigEngine.encodeFpsRules(
            globalLimit: 0,
            appRules: [FpsRule(appName: "Minecraft", limit: 144), FpsRule(appName: "Blender", limit: 60)]
        )
        XCTAssertEqual(encoded, "Minecraft=144,Blender=60,*=0")
        let parsed = ConfigEngine.parseFpsRules(encoded)
        XCTAssertEqual(parsed.globalLimit, 0)
        XCTAssertEqual(parsed.appRules.count, 2)
        XCTAssertEqual(parsed.appRules[0].appName, "Minecraft")
        XCTAssertEqual(parsed.appRules[0].limit, 144)
    }

    func testBuildPlanSeparatesConfAndBootArgsAndTracksEffects() throws {
        let conf = """
        NVMTL_NVENCVT=1

        # --- my settings, kept on update ---
        NVMTL_COLOR_COMPRESSION=1
        # --- end my settings ---
        """
        let bootArgs = "alcid=11 nvfb=1"

        let plan = try ConfigEngine.buildPlan(
            desiredValues: [
                "color-compression": "1",
                "hazard": "apps",
                "hdr": "1"
            ],
            currentConfText: conf,
            currentBootArgs: bootArgs
        )

        XCTAssertEqual(plan.changes.count, 2)
        XCTAssertTrue(plan.needsReboot)
        XCTAssertNotNil(plan.newConfText)
        XCTAssertNotNil(plan.newBootArgs)
        XCTAssertEqual(ConfigEngine.confGetUserBlock(from: plan.newConfText!, key: "NVMTL_HAZARD"), "apps")
        XCTAssertEqual(ConfigEngine.bootArgGet(from: plan.newBootArgs!, key: "nvfbhdr"), "1")
    }

    func testSmiParserAndThrottleDecoder() {
        let sample = """
        temperature_c 54.5
        power_w 42.125
        power_limit_w requested 105.0 enforced 105.0
        clock_mhz_graphics 2355 target 2400
        clock_mhz_memory 8001 target 8001
        clock_mhz_video 1950 target 1950
        clock_mhz_sm 2355 target 2400
        pstate P0
        util_gpu_pct 87
        util_memory_pct 42
        util_nvenc_pct 12
        util_nvdec_pct 0
        throttle_reasons 0x5
        fan_rpm 3200
        tgp_mode on (follow power source yes, power source mains)
        """
        let snap = TelemetryParsers.parseSmiOutput(sample)
        XCTAssertTrue(snap.available)
        XCTAssertEqual(snap.temperatureC, 54.5)
        XCTAssertEqual(snap.powerW, 42.125)
        XCTAssertEqual(snap.powerLimitEnforcedW, 105.0)
        XCTAssertEqual(snap.graphicsClockMHz, 2355)
        XCTAssertEqual(snap.memoryClockMHz, 8001)
        XCTAssertEqual(snap.pstate, "P0")
        XCTAssertEqual(snap.gpuUtilPct, 87)
        XCTAssertEqual(snap.nvencUtilPct, 12)
        XCTAssertEqual(snap.fanRPM, 3200)
        XCTAssertEqual(snap.decodedThrottleReasons.map(\.label), ["GPU Idle", "SW Power Cap"])
    }

    func testKmutilParserAndDiagnosticsSanitizer() {
        let kmutilSample = """
          145    0 0xffffff7f9829d000 0x35c0d    0x35c0d    com.nullmoth.NVRMFB (3.2) 3BEA59E2-1A5D-3AEA-A9EE-D7B8EBB8B5F7 <136 19 7 6 3 1>
          161    0 0xffffff7f97326000 0xe232cc   0xe232cc   com.nullmoth.NVRM (0.1) 26F11754-37FC-3188-80F2-C53D74DD9C09 <19 17 9 7 6 3 1>
        """
        let kexts = TelemetryParsers.parseKmutilNullmoth(kmutilSample)
        XCTAssertEqual(kexts.count, 2)
        XCTAssertEqual(kexts[0].bundleId, "com.nullmoth.NVRM")
        XCTAssertEqual(kexts[0].uuid, "26F11754-37FC-3188-80F2-C53D74DD9C09")

        let dirty = "Path /Users/alice/Downloads host 192.168.3.5 user alice"
        let clean = TelemetryParsers.sanitizeDiagnostics(dirty, username: "alice")
        XCTAssertFalse(clean.contains("alice"))
        XCTAssertFalse(clean.contains("192.168.3.5"))
        XCTAssertTrue(clean.contains("/Users/<user>/Downloads"))
        XCTAssertTrue(clean.contains("<local-ip>"))
    }

    func testGpuArchitectureDetection() {
        XCTAssertEqual(GpuArchitecture.detect(from: "NVIDIA GeForce RTX 4050 Laptop GPU"), .ada)
        XCTAssertEqual(GpuArchitecture.detect(from: "NVIDIA GeForce RTX 5060"), .blackwell)
        XCTAssertEqual(GpuArchitecture.detect(from: "NVIDIA GeForce RTX 3080"), .ampere)
        XCTAssertEqual(GpuArchitecture.detect(from: "NVIDIA GeForce RTX 2060"), .turing)
        XCTAssertTrue(GpuArchitecture.ada.supportsGDQ)
        XCTAssertTrue(GpuArchitecture.ampere.supportsGDQ)
        XCTAssertTrue(GpuArchitecture.blackwell.supportsGDQ)
        XCTAssertFalse(GpuArchitecture.turing.supportsGDQ)
    }

    func testAllUserBlockSettingsMatchInstallerKeptRegex() throws {
        for desc in DriverCatalog.all where desc.storage == .confUserBlock {
            let sampleValue: String
            switch desc.kind {
            case .toggle: sampleValue = "1"
            case let .choice(opts): sampleValue = opts[0].value
            case let .integer(minVal, maxVal, _, _): sampleValue = "\(min(max(minVal, 10), maxVal))"
            case .fpsMap: sampleValue = "Minecraft=144,*=0"
            case .cardMap: sampleValue = "Blender=1,*=0"
            case .csvList: sampleValue = "Stremio"
            }
            let normalized = try ConfigEngine.normalize(desc, rawValue: sampleValue)
            XCTAssertNotNil(normalized, "Expected normalized value for \(desc.id)")
            let line = "\(desc.key)=\(normalized!)"
            XCTAssertTrue(ConfigEngine.isKeptConfLine(line), "Key \(desc.key) would be dropped by installer KEPT regex")
        }
    }

    func testNewBoostDlssAndKernelOptionsValidate() throws {
        let boost = DriverCatalog.byId["gpu-boost"]!
        XCTAssertEqual(try ConfigEngine.normalize(boost, rawValue: "apps"), "apps")
        XCTAssertEqual(try ConfigEngine.normalize(boost, rawValue: "hold"), "hold")
        XCTAssertThrowsError(try ConfigEngine.normalize(boost, rawValue: "turbo"))

        let dlssPreset = DriverCatalog.byId["dlss-preset"]!
        XCTAssertEqual(try ConfigEngine.normalize(dlssPreset, rawValue: "11"), "11")
        XCTAssertThrowsError(try ConfigEngine.normalize(dlssPreset, rawValue: "99"))

        let hz = DriverCatalog.byId["startup-hz"]!
        XCTAssertEqual(try ConfigEngine.normalize(hz, rawValue: "165"), "165")
        XCTAssertThrowsError(try ConfigEngine.normalize(hz, rawValue: "10"))

        let rtd3 = DriverCatalog.byId["rtd3"]!
        XCTAssertEqual(try ConfigEngine.normalize(rtd3, rawValue: "on"), "1")

        // Dead v3.4 no-op options must not be exposed in the catalog
        XCTAssertNil(DriverCatalog.byId["vibrance"])
        XCTAssertNil(DriverCatalog.byId["dsr"])
        XCTAssertNil(DriverCatalog.byId["rotscale"])
        XCTAssertNil(DriverCatalog.byId["nvenc-hevc-444"])
    }

    func testUserBlockOverridesPreserveTopLevelDefaultsOnReset() throws {
        let baseConf = """
        NVMTL_VRAM_HEADROOM_MB=256
        NVMTL_NVENCVT=1
        NVMTL_WEBKIT_NVDEC=1
        """

        let planOverride = try ConfigEngine.buildPlan(
            desiredValues: [
                "vram-headroom": "512",
                "nvencvt": "0",
                "webkit-nvdec": "0"
            ],
            currentConfText: baseConf,
            currentBootArgs: ""
        )
        let overriddenConf = try XCTUnwrap(planOverride.newConfText)
        XCTAssertTrue(overriddenConf.contains(DriverCatalog.blockStart))
        XCTAssertTrue(overriddenConf.contains("NVMTL_VRAM_HEADROOM_MB=512"))
        XCTAssertTrue(overriddenConf.contains("NVMTL_NVENCVT=0"))
        XCTAssertTrue(overriddenConf.contains("NVMTL_WEBKIT_NVDEC=0"))

        let planReset = try ConfigEngine.buildPlan(
            desiredValues: [
                "vram-headroom": nil,
                "nvencvt": nil,
                "webkit-nvdec": nil
            ],
            currentConfText: overriddenConf,
            currentBootArgs: ""
        )
        let resetConf = try XCTUnwrap(planReset.newConfText)
        XCTAssertFalse(resetConf.contains(DriverCatalog.blockStart))
        XCTAssertTrue(resetConf.contains("NVMTL_VRAM_HEADROOM_MB=256"))
        XCTAssertTrue(resetConf.contains("NVMTL_NVENCVT=1"))
        XCTAssertTrue(resetConf.contains("NVMTL_WEBKIT_NVDEC=1"))
    }

    func testLiveColorLUTComputationAndSysctlAllowlist() {
        let neutral = LiveDisplayControl.computeLUTTables(tone: LiveColorTone())
        XCTAssertEqual(neutral.r.count, 256)
        XCTAssertEqual(Double(neutral.r.first!), 0.0, accuracy: 0.001)
        XCTAssertEqual(Double(neutral.r.last!), 1.0, accuracy: 0.001)
        XCTAssertEqual(Double(neutral.g[128]), Double(neutral.b[128]), accuracy: 0.001)

        let warm = LiveDisplayControl.computeLUTTables(tone: LiveColorTone(gamma: 1.15, contrast: 1.1, warmth: 0.2))
        XCTAssertGreaterThan(warm.r[200], warm.b[200])
        XCTAssertTrue(warm.r.allSatisfy { $0 >= 0 && $0 <= 1 })

        XCTAssertTrue(SystemAccess.allowedLiveSysctls.contains("debug.nvrm_tgp_enable"))
        XCTAssertTrue(SystemAccess.allowedLiveSysctls.contains("debug.nvrmfb_flip_interval"))
        XCTAssertFalse(SystemAccess.allowedLiveSysctls.contains("kern.boottime"))
    }

    func testParseDlssSnippetFiles() {
        let full = SystemAccess.parseDlssSnippetFiles([
            "libnvidia-ngx-dlssg.so.310.9.16",
            "libnvidia-ngx-dlssd.so.310.9.16",
            "libnvidia-ngx-dlss.so.310.9.16"
        ])
        XCTAssertEqual(full.version, "310.9.16")
        XCTAssertTrue(full.hasSR)
        XCTAssertTrue(full.hasRR)
        XCTAssertTrue(full.hasFG)

        let empty = SystemAccess.parseDlssSnippetFiles([])
        XCTAssertNil(empty.version)
        XCTAssertFalse(empty.hasSR)
        XCTAssertFalse(empty.hasRR)
        XCTAssertFalse(empty.hasFG)
    }

    func testProfileExportImportRoundTripAndValidation() throws {
        let input: [String: String?] = [
            "color-compression": "1",
            "local-map-sysmem": "apps",
            "dlss-preset": "11",
            "nvconv-tf32": "3",
            "ws-rt-gate": "5120"
        ]
        let data = try ConfigEngine.exportProfileJSON(values: input, gpuName: "RTX 4050")
        let restored = try ConfigEngine.importProfileJSON(data)
        XCTAssertEqual(restored["color-compression"] ?? nil, "1")
        XCTAssertEqual(restored["local-map-sysmem"] ?? nil, "apps")
        XCTAssertEqual(restored["dlss-preset"] ?? nil, "11")
        XCTAssertEqual(restored["nvconv-tf32"] ?? nil, "3")
        XCTAssertEqual(restored["ws-rt-gate"] ?? nil, "5120")

        let malicious = #"{"schemaVersion":1,"exportedAt":"now","gpuName":"x","settings":{"fps-limit":"evil;rm -rf /"}}"#.data(using: .utf8)!
        XCTAssertThrowsError(try ConfigEngine.importProfileJSON(malicious))
    }

    func testAppVersionParsingAndComparison() {
        let v120 = AppVersion(parsing: "v1.2.0")
        let v130 = AppVersion(parsing: "1.3.0")
        let v1100 = AppVersion(parsing: "v1.10.0-rc1")
        let v20 = AppVersion(parsing: "2.0")

        XCTAssertEqual(v120?.description, "1.2.0")
        XCTAssertEqual(v130?.description, "1.3.0")
        XCTAssertEqual(v1100?.description, "1.10.0")
        XCTAssertEqual(v20?.description, "2.0.0")

        XCTAssertLessThan(v120!, v130!)
        XCTAssertLessThan(v130!, v1100!)
        XCTAssertLessThan(v1100!, v20!)
        XCTAssertEqual(AppVersion(parsing: "v1.3.0"), AppVersion(parsing: "1.3"))
        XCTAssertNil(AppVersion(parsing: "not-a-version"))
        XCTAssertNil(AppVersion(parsing: "1.2.3.4"))
    }

    func testParseGitHubReleaseJSONPicksDmgOverZipAndRejectsUnsafeSchemes() throws {
        let json = #"""
        {
          "tag_name": "v1.3.0",
          "name": "NVControl v1.3.0",
          "body": "Adds Neo-Kyoto RTX benchmark and DMG installer.",
          "html_url": "https://github.com/xnpty/NVControl/releases/tag/v1.3.0",
          "published_at": "2026-12-10T12:00:00Z",
          "assets": [
            {
              "name": "NVControl-v1.3.0-macos-x86_64.zip",
              "browser_download_url": "https://github.com/xnpty/NVControl/releases/download/v1.3.0/NVControl-v1.3.0-macos-x86_64.zip"
            },
            {
              "name": "NVControl-v1.3.0-macos-x86_64.dmg",
              "browser_download_url": "https://github.com/xnpty/NVControl/releases/download/v1.3.0/NVControl-v1.3.0-macos-x86_64.dmg"
            }
          ]
        }
        """#.data(using: .utf8)!

        let info = try UpdateChecker.parseGitHubReleaseJSON(json)
        XCTAssertEqual(info.version, AppVersion(major: 1, minor: 3, patch: 0))
        XCTAssertEqual(info.dmgDownloadURL?.lastPathComponent, "NVControl-v1.3.0-macos-x86_64.dmg")
        XCTAssertEqual(info.zipDownloadURL?.lastPathComponent, "NVControl-v1.3.0-macos-x86_64.zip")
        XCTAssertEqual(info.preferredDownloadURL, info.dmgDownloadURL)

        let unsafeScheme = #"{"tag_name":"v1.4.0","html_url":"javascript:alert(1)","assets":[]}"#.data(using: .utf8)!
        XCTAssertThrowsError(try UpdateChecker.parseGitHubReleaseJSON(unsafeScheme))
    }

    func testPresetsAreMutuallyExclusiveOnAllArchitectures() {
        for arch in [GpuArchitecture.turing, .ampere, .ada, .blackwell] {
            let presets = DriverPresets.all(for: arch)
            XCTAssertEqual(presets.count, 4)
            for chosen in presets {
                var state: [String: String?] = [:]
                for (k, v) in chosen.values {
                    state[k] = v
                }
                let matched = presets.filter { candidate in
                    candidate.values.allSatisfy { (k, expected) in
                        (state[k] ?? nil) == expected
                    }
                }
                XCTAssertEqual(
                    matched.map(\.id),
                    [chosen.id],
                    "Architecture \(arch.rawValue) preset \(chosen.id) must match exclusively, got \(matched.map(\.id))"
                )
            }
        }
    }

    func testUpstreamV34ControlsAndPrezeroTelemetry() throws {
        XCTAssertTrue(SystemAccess.allowedLiveSysctls.contains("debug.nvrmfb_vram_prezero"))

        let surfin = try XCTUnwrap(DriverCatalog.byId["surfin-stage-batch"])
        XCTAssertEqual(surfin.key, "NVMTL_SURFIN_STAGE_BATCH")
        XCTAssertEqual(try ConfigEngine.normalize(surfin, rawValue: "1"), "1")

        let hwrtQuery = try XCTUnwrap(DriverCatalog.byId["nvk-hwrt-query"])
        XCTAssertEqual(hwrtQuery.key, "NVK_HWRT_QUERY")
        XCTAssertEqual(try ConfigEngine.normalize(hwrtQuery, rawValue: "1"), "1")

        let k = KernelTelemetry()
        var km = k
        km.vramPrezeroHits = 190
        km.vramPrezeroMisses = 10
        km.vramPrezeroPoolBytes = 52 * 1024 * 1024
        XCTAssertEqual(km.vramPrezeroHitRatePct, 95.0, accuracy: 0.01)
        XCTAssertEqual(km.vramPrezeroPoolMiB, 52.0, accuracy: 0.01)
    }

    func testMultiGpuArchitectureBar1AndTensorCoreDetection() {
        XCTAssertEqual(GpuArchitecture.detect(from: "NVIDIA T500"), .turing)
        XCTAssertEqual(GpuArchitecture.detect(from: "NVIDIA T550 Laptop GPU"), .turing)
        XCTAssertEqual(GpuArchitecture.detect(from: "NVIDIA T1200 Laptop GPU"), .turing)
        XCTAssertEqual(GpuArchitecture.detect(from: "NVIDIA GeForce GTX 1660 SUPER"), .turing)
        XCTAssertEqual(GpuArchitecture.detect(from: "NVIDIA RTX A500 Laptop GPU"), .ampere)
        XCTAssertEqual(GpuArchitecture.detect(from: "NVIDIA RTX PRO 6000 Blackwell"), .blackwell)

        XCTAssertFalse(GpuArchitecture.detectHasTensorCores(from: "NVIDIA GeForce GTX 1660 SUPER"))
        XCTAssertFalse(GpuArchitecture.detectHasTensorCores(from: "NVIDIA T1200 Laptop GPU"))
        XCTAssertTrue(GpuArchitecture.detectHasTensorCores(from: "NVIDIA GeForce RTX 2060 SUPER"))
        XCTAssertTrue(GpuArchitecture.detectHasTensorCores(from: "NVIDIA GeForce RTX 3080"))
        XCTAssertTrue(GpuArchitecture.detectHasTensorCores(from: "NVIDIA GeForce RTX 4050 Laptop GPU"))
        XCTAssertTrue(GpuArchitecture.detectHasTensorCores(from: "NVIDIA GeForce RTX 5060"))

        let fullBar = "bar0@0x10:0x80000000+0x1000000 bar1@0x14:0x7c00000000+0x200000000 bar2@0x1c:0x7e00000000+0x2000000 "
        XCTAssertEqual(SystemAccess.parseBar1SizeMB(fromNvrmBars: fullBar), 8192)
        let smallBar = "bar0@0x10:0x80000000+0x1000000 bar1@0x14:0x7c00000000+0x10000000 bar2@0x1c:0x7e00000000+0x2000000 "
        XCTAssertEqual(SystemAccess.parseBar1SizeMB(fromNvrmBars: smallBar), 256)

        var gpu = GpuHardwareInfo()
        gpu.recommendedVramMB = 8192
        gpu.bar1SizeMB = 256
        XCTAssertTrue(gpu.isSmallBar)
        gpu.bar1SizeMB = 8192
        XCTAssertFalse(gpu.isSmallBar)
    }

    func testGpuMemoryUsesOnlySelectedDeviceAndValidSizes() {
        let missing = SystemAccess.readGpuMemory(registryID: 0)
        XCTAssertNil(missing.totalMB)
        XCTAssertNil(missing.bar1.sizeMB)
        XCTAssertEqual(missing.bar1.firmwareState, .unknown)
        let bytes = NSNumber(value: 12 * 1024 * 1024 * 1024)
        XCTAssertEqual(SystemAccess.totalVramMB(totalMB: 8192, totalBytes: bytes, statisticsBytes: nil), 8192)
        XCTAssertEqual(SystemAccess.totalVramMB(totalMB: 0, totalBytes: bytes, statisticsBytes: nil), 12288)
        XCTAssertEqual(SystemAccess.totalVramMB(totalMB: nil, totalBytes: -1, statisticsBytes: bytes), 12288)
        XCTAssertNil(SystemAccess.totalVramMB(totalMB: nil, totalBytes: 0, statisticsBytes: nil))
    }

    func testVramPrefersDriverTotalOverMetalWorkingSet() {
        var gpu = GpuHardwareInfo()
        gpu.recommendedVramMB = 5816
        XCTAssertEqual(gpu.vramMB, 5816)
        gpu.totalVramMB = 8192
        XCTAssertEqual(gpu.vramMB, 8192)
        XCTAssertEqual(gpu.recommendedVramMB, 5816)
    }

    func testSmallBarUsesApertureClassInsteadOfTotalVram() {
        var gpu = GpuHardwareInfo()
        gpu.totalVramMB = 10240

        // The RTX 3080 10 GB exposes an 8 GB large BAR1. It is not a
        // traditional 256 MB Small-BAR card.
        gpu.bar1SizeMB = 8192
        XCTAssertEqual(gpu.vramMB, 10240)
        XCTAssertFalse(gpu.isSmallBar)

        gpu.bar1SizeMB = 256
        XCTAssertTrue(gpu.isSmallBar)

        gpu.bar1SizeMB = 512
        XCTAssertFalse(gpu.isSmallBar)

        gpu.bar1SizeMB = nil
        XCTAssertFalse(gpu.isSmallBar)
    }

    func testQuadroLegacyBarTableDoesNotImplyFirmwareState() {
        var gpu = GpuHardwareInfo()
        gpu.name = "Quadro RTX 5000"
        gpu.architecture = GpuArchitecture.detect(from: gpu.name)
        gpu.totalVramMB = 8192
        gpu.recommendedVramMB = 5816
        gpu.bar1 = SystemAccess.readBar1Info { key in
            key == "nvrm-bars" ? "bar1@0x14:0x80000000+0x10000000" : nil
        }
        XCTAssertEqual(gpu.bar1.sizeLabel, "256 MiB")
        XCTAssertNil(gpu.bar1.physicalAddress)
        XCTAssertNil(gpu.bar1.above4G)
        XCTAssertNil(gpu.bar1.hasRebarCapability)
        XCTAssertEqual(gpu.bar1.runtimeState, .unknown)
        XCTAssertNil(gpu.bar1.driverExpansion)
        XCTAssertEqual(gpu.bar1.firmwareState, .unknown)
        XCTAssertTrue(gpu.isSmallBar)
        let presets = DriverPresets.all(for: gpu.architecture, isSmallBar: gpu.isSmallBar)
        XCTAssertEqual(presets[0].values["shared-vram-budget"] ?? nil, "256")

        let report = SystemAccess.buildSanitizedDiagnosticsReport(
            gpu: gpu, smi: SmiSnapshot(), kernel: KernelTelemetry(), kexts: [], binaries: [],
            confText: "", bootArgs: ""
        )
        XCTAssertTrue(report.contains("BAR1 Aperture: 256 MiB"))
        XCTAssertTrue(report.contains("BAR1 CPU physical base: unknown"))
        XCTAssertTrue(report.contains("Above 4G (observed PCI mapping >= 4 GiB): unknown"))
        XCTAssertTrue(report.contains("ReBAR (firmware): unknown"))
        XCTAssertFalse(report.contains("Small-BAR"))
    }

    func testBar1PhysicalAddressPreservesUInt64AndIsIndependentOfRebar() {
        let properties: [String: Any] = [
            "nvrm-bar1-addr": NSNumber(value: UInt64(0xF123_4567_8000_0000)),
            "nvrm-above-4g": "yes", "nvrm-rebar": "none", "nvrm-bar1-mb": 256
        ]
        var gpu = GpuHardwareInfo()
        gpu.bar1 = SystemAccess.readBar1Info { properties[$0] }
        XCTAssertEqual(gpu.bar1.addressLabel, "0xF123456780000000")
        XCTAssertEqual(gpu.bar1.above4G, true)
        XCTAssertEqual(gpu.bar1.runtimeState, .unavailable)
        XCTAssertTrue(gpu.isSmallBar)
        let report = SystemAccess.buildSanitizedDiagnosticsReport(
            gpu: gpu, smi: SmiSnapshot(), kernel: KernelTelemetry(), kexts: [], binaries: [],
            confText: "", bootArgs: ""
        )
        XCTAssertTrue(report.contains("BAR1 CPU physical base: 0xF123456780000000"))
        XCTAssertTrue(report.contains("Above 4G (observed PCI mapping >= 4 GiB): yes"))
    }

    func testInvalidPciPropertiesStayUnknown() {
        for invalid: Any in [0, -1, true, 4096.0, 1.25, "0x100000000", NSNull()] as [Any] {
            let bar = SystemAccess.readBar1Info { _ in invalid }
            XCTAssertNil(bar.physicalAddress)
            XCTAssertNil(bar.addressLabel)
            XCTAssertNil(bar.above4G)
        }
        for value in ["", "1", "off", "YES", " maybe "] {
            let bar = SystemAccess.readBar1Info { $0 == "nvrm-above-4g" ? value : nil }
            XCTAssertNil(bar.above4G)
        }
    }

    func testAbove4GRequiresExplicitDriverEvidence() {
        let addressOnly = SystemAccess.readBar1Info { key in
            switch key {
            case "nvrm-bar1-addr": return UInt64(0x1_0000_0000)
            case "nvrm-bar1-mb": return 8192
            default: return nil
            }
        }
        XCTAssertEqual(addressOnly.addressLabel, "0x100000000")
        XCTAssertNil(addressOnly.above4G)
        let no = SystemAccess.readBar1Info { $0 == "nvrm-above-4g" ? "no" : nil }
        XCTAssertEqual(no.above4G, false)
        XCTAssertNil(no.physicalAddress)
    }

    func testBar1MappingOnlyUsesSelectedPciDevice() {
        let devices: [[String: Any]] = [
            ["nvrm-bar1-addr": UInt64(0x7C00_0000_00), "nvrm-above-4g": "yes"],
            ["nvrm-bar1-addr": UInt64(0x8000_0000), "nvrm-above-4g": "no"],
            ["nvrm-gpu-profile": ["bar1-mb": 512, "bar1-addr": 4096], "IOVA": 4096]
        ]
        func read(_ selected: Int) -> Bar1Info {
            SystemAccess.readBar1Info(pciProperty: { devices[selected][$0] },
                                      legacyProperty: { devices[0][$0] })
        }
        XCTAssertEqual(read(0).addressLabel, "0x7C00000000")
        XCTAssertEqual(read(1).addressLabel, "0x80000000")
        XCTAssertEqual(read(1).above4G, false)
        XCTAssertEqual(read(2).sizeMB, 512)
        XCTAssertNil(read(2).physicalAddress)
        XCTAssertNil(read(2).above4G)
        let missing = SystemAccess.readGpuMemory(registryID: 0)
        XCTAssertNil(missing.bar1.physicalAddress)
        XCTAssertNil(missing.bar1.above4G)
    }

    func testRebarCapabilityAndProfileDoNotImplyFirmwareState() {
        let properties: [String: Any] = [
            "Capability Offsets": ["ResizableBAR": 2992],
            "nvrm-gpu-profile": ["bar1-mb": 8192, "vram-mb": 10240],
            "nvrm-bar1-mb": 0,
            "nvrm-bars": "bar1@0x14:0x80000000+0x10000000"
        ]
        var gpu = GpuHardwareInfo()
        gpu.bar1 = SystemAccess.readBar1Info { properties[$0] }
        XCTAssertEqual(gpu.bar1.sizeLabel, "8 GiB")
        XCTAssertEqual(gpu.bar1.hasRebarCapability, true)
        XCTAssertEqual(gpu.bar1.runtimeState, .active)
        XCTAssertNil(gpu.bar1.driverExpansion)
        XCTAssertEqual(gpu.bar1.firmwareState, .unknown)
        XCTAssertFalse(gpu.isSmallBar)
    }

    func testRebarDriverExpansionAfterSmallFirmwareHandoff() {
        let properties: [String: Any] = [
            "nvrm-rebar": "off", "nvrm-bar1-firmware-mb": 64,
            "nvrm-bar1-mb": 8192, "nvrm-rebar-max-mb": 16384
        ]
        var gpu = GpuHardwareInfo()
        gpu.bar1 = SystemAccess.readBar1Info { properties[$0] }
        XCTAssertEqual(gpu.bar1.runtimeState, .active)
        XCTAssertEqual(gpu.bar1.driverExpansion, "64 MiB → 8 GiB")
        XCTAssertEqual(gpu.bar1.maximumLabel, "16 GiB")
        let report = SystemAccess.buildSanitizedDiagnosticsReport(
            gpu: gpu, smi: SmiSnapshot(), kernel: KernelTelemetry(), kexts: [], binaries: [],
            confText: "", bootArgs: ""
        )
        XCTAssertTrue(report.contains("ReBAR (runtime): active"))
        XCTAssertTrue(report.contains("ReBAR (firmware): off"))
        for initialMB in [8192, 16384] {
            gpu.bar1.firmwareMB = initialMB
            XCTAssertEqual(gpu.bar1.runtimeState, .active)
            XCTAssertNil(gpu.bar1.driverExpansion)
        }
    }

    func testRebarFirmwareStateIsIndependentOfResizedWindow() {
        var properties: [String: Any] = [
            "nvrm-rebar": "off",
            "nvrm-bar1-firmware-mb": 256,
            "nvrm-bar1-mb": 8192,
            "nvrm-rebar-max-mb": 16384,
            "nvrm-gpu-profile": ["bar1-mb": 256]
        ]
        var gpu = GpuHardwareInfo()
        gpu.bar1 = SystemAccess.readBar1Info { properties[$0] }
        XCTAssertEqual(gpu.bar1.firmwareState, .disabled)
        XCTAssertEqual(gpu.bar1.firmwareMB, 256)
        XCTAssertEqual(gpu.bar1.maximumMB, 16384)
        XCTAssertEqual(gpu.bar1SizeMB, 8192)
        XCTAssertFalse(gpu.isSmallBar)

        properties["nvrm-rebar"] = "on"
        properties["nvrm-bar1-firmware-mb"] = 8192
        properties["nvrm-bar1-mb"] = 256
        gpu.bar1 = SystemAccess.readBar1Info { properties[$0] }
        XCTAssertEqual(gpu.bar1.firmwareState, .enabled)
        XCTAssertEqual(gpu.bar1SizeMB, 256)
        XCTAssertEqual(gpu.bar1.runtimeState, .supported)
        XCTAssertNil(gpu.bar1.driverExpansion)
        XCTAssertTrue(gpu.isSmallBar)
    }

    func testRebarAbsentOrInvalidReadingsCannotSupplyLiveSize() {
        let properties: [String: Any] = [
            "nvrm-bar1-mb": -1, "nvrm-gpu-profile": ["bar1-mb": false],
            "nvrm-bars": "bar1@0x14:0+0x0", "nvrm-rebar": "unexpected",
            "nvrm-bar1-firmware-mb": 8192, "nvrm-rebar-max-mb": 16384
        ]
        let invalid = SystemAccess.readBar1Info { properties[$0] }
        XCTAssertNil(invalid.sizeMB)
        XCTAssertEqual(invalid.runtimeState, .supported)
        XCTAssertNil(invalid.driverExpansion)
        XCTAssertEqual(invalid.firmwareState, .unknown)
        XCTAssertEqual(invalid.hasRebarCapability, true)
        let absent = SystemAccess.readBar1Info { $0 == "nvrm-rebar" ? "none" : nil }
        XCTAssertEqual(absent.firmwareState, .unavailable)
        XCTAssertEqual(absent.runtimeState, .unavailable)
        XCTAssertEqual(absent.hasRebarCapability, false)
        XCTAssertNil(absent.sizeMB)
    }

    func testBareBootArgFlagRoundTripForTuringAndSmallBar() throws {
        let base = "keepsyms=1 alcid=11 nvfb=1 nvaccel=1"
        let planOn = try ConfigEngine.buildPlan(
            desiredValues: ["nvrm-noflip": "1", "nvrm-nopm": "1", "nvrm-settle": "10000"],
            currentConfText: "",
            currentBootArgs: base
        )
        XCTAssertEqual(planOn.changes.count, 3)
        XCTAssertTrue(planOn.needsReboot)
        let newArgs = try XCTUnwrap(planOn.newBootArgs)
        XCTAssertTrue(newArgs.split(separator: " ").contains("-nvrmnoflip"))
        XCTAssertFalse(newArgs.contains("-nvrmnoflip="))
        XCTAssertTrue(newArgs.split(separator: " ").contains("-nvrmnopm"))
        XCTAssertFalse(newArgs.contains("-nvrmnopm="))
        XCTAssertEqual(ConfigEngine.bootArgGet(from: newArgs, key: "nvrmsettle"), "10000")

        let readBack = ConfigEngine.readAllValues(confText: "", bootArgs: newArgs)
        XCTAssertEqual(readBack["nvrm-noflip"], "1")
        XCTAssertEqual(readBack["nvrm-nopm"], "1")
        XCTAssertEqual(readBack["nvrm-settle"], "10000")

        // Turning off removes bare token cleanly
        let planOff = try ConfigEngine.buildPlan(
            desiredValues: ["nvrm-noflip": "0", "nvrm-nopm": nil],
            currentConfText: "",
            currentBootArgs: newArgs
        )
        let afterOff = try XCTUnwrap(planOff.newBootArgs)
        XCTAssertFalse(afterOff.contains("-nvrmnoflip"))
        XCTAssertFalse(afterOff.contains("-nvrmnopm"))
        XCTAssertTrue(afterOff.contains("nvrmsettle=10000"))

        // Setting "0" on an already-absent bare flag produces zero phantom changes
        let noopPlan = try ConfigEngine.buildPlan(
            desiredValues: ["nvrm-noflip": "0"],
            currentConfText: "",
            currentBootArgs: base
        )
        XCTAssertTrue(noopPlan.isEmpty)
    }

    func testSmallBarAndGtxPresetsAreSafeAndMutuallyExclusive() {
        for isSmallBar in [false, true] {
            for hasTC in [false, true] {
                for arch in [GpuArchitecture.turing, .ampere, .ada, .blackwell] {
                    let presets = DriverPresets.all(for: arch, isSmallBar: isSmallBar, hasTensorCores: hasTC)
                    XCTAssertEqual(presets.count, 4)
                    if isSmallBar {
                        XCTAssertEqual(presets[0].values["local-map-sysmem"] ?? nil, "1")
                        XCTAssertEqual(presets[0].values["vram-spill"] ?? nil, "1")
                    }
                    if !hasTC {
                        XCTAssertEqual(presets[0].values["nvconv-mma"] ?? nil, "0")
                    }
                    for chosen in presets {
                        var state: [String: String?] = [:]
                        for (k, v) in chosen.values { state[k] = v }
                        let matched = presets.filter { cand in
                            cand.values.allSatisfy { (k, expected) in (state[k] ?? nil) == expected }
                        }
                        XCTAssertEqual(matched.map(\.id), [chosen.id])
                    }
                }
            }
        }
    }

    func testMultiGpuNvconvPowerAndZinkAllowlist() throws {
        XCTAssertEqual(try ConfigEngine.normalize(DriverCatalog.byId["maxpower-mw"]!, rawValue: "250000"), "250000")
        XCTAssertThrowsError(try ConfigEngine.normalize(DriverCatalog.byId["maxpower-mw"]!, rawValue: "900000"))
        XCTAssertEqual(try ConfigEngine.normalize(DriverCatalog.byId["event-wait"]!, rawValue: "0"), "0")
        XCTAssertEqual(try ConfigEngine.normalize(DriverCatalog.byId["nvk-curves"]!, rawValue: "1"), "1")
        XCTAssertEqual(try ConfigEngine.normalize(DriverCatalog.byId["nvk-bar-vram"]!, rawValue: "0"), "0")
        XCTAssertEqual(try ConfigEngine.normalize(DriverCatalog.byId["nvconv-tf32"]!, rawValue: "3"), "3")
        XCTAssertThrowsError(try ConfigEngine.normalize(DriverCatalog.byId["nvconv-tf32"]!, rawValue: "9"))
        XCTAssertTrue(SystemAccess.allowedLiveSysctls.contains("debug.nvaccel_iop_flip"))
        XCTAssertEqual(try ConfigEngine.normalize(DriverCatalog.byId["angle-metal"]!, rawValue: "0"), "0")
        XCTAssertEqual(try ConfigEngine.normalize(DriverCatalog.byId["metal4"]!, rawValue: "0"), "0")
        XCTAssertTrue(SystemAccess.allowedZinkEnvKeys.contains("NVKZINK_ASYNC_PRESENT"))
        XCTAssertTrue(SystemAccess.allowedZinkEnvKeys.contains("NULLMOTH_PRESENT_MAILBOX"))
        XCTAssertTrue(SystemAccess.allowedZinkEnvKeys.contains("NVKZINK_SKIP_FLUSH_EVERY"))
        XCTAssertTrue(SystemAccess.allowedZinkEnvKeys.contains("NVKZINK_NO_ERROR"))
        XCTAssertTrue(SystemAccess.allowedZinkEnvKeys.contains("NVKZINK_OBS_COMPAT"))
        XCTAssertFalse(SystemAccess.allowedZinkEnvKeys.contains("DYLD_INSERT_LIBRARIES"))
        XCTAssertTrue(LiveZinkControls(skipFlushEvery: "1").hasAnyOverride)
    }

    func testIOKitTelemetryFallbackAndGpuDisplayNameFormatting() {
        let iokitDict: [String: Any] = [
            "Temperature(C)": NSNumber(value: 52),
            "Device Utilization %": NSNumber(value: 37),
            "GPU Memory Utilization %": NSNumber(value: 14),
            "GPU Video Engine Utilization %": NSNumber(value: 0),
            "GPU Video Decode Utilization %": NSNumber(value: 8)
        ]
        let iokitSnap = TelemetryParsers.parseIOKitPerformanceStatistics(iokitDict)
        XCTAssertTrue(iokitSnap.available)
        XCTAssertEqual(iokitSnap.source, .iokit)
        XCTAssertEqual(iokitSnap.temperatureC, 52.0)
        XCTAssertEqual(iokitSnap.gpuUtilPct, 37)
        XCTAssertEqual(iokitSnap.memoryUtilPct, 14)
        XCTAssertEqual(iokitSnap.nvencUtilPct, 0)
        XCTAssertEqual(iokitSnap.nvdecUtilPct, 8)

        // RUSD snapshot missing temp/util merges cleanly with IOKit fallback
        var partialRusd = SmiSnapshot()
        partialRusd.available = true
        partialRusd.source = .rusd
        partialRusd.powerW = 45.2
        partialRusd.graphicsClockMHz = 1860
        let merged = partialRusd.merged(withFallback: iokitSnap)
        XCTAssertEqual(merged.source, .rusd)
        XCTAssertEqual(merged.powerW, 45.2)
        XCTAssertEqual(merged.graphicsClockMHz, 1860)
        XCTAssertEqual(merged.temperatureC, 52.0)
        XCTAssertEqual(merged.gpuUtilPct, 37)

        // The calibrated temperature wins over NVAccel's raw one, unless it is out of range
        XCTAssertEqual(TelemetryParsers.parseIOKitPerformanceStatistics(
            ["Temperature(C)": 45, "GPU Temperature(C)": 55]).temperatureC, 55)
        XCTAssertEqual(TelemetryParsers.parseIOKitPerformanceStatistics(
            ["Temperature(C)": 45, "GPU Temperature(C)": 0]).temperatureC, 45)

        // Out-of-range temperature (0 or 999) is ignored
        let bad = TelemetryParsers.parseIOKitPerformanceStatistics(["Temperature(C)": NSNumber(value: 0)])
        XCTAssertFalse(bad.available)
        XCTAssertNil(bad.temperatureC)

        // GPU Display Name Formatting strips (NVMTL over ...) wrapper and extracts NVK chip codename
        let fmt1 = GpuHardwareInfo.formatDisplayName("(NVMTL over NVIDIA GeForce RTX 2060 SUPER (NVK TU106-A))")
        XCTAssertEqual(fmt1.full, "NVIDIA GeForce RTX 2060 SUPER")
        XCTAssertEqual(fmt1.short, "RTX 2060 SUPER")
        XCTAssertEqual(fmt1.chip, "NVK TU106-A")

        let fmt2 = GpuHardwareInfo.formatDisplayName("NVIDIA GeForce RTX 4050 Laptop GPU (NVK AD107-B)")
        XCTAssertEqual(fmt2.full, "NVIDIA GeForce RTX 4050 Laptop GPU")
        XCTAssertEqual(fmt2.short, "RTX 4050 Laptop GPU")
        XCTAssertEqual(fmt2.chip, "NVK AD107-B")

        let fmt3 = GpuHardwareInfo.formatDisplayName("NVIDIA GeForce GTX 1660 Ti")
        XCTAssertEqual(fmt3.full, "NVIDIA GeForce GTX 1660 Ti")
        XCTAssertEqual(fmt3.short, "GTX 1660 Ti")
        XCTAssertNil(fmt3.chip)

        let fmt4 = GpuHardwareInfo.formatDisplayName("NVIDIA GeForce RTX 4050 Laptop GPU (NVMTL over NVIDIA GeForce RTX 4050 Laptop GPU (NVK AD107-B))")
        XCTAssertEqual(fmt4.full, "NVIDIA GeForce RTX 4050 Laptop GPU")
        XCTAssertEqual(fmt4.short, "RTX 4050 Laptop GPU")
        XCTAssertEqual(fmt4.chip, "NVK AD107-B")
    }

    func testParseLiveZinkEnvBatchOutput() {
        let output = """
        NVKZINK_ASYNC_PRESENT=0
        NULLMOTH_PRESENT_MAILBOX=
        NVKZINK_SKIP_FLUSH_EVERY=1
        NVKZINK_GLTHREAD=1
        NVKZINK_NO_ERROR=1
        NVKZINK_PRESENT=native
        NVKZINK_OBS_COMPAT=0
        UNKNOWN_KEY=ignored
        """
        let parsed = SystemAccess.parseLiveZinkEnvOutput(output)
        XCTAssertEqual(parsed.asyncPresent, "0")
        XCTAssertNil(parsed.presentMailbox)
        XCTAssertEqual(parsed.skipFlushEvery, "1")
        XCTAssertEqual(parsed.glthread, "1")
        XCTAssertEqual(parsed.noError, "1")
        XCTAssertEqual(parsed.presentMode, "native")
        XCTAssertEqual(parsed.obsCompat, "0")
        XCTAssertTrue(parsed.hasAnyOverride)

        XCTAssertFalse(SystemAccess.parseLiveZinkEnvOutput("NULLMOTH_PRESENT_MAILBOX=\n").hasAnyOverride)
    }

    func testNullMothGameModeSettingsAndStatusModel() throws {
        let gp = try XCTUnwrap(DriverCatalog.byId["game-priority"])
        let bg = try XCTUnwrap(DriverCatalog.byId["game-lower-bg"])
        XCTAssertEqual(gp.key, "NVMTL_GAME_GPU_PRIORITY")
        XCTAssertEqual(bg.key, "NVMTL_GAME_LOWER_BACKGROUND")
        XCTAssertEqual(try ConfigEngine.normalize(bg, rawValue: "0"), "0")
        XCTAssertEqual(try ConfigEngine.normalize(bg, rawValue: "1"), "1")

        let offPlan = try ConfigEngine.buildPlan(
            desiredValues: ["game-priority": "0", "game-lower-bg": "0"],
            currentConfText: "",
            currentBootArgs: ""
        )
        let offConf = try XCTUnwrap(offPlan.newConfText)
        XCTAssertEqual(ConfigEngine.confGetUserBlock(from: offConf, key: "NVMTL_GAME_GPU_PRIORITY"), "0")
        XCTAssertEqual(ConfigEngine.confGetUserBlock(from: offConf, key: "NVMTL_GAME_LOWER_BACKGROUND"), "0")

        let onPlan = try ConfigEngine.buildPlan(
            desiredValues: ["game-priority": nil, "game-lower-bg": nil],
            currentConfText: offConf,
            currentBootArgs: ""
        )
        let onConf = try XCTUnwrap(onPlan.newConfText)
        XCTAssertNil(ConfigEngine.confGetUserBlock(from: onConf, key: "NVMTL_GAME_GPU_PRIORITY"))
        XCTAssertNil(ConfigEngine.confGetUserBlock(from: onConf, key: "NVMTL_GAME_LOWER_BACKGROUND"))

        var status = NullMothGameModeStatus()
        XCTAssertFalse(status.isAnyServiceRunning)
        status.daemonLoaded = true
        XCTAssertTrue(status.isAnyServiceRunning)
        status.daemonLoaded = false
        status.indicatorLoaded = true
        XCTAssertTrue(status.isAnyServiceRunning)
    }

    func testS3SleepSettingPmsetParserAndStatus() throws {
        let s3Desc = try XCTUnwrap(DriverCatalog.byId["nvrm-s3-fix"])
        XCTAssertEqual(s3Desc.key, "nvrms3fix")
        XCTAssertEqual(s3Desc.storage, .bootArg)
        XCTAssertEqual(try ConfigEngine.normalize(s3Desc, rawValue: "1"), "1")

        let enablePlan = try ConfigEngine.buildPlan(
            desiredValues: ["nvrm-s3-fix": "1"],
            currentConfText: "",
            currentBootArgs: "-v keepsyms=1"
        )
        let enabledArgs = try XCTUnwrap(enablePlan.newBootArgs)
        XCTAssertTrue(enabledArgs.contains("nvrms3fix=1"))

        let disablePlan = try ConfigEngine.buildPlan(
            desiredValues: ["nvrm-s3-fix": nil],
            currentConfText: "",
            currentBootArgs: "-v nvrms3fix=1 keepsyms=1"
        )
        let disabledArgs = try XCTUnwrap(disablePlan.newBootArgs)
        XCTAssertFalse(disabledArgs.contains("nvrms3fix=1"))
        XCTAssertTrue(disabledArgs.contains("keepsyms=1"))

        let samplePmset = """
        System-wide power settings:
        Currently in use:
         standby              0
         Sleep On Power Wake 1
         hibernatemode        0
         powernap             0
         autopoweroff         0
         proximitywake        0
        """
        let parsed = SystemAccess.parsePmsetOutput(samplePmset)
        XCTAssertEqual(parsed["hibernatemode"], 0)
        XCTAssertEqual(parsed["standby"], 0)
        XCTAssertEqual(parsed["autopoweroff"], 0)
        XCTAssertEqual(parsed["powernap"], 0)
        XCTAssertEqual(parsed["proximitywake"], 0)

        let muxStatus = S3SleepStatus(
            hibernatemode: parsed["hibernatemode"],
            standby: parsed["standby"],
            autopoweroff: parsed["autopoweroff"],
            powernap: parsed["powernap"],
            gpuAcpiPath: "IOACPIPlane:/_SB/PC00/PEG1@10000/PEGP@0",
            hasAcpiEdpMux: true,
            hasActiveIGpu: true,
            s3FixBootArgActive: true
        )
        XCTAssertTrue(muxStatus.isPmsetS3Optimized)
        XCTAssertTrue(muxStatus.anyS3FixBootArgActive)
        XCTAssertEqual(muxStatus.profileKind, .laptopMux)

        let dgpuOnly = S3SleepStatus(
            hibernatemode: 3,
            standby: 1,
            gpuAcpiPath: "IOACPIPlane:/_SB/PCI0/GPP0@10000/PEGP@0",
            hasAcpiEdpMux: false,
            hasActiveIGpu: false,
            legacyLoqS3BootArgActive: true
        )
        XCTAssertFalse(dgpuOnly.isPmsetS3Optimized)
        XCTAssertTrue(dgpuOnly.anyS3FixBootArgActive)
        XCTAssertEqual(dgpuOnly.profileKind, .laptopDgpuOnly)

        let desktop = S3SleepStatus(
            gpuAcpiPath: "IOACPIPlane:/_SB/PC00/PEG0@10000/PEGP@0",
            hasAcpiEdpMux: false,
            hasActiveIGpu: true
        )
        XCTAssertEqual(desktop.profileKind, .desktopExternal)
        XCTAssertEqual(S3SleepStatus().profileKind, .unknown)

        let tmpDir = FileManager.default.temporaryDirectory
        let patchedURL = tmpDir.appendingPathComponent("nvrm-patched-\(UUID().uuidString)")
        let legacyURL = tmpDir.appendingPathComponent("nvrm-legacy-\(UUID().uuidString)")
        let stockURL = tmpDir.appendingPathComponent("nvrm-stock-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: patchedURL)
            try? FileManager.default.removeItem(at: legacyURL)
            try? FileManager.default.removeItem(at: stockURL)
        }
        try Data("header\0nvrms3fix=1\0footer".utf8).write(to: patchedURL)
        try Data("header\0nvrmloqs3=1\0footer".utf8).write(to: legacyURL)
        try Data("header\0MXDS\0footer".utf8).write(to: stockURL)
        XCTAssertTrue(SystemAccess.detectNvrmS3PatchBinary(at: patchedURL.path))
        XCTAssertTrue(SystemAccess.detectNvrmS3PatchBinary(at: legacyURL.path))
        XCTAssertFalse(SystemAccess.detectNvrmS3PatchBinary(at: stockURL.path))
    }

    func testS3KextReleaseSelectionAndSha256SumsParsing() throws {
        let json = """
        [
          {
            "tag_name": "v0.5.0-v3.4",
            "draft": true,
            "prerelease": false,
            "assets": [
              {"name": "S3-eDP-Wake-Fix-0.5.0-v3.4.zip", "browser_download_url": "https://github.com/xnpty/S3-eDP-Wake-Fix/releases/download/v0.5.0-v3.4/S3-eDP-Wake-Fix-0.5.0-v3.4.zip"}
            ]
          },
          {
            "tag_name": "v0.4.0-v3.4",
            "draft": false,
            "prerelease": false,
            "assets": [
              {"name": "S3-eDP-Wake-Fix-0.4.0-v3.4.zip", "browser_download_url": "https://github.com/xnpty/S3-eDP-Wake-Fix/releases/download/v0.4.0-v3.4/S3-eDP-Wake-Fix-0.4.0-v3.4.zip"},
              {"name": "S3-eDP-Wake-Fix-0.4.0-v3.4.SHA256SUMS", "browser_download_url": "https://github.com/xnpty/S3-eDP-Wake-Fix/releases/download/v0.4.0-v3.4/S3-eDP-Wake-Fix-0.4.0-v3.4.SHA256SUMS"}
            ]
          },
          {
            "tag_name": "v0.3.0-v3.0.5",
            "draft": false,
            "prerelease": false,
            "assets": [
              {"name": "S3-eDP-Wake-Fix-0.3.0-v3.0.5.zip", "browser_download_url": "https://github.com/xnpty/S3-eDP-Wake-Fix/releases/download/v0.3.0-v3.0.5/S3-eDP-Wake-Fix-0.3.0-v3.0.5.zip"},
              {"name": "SHA256SUMS", "browser_download_url": "https://github.com/xnpty/S3-eDP-Wake-Fix/releases/download/v0.3.0-v3.0.5/SHA256SUMS"}
            ]
          },
          {
            "tag_name": "v0.9.0-v3.9",
            "draft": false,
            "prerelease": false,
            "assets": [
              {"name": "S3-eDP-Wake-Fix-0.9.0-v3.9.zip", "browser_download_url": "http://evil.example.com/kit.zip"}
            ]
          }
        ]
        """
        let data = Data(json.utf8)

        let v34 = try S3KextInstaller.selectReleaseAsset(releasesData: data, driverVersion: "3.4")
        XCTAssertEqual(v34.tagName, "v0.4.0-v3.4")
        XCTAssertEqual(v34.zipName, "S3-eDP-Wake-Fix-0.4.0-v3.4.zip")
        XCTAssertNotNil(v34.sha256SumsURL)

        let v305 = try S3KextInstaller.selectReleaseAsset(releasesData: data, driverVersion: "v3.0.5")
        XCTAssertEqual(v305.tagName, "v0.3.0-v3.0.5")
        XCTAssertNotNil(v305.sha256SumsURL)

        XCTAssertThrowsError(try S3KextInstaller.selectReleaseAsset(releasesData: data, driverVersion: "3.9")) { err in
            XCTAssertEqual(err as? S3KextInstallError, .unsupportedDriverVersion("3.9"))
        }
        XCTAssertThrowsError(try S3KextInstaller.selectReleaseAsset(releasesData: data, driverVersion: "3.40"))

        let sampleFile = FileManager.default.temporaryDirectory.appendingPathComponent("s3-sha-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: sampleFile) }
        try Data("nvcontrol-s3-test-payload".utf8).write(to: sampleFile)
        let actualSha = try S3KextInstaller.computeSHA256(fileURL: sampleFile)
        let sums = "\(actualSha)  S3-eDP-Wake-Fix-0.4.0-v3.4.zip\n"
        XCTAssertEqual(S3KextInstaller.parseSha256Sums(sums, filename: "S3-eDP-Wake-Fix-0.4.0-v3.4.zip"), actualSha)
        XCTAssertNil(S3KextInstaller.parseSha256Sums(sums, filename: "other.zip"))

        let status = S3SleepStatus(installedNvrmVersion: "3.0.4", installedNvrmFbVersion: "3.0.5")
        XCTAssertEqual(status.driverReleaseKey, "3.0.5")
    }

    func testZinkDriverDefaultsFollowTuringAutoAndEnvLines() throws {
        let turingNew = ZinkDriverDefaults(gpuGeneration: "Turing", driverHasTuringAuto: true)
        XCTAssertTrue(turingNew.turingAutoActive)
        XCTAssertEqual(turingNew.effectiveAsyncPresent(nil), "0")
        XCTAssertEqual(turingNew.effectiveSkipFlushEvery(nil), "1")
        XCTAssertEqual(turingNew.effectiveAsyncPresent("1"), "1")
        XCTAssertEqual(turingNew.effectiveSkipFlushEvery("16"), "16")

        let turingOld = ZinkDriverDefaults(gpuGeneration: "Turing", driverHasTuringAuto: false)
        XCTAssertFalse(turingOld.turingAutoActive)
        XCTAssertEqual(turingOld.effectiveAsyncPresent(nil), "1")
        XCTAssertEqual(turingOld.effectiveSkipFlushEvery(nil), "16")

        let ada = ZinkDriverDefaults(gpuGeneration: "Ada", driverHasTuringAuto: true)
        XCTAssertFalse(ada.turingAutoActive)
        XCTAssertEqual(ada.effectiveAsyncPresent(nil), "1")
        XCTAssertEqual(ada.effectiveSkipFlushEvery(nil), "16")

        let tmp = FileManager.default.temporaryDirectory
        let newLib = tmp.appendingPathComponent("cgl-new-\(UUID().uuidString)")
        let oldLib = tmp.appendingPathComponent("cgl-old-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: newLib)
            try? FileManager.default.removeItem(at: oldLib)
        }
        try Data("x\0nvrm-gpu-profile\0generation".utf8).write(to: newLib)
        try Data("x\0NULLMOTH_PRESENT_MAILBOX\0".utf8).write(to: oldLib)
        XCTAssertTrue(SystemAccess.detectCglTuringAuto(at: newLib.path))
        XCTAssertFalse(SystemAccess.detectCglTuringAuto(at: oldLib.path))

        let z = LiveZinkControls(asyncPresent: "0", skipFlushEvery: "1", glthread: "1")
        XCTAssertEqual(z.envLines, ["NVKZINK_ASYNC_PRESENT=0", "NVKZINK_SKIP_FLUSH_EVERY=1", "NVKZINK_GLTHREAD=1"])
        XCTAssertTrue(LiveZinkControls().envLines.isEmpty)
    }

    func testAllBootArgTogglesAddWhenOnAndRemoveCleanlyWhenOff() throws {
        let base = "keepsyms=1 alcid=11 -lilubetaall nvfb=1 nvaccel=1"
        let bootArgToggles = DriverCatalog.all.filter { desc in
            guard case .toggle = desc.kind else { return false }
            return desc.storage == .bootArg || desc.storage == .bootArgFlag
        }
        XCTAssertGreaterThanOrEqual(bootArgToggles.count, 13)

        var enableAll: [String: String?] = [:]
        var disableAllZero: [String: String?] = [:]
        var disableAllNil: [String: String?] = [:]
        for desc in bootArgToggles {
            enableAll.updateValue("1", forKey: desc.id)
            disableAllZero.updateValue("0", forKey: desc.id)
            disableAllNil.updateValue(nil, forKey: desc.id)
        }

        let onPlan = try ConfigEngine.buildPlan(desiredValues: enableAll, currentConfText: "", currentBootArgs: base)
        let onArgs = try XCTUnwrap(onPlan.newBootArgs)
        for desc in bootArgToggles {
            if desc.storage == .bootArgFlag {
                XCTAssertEqual(ConfigEngine.bootArgFlagGet(from: onArgs, key: desc.key), "1", desc.id)
            } else {
                XCTAssertEqual(ConfigEngine.bootArgGet(from: onArgs, key: desc.key), "1", desc.id)
            }
        }

        // Turning off via "0" or nil must completely remove every opt-in boot-arg (no leftover key=0).
        for offMap in [disableAllZero, disableAllNil] {
            let offPlan = try ConfigEngine.buildPlan(desiredValues: offMap, currentConfText: "", currentBootArgs: onArgs)
            let offArgs = try XCTUnwrap(offPlan.newBootArgs)
            XCTAssertEqual(offArgs, base)
        }

        // Legacy nvrmloqs3=1 must read as ON and be cleanly removed when toggled OFF.
        let legacyLine = "\(base) nvrmloqs3=1"
        let legacyVals = ConfigEngine.readAllValues(confText: "", bootArgs: legacyLine)
        XCTAssertEqual(legacyVals["nvrm-s3-fix"], "1")
        let legacyOffPlan = try ConfigEngine.buildPlan(desiredValues: ["nvrm-s3-fix": nil], currentConfText: "", currentBootArgs: legacyLine)
        XCTAssertEqual(legacyOffPlan.newBootArgs, base)
    }

    func testMacOSUISmoothnessStatusComputation() {
        let stock = MacOSUISmoothnessStatus()
        XCTAssertEqual(stock.appliedCount, 0)
        XCTAssertFalse(stock.hasAnyApplied)
        XCTAssertFalse(stock.isFullyOptimized)

        let partial = MacOSUISmoothnessStatus(
            dockAutohideDelay: 0,
            finderDisableAnimations: true,
            automaticWindowAnimations: false
        )
        XCTAssertEqual(partial.appliedCount, 3)
        XCTAssertTrue(partial.hasAnyApplied)
        XCTAssertFalse(partial.isFullyOptimized)

        // Include float32-rounded values matching `defaults write -float`.
        let full = MacOSUISmoothnessStatus(
            dockAutohideDelay: 0.0,
            dockAutohideTimeModifier: Double(Float(0.15)),
            dockExposeDuration: Double(Float(0.12)),
            springboardShowDuration: Double(Float(0.1)),
            springboardHideDuration: Double(Float(0.1)),
            finderDisableAnimations: true,
            automaticWindowAnimations: false,
            windowResizeTime: Double(Float(0.001)),
            qlPanelAnimationDuration: 0.0
        )
        XCTAssertEqual(full.appliedCount, 9)
        XCTAssertTrue(full.hasAnyApplied)
        XCTAssertTrue(full.isFullyOptimized)
    }

    func testS3NativeInstallerMachOUUIDAuxKCPreflightAndScriptV2() throws {
        // 1. Version 2.0 parsing beats 1.6.5
        let v2 = try XCTUnwrap(AppVersion(parsing: "v2.0"))
        let v165 = try XCTUnwrap(AppVersion(parsing: "1.6.5"))
        XCTAssertTrue(v2 > v165)

        // 2. Fallback from 3.4.1 -> v0.4.2-v3.4
        let relJSON = """
        [
          {
            "tag_name": "v0.4.2-v3.4",
            "draft": false,
            "prerelease": false,
            "assets": [
              {"name": "S3-eDP-Wake-Fix-0.4.2-v3.4.zip", "browser_download_url": "https://github.com/xnpty/S3-eDP-Wake-Fix/releases/download/v0.4.2-v3.4/S3-eDP-Wake-Fix-0.4.2-v3.4.zip"},
              {"name": "S3-eDP-Wake-Fix-0.4.2-v3.4.SHA256SUMS", "browser_download_url": "https://github.com/xnpty/S3-eDP-Wake-Fix/releases/download/v0.4.2-v3.4/S3-eDP-Wake-Fix-0.4.2-v3.4.SHA256SUMS"}
            ]
          }
        ]
        """
        let picked = try S3KextInstaller.selectReleaseAsset(releasesData: Data(relJSON.utf8), driverVersion: "3.4.1")
        XCTAssertEqual(picked.tagName, "v0.4.2-v3.4")

        // 3. Synthetic x86_64 Mach-O LC_UUID parsing
        var macho = Data(count: 56)
        func putU32(_ offset: Int, _ val: UInt32) {
            macho[offset] = UInt8(val & 0xff)
            macho[offset + 1] = UInt8((val >> 8) & 0xff)
            macho[offset + 2] = UInt8((val >> 16) & 0xff)
            macho[offset + 3] = UInt8((val >> 24) & 0xff)
        }
        putU32(0, 0xfeedfacf) // MH_MAGIC_64
        putU32(4, 0x01000007) // CPU_TYPE_X86_64
        putU32(16, 1)         // ncmds = 1
        putU32(20, 24)        // sizeofcmds = 24
        putU32(32, 0x1B)      // LC_UUID
        putU32(36, 24)        // cmdsize = 24
        let expectedUUIDBytes: [UInt8] = [
            0x2C, 0xDC, 0x7E, 0xB0, 0x07, 0x39, 0x3C, 0x67,
            0xAE, 0x0B, 0x5E, 0xAC, 0xB7, 0xAB, 0x7F, 0x74
        ]
        macho.replaceSubrange(40..<56, with: expectedUUIDBytes)
        let tmpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("s3-v2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }
        let binURL = tmpRoot.appendingPathComponent("macho")
        try macho.write(to: binURL)
        XCTAssertEqual(try S3KextInstaller.readMachOUUID(at: binURL), "2CDC7EB0-0739-3C67-AE0B-5EACB7AB7F74")

        // 4. AuxKC inventory parsing preserves empty-UUID entries like AppleMobileDevice
        let auxText = """
        Extension Information:
        com.nullmoth.NVRM\t3.4.1\t\(tmpRoot.path)/NVRM.kext\t(11111111-1111-1111-1111-111111111111)
        com.nullmoth.NVRMFB\t3.4.1\t\(tmpRoot.path)/NVRMFB.kext\t(22222222-2222-2222-2222-222222222222)
        com.nullmoth.NVAccel\t3.4.1\t/Library/Extensions/NVAccel.kext\t(33333333-3333-3333-3333-333333333333)
        com.nullmoth.NVRMAGDC\t3.4\t/Library/Extensions/NVRMAGDC.kext\t(44444444-4444-4444-4444-444444444444)
        com.apple.driver.AppleMobileDevice\t4.0\t/Library/Apple/System/Library/Extensions/AppleMobileDevice.kext\t
        """
        let aux = S3KextInstaller.parseAuxKCInventory(auxText)
        XCTAssertEqual(aux.count, 5)
        XCTAssertEqual(aux["com.apple.driver.AppleMobileDevice"]?.uuid, "")
        XCTAssertEqual(aux["com.nullmoth.NVRM"]?.uuid, "11111111-1111-1111-1111-111111111111")

        // 5. kit.json parsing (supports both string and [String] companion UUIDs) + preflight pass across different 3.4 UUIDs
        let kitJSON = """
        {
          "name": "S3-eDP-Wake-Fix",
          "version": "0.4.2-v3.4",
          "kexts": {
            "NVRM": {
              "version": "3.4",
              "stock_uuid": "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA",
              "uuid": "2CDC7EB0-0739-3C67-AE0B-5EACB7AB7F74",
              "binary_sha256": "deadbeef",
              "plist_sha256": "cafebabe"
            },
            "NVRMFB": {
              "version": "3.4",
              "stock_uuid": "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB",
              "uuid": "C6F5A19E-84AB-3FEF-B802-199C43C38D20",
              "binary_sha256": "deadbeef2",
              "plist_sha256": "cafebabe2"
            }
          },
          "companions": {
            "com.nullmoth.NVAccel": ["3.4", ["20319D46-7154-352A-8E6F-2393827EE18C", "231CCBCC-AF80-305A-ABE0-DCF56891FB2D"]],
            "com.nullmoth.NVRMAGDC": ["3.4", "CABCC0C3-4E64-3C29-8A6F-B39CFF5335D2"]
          }
        }
        """
        let manifest = try S3KextInstaller.parseKitJSON(Data(kitJSON.utf8))
        for (name, uid) in [("NVRM", "11111111-1111-1111-1111-111111111111"), ("NVRMFB", "22222222-2222-2222-2222-222222222222")] {
            let b = tmpRoot.appendingPathComponent("\(name).kext/Contents/MacOS", isDirectory: true)
            try FileManager.default.createDirectory(at: b, withIntermediateDirectories: true)
            try Data("bin".utf8).write(to: b.appendingPathComponent(name))
            try Data("plist".utf8).write(to: tmpRoot.appendingPathComponent("\(name).kext/Contents/Info.plist"))
            _ = uid
        }

        let summary = try S3KextInstaller.evaluatePreflight(
            manifest: manifest,
            machine: "x86_64",
            darwinMajor: 25,
            macosDescription: "macOS 26 (25G342), x86_64",
            auxEntries: aux,
            extensionsRoot: tmpRoot,
            readUUID: { url in
                url.lastPathComponent == "NVRM" ? "11111111-1111-1111-1111-111111111111" : "22222222-2222-2222-2222-222222222222"
            },
            computeDigest: { _ in "other" }
        )
        XCTAssertFalse(summary.alreadyPatched)
        XCTAssertEqual(summary.kextsToUpdate, ["NVRM", "NVRMFB"])

        // Incompatible companion branch must fail
        var badAux = aux
        badAux["com.nullmoth.NVAccel"] = S3AuxKCEntry(identifier: "com.nullmoth.NVAccel", version: "3.2", path: "/Library/Extensions/NVAccel.kext", uuid: "3333")
        XCTAssertThrowsError(try S3KextInstaller.evaluatePreflight(
            manifest: manifest,
            machine: "x86_64",
            darwinMajor: 25,
            macosDescription: "macOS 26 (25G342), x86_64",
            auxEntries: badAux,
            extensionsRoot: tmpRoot,
            readUUID: { _ in "11111111-1111-1111-1111-111111111111" },
            computeDigest: { _ in "other" }
        ))

        // 6. Generated shell script passes --allow-missing-kdk, --volume-root /, --kernel, and rollback trap
        let script = S3KextInstaller.generateAtomicInstallScript(
            kitDir: tmpRoot,
            manifest: manifest,
            kextsToUpdate: ["NVRM", "NVRMFB"],
            auxEntries: Array(aux.values),
            newBootArgs: "-v keepsyms=1 nvrms3fix=1",
            hasSystemKernel: true
        )
        XCTAssertTrue(script.contains("'--allow-missing-kdk'"))
        XCTAssertTrue(script.contains("'--volume-root' '/'"))
        XCTAssertTrue(script.contains("'--kernel' '/System/Library/Kernels/kernel'"))
        XCTAssertTrue(script.contains("AppleMobileDevice.kext"))
        XCTAssertTrue(script.contains("trap cleanup EXIT"))
        XCTAssertTrue(script.contains("nvram 'boot-args=-v keepsyms=1 nvrms3fix=1'"))
    }

    func testLocalizedTextFillsAndReordersPlaceholders() {
        let text: LocalizedText = "Daemon \("running") on GPU \(2)"
        XCTAssertEqual(text.key, "Daemon {0} on GPU {1}")
        XCTAssertEqual(text.english, "Daemon running on GPU 2")
        XCTAssertEqual(text.translated(using: [:]), "Daemon running on GPU 2")
        XCTAssertEqual(
            text.translated(using: ["Daemon {0} on GPU {1}": "GPU {1}: {0}", "running": "চলছে"]),
            "GPU 2: চলছে"
        )

        // Placeholder-like text inside a value is left alone.
        let nested: LocalizedText = "\("{1}") and \("b")"
        XCTAssertEqual(nested.english, "{1} and b")
    }

    func testBanglaCoversDriverCatalogAndKeepsPlaceholders() {
        XCTAssertEqual(
            BanglaStrings.table.count,
            BanglaStrings.interface.count + BanglaStrings.settings.count,
            "A key is defined in both Bangla sections"
        )

        func tokens(_ text: String) -> [String] {
            let pattern = /\{\d+\}|%(?:\.\d+)?[dfs%@]/
            return text.matches(of: pattern).map { String($0.output) }
        }
        for (english, bangla) in BanglaStrings.table where english.contains("{") || english.contains("%.") {
            XCTAssertEqual(tokens(english).sorted(), tokens(bangla).sorted(), english)
        }

        for d in DriverCatalog.all {
            var texts = [d.title, d.subtitle]
            if let note = d.archNote { texts.append(note) }
            for text in texts {
                XCTAssertNotNil(BanglaStrings.table[text], "\(d.id): \(text)")
            }
        }
    }
}

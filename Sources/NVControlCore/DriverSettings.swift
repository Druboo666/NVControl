import Foundation

/// Keep the configuration on disk separate from the editable overrides. A missing
/// source is different from a readable file with no overrides.
public struct DriverSettings: Sendable {
    static let dynamicEncodeKey = "NVMTL_NVENC_DYNAMIC_BOOST"
    static let dynamicEncodeMarker = "NVMTL_NVENC_DYNAMIC_BOOST_ABI_V1"
    /// Only a plugin with this string pairs the companion with the Turing encoder on TU104 (RTX 2080).
    static let dynamicEncodeTU104 = "NVMTL_NVENC_DYNAMIC_BOOST_TU104_V1"
    static let dynamicEncodeCompanion = "/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/libnvenc_dynamic_boost.dylib"

    static let metal = "/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver"
    static let nvk = "/Library/GPUBundles/nvmtl/libvulkan_nouveau.dylib"
    private static let kexts = ["NVRM", "NVAccel", "NVRMFB"].map { "/Library/Extensions/\($0).kext/Contents/MacOS/\($0)" }
    private static let zink = "/Library/GPUBundles/nvmtl/zink/libnvk_zink.dylib"

    public let version: String?
    public let metalInstalled: Bool
    private let root: String
    private let fileDates: [Date?]

    private static func modificationDates(root: String) -> [Date?] {
        let paths = [DriverCatalog.confPath, metal, dynamicEncodeCompanion, nvk, zink, SystemAccess.zinkCglBridgePath,
                     SystemAccess.versionPath, SystemAccess.dlssRootPath + "/snippets",
                     SystemAccess.dlssRootPath + "/ngx", NullMothGameModeStatus.daemonPlistPath,
                     NullMothGameModeStatus.indicatorPlistPath] + kexts
        return paths.map { path in
            let attrs = try? FileManager.default.attributesOfItem(atPath: root + path)
            return attrs?[.modificationDate] as? Date
        }
    }

    public func installationChanged() -> Bool {
        fileDates != Self.modificationDates(root: root)
    }

    public let conf: String?
    public let bootArgs: String?
    public let overrides: [String: String]
    public let configured: [String: String]
    public let inherited: [String: String]
    public let supportedIDs: Set<String>
    public let zinkKeys: Set<String>
    public let vtdPolicyKeys: Set<VTDPolicy>
    public let nvkFenceSupported: Bool?
    public let nvkReuseSupported: Bool?
    public static let reservedTail = "NVMTL_WS_RESERVED_TAIL"
    static let vtdAutoMarker = "NVMTL_VTD_AUTO_V1"
    public let reservedTailSupported: Bool
    public let automaticVTDKeys: Set<String>

    /// Only a missing assignment can inherit a driver-supplied selector.
    /// Preserve an explicit empty value, 0, 1, or process name as written.
    public func windowServerValue(_ key: String, in text: String) -> String? {
        if let value = ConfigEngine.confAssignment(from: text, key: key) { return value }
        return automaticVTDKeys.contains(key) ? "applevtd" : nil
    }

    init(conf: String?, bootArgs: String?, keys: Set<String>, gpu: GpuHardwareInfo,
         version: String? = nil, metalInstalled: Bool = false, fileDates: [Date?] = [], root: String = "",
         nvkFenceSupported: Bool? = nil, nvkReuseSupported: Bool? = nil, nvkAppleVTD: Bool = false) {
        self.root = root
        self.version = version
        self.metalInstalled = metalInstalled
        self.nvkFenceSupported = nvkFenceSupported
        self.nvkReuseSupported = nvkReuseSupported
        self.fileDates = fileDates
        self.conf = conf
        self.bootArgs = bootArgs
        vtdPolicyKeys = Set(VTDPolicy.allCases.filter {
            keys.contains($0.rawValue) && keys.contains($0 == .sweep ? "dual-pool-ring" : "applevtd")
        })
        reservedTailSupported = keys.contains(Self.reservedTail) && keys.contains("applevtd")
        var automatic = Set<String>()
        if metalInstalled && keys.contains(Self.vtdAutoMarker) {
            automatic = Set(vtdPolicyKeys.filter { $0 != .sweep }.map(\.rawValue))
            if reservedTailSupported { automatic.insert(Self.reservedTail) }
            if keys.contains(NVKFenceDiagnostics.key), nvkFenceSupported == true && nvkAppleVTD {
                automatic.insert(NVKFenceDiagnostics.key)
            }
        }
        automaticVTDKeys = automatic
        let text = conf ?? ""
        overrides = ConfigEngine.readAllValues(confText: text, bootArgs: bootArgs ?? "")
        var fileValues = overrides
        var defaults: [String: String] = [:]
        var supported: Set<String> = []
        let desktop = metalInstalled ? keys.intersection(DriverCatalog.desktopTroubleshootingKeys) : []
        let policyIDs = Self.editablePolicyIDs(conf: conf, gpu: gpu, metal: vtdPolicyKeys, desktop: desktop, tail: reservedTailSupported,
                                               fence: nvkFenceSupported == true && nvkAppleVTD)
        let canWriteBoost = Self.canOverrideBoost(in: text)
        for d in DriverCatalog.editable {
            if d.storage == .confUserBlock {
                fileValues[d.id] = ConfigEngine.confGetAny(from: text, key: d.key)
                if overrides[d.id] == nil {
                    defaults[d.id] = fileValues[d.id]
                } else {
                    let reset = ConfigEngine.confSetUserBlock(in: text, key: d.key, value: nil)
                    defaults[d.id] = ConfigEngine.confGetAny(from: reset, key: d.key)
                }
            }
            if VTDPolicy(rawValue: d.key) != nil || d.key == NVKFenceDiagnostics.key || d.key == Self.reservedTail ||
                DriverCatalog.desktopTroubleshootingKeys.contains(d.key) {
                if policyIDs.contains(d.id) { supported.insert(d.id) }
                continue
            }
            let boot = d.storage == .bootArg || d.storage == .bootArgFlag
            guard (boot ? bootArgs : conf) != nil, keys.contains(d.key) else { continue }
            switch d.id {
            case "gpu-boost" where !canWriteBoost: continue
            case "nvenc-dynamic-boost":
                let ga102 = gpu.architecture == .ampere && gpu.name.range(of: "(NVK GA102", options: .caseInsensitive) != nil
                let tu104 = gpu.architecture == .turing && gpu.name.range(of: "(NVK TU104", options: .caseInsensitive) != nil
                    && keys.contains(Self.dynamicEncodeTU104)
                guard metalInstalled, ga102 || tu104, gpu.nvrmRegistryID != nil,
                      keys.contains(Self.dynamicEncodeMarker),
                      Self.canOverrideBoost(in: text, key: Self.dynamicEncodeKey) else { continue }
            case "dlss", "dlss-preset", "dlss-rr", "dlss-fg":
                guard gpu.metalDetected, gpu.hasTensorCores, gpu.dlssInstalled else { continue }
                if d.id == "dlss-rr" && !gpu.dlssHasRayReconstruction { continue }
                if d.id == "dlss-fg" && (!gpu.dlssHasFrameGen || ![.ada, .blackwell].contains(gpu.architecture)) { continue }
            case "gdq-dq" where !gpu.architecture.supportsGDQ: continue
            case "nvconv-tf32" where !gpu.hasTensorCores: continue
            default: break
            }
            supported.insert(d.id)
        }
        supportedIDs = supported
        configured = fileValues
        inherited = defaults
        zinkKeys = keys.intersection(SystemAccess.allowedZinkEnvKeys)
    }

    // NVMTL applies the last assignment. A later line outside our block
    // would silently override the value staged by the user.
    static func canOverrideBoost(in text: String, key: String = "NVRM_610_BOOST") -> Bool {
        var inside = false
        var ended = false
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line == DriverCatalog.blockStart {
                guard !inside, !ended else { return false }
                inside = true
            } else if line == DriverCatalog.blockEnd {
                guard inside else { return false }
                inside = false
                ended = true
            } else if ended, let eq = line.firstIndex(of: "="),
                      line[..<eq].trimmingCharacters(in: .whitespaces) == key {
                return false
            }
        }
        return !inside
    }

    private static func editablePolicyIDs(conf: String?, gpu: GpuHardwareInfo,
                                          metal: Set<VTDPolicy>, desktop: Set<String>, tail: Bool, fence: Bool) -> Set<String> {
        guard let conf, gpu.nvrmRegistryID != nil else { return [] }
        var ids = Set(metal.map(\.rawValue)).union(desktop)
        if tail { ids.insert(Self.reservedTail) }
        if fence { ids.insert(NVKFenceDiagnostics.key) }
        // Keep overrides in the installer's own block. Don't offer a write
        // that a later assignment or NVK's first-match fallback would mask.
        let lines = conf.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let markers = lines.filter { $0 == DriverCatalog.blockStart || $0 == DriverCatalog.blockEnd }
        guard markers.isEmpty || markers == [DriverCatalog.blockStart, DriverCatalog.blockEnd] else { return [] }
        let start = lines.firstIndex(of: DriverCatalog.blockStart) ?? lines.endIndex
        let end = lines.firstIndex(of: DriverCatalog.blockEnd) ?? lines.endIndex
        for (index, line) in lines.enumerated() where index < start || index > end {
            guard let separator = line.firstIndex(of: "=") else { continue }
            let key = line[..<separator].trimmingCharacters(in: .whitespaces)
            if index > end || key == NVKFenceDiagnostics.key { ids.remove(key) }
        }
        return ids
    }

    /// Only probe known driver option names. A version number alone does not
    /// distinguish custom builds. Unknown options remain read-only.
    static func recognizedKeys(in data: Data, candidates: Set<String>, standalone: Bool = false) -> Set<String> {
        candidates.filter { key in
            let endings = standalone ? ["\0"] : key == vtdAutoMarker ? ["\0", " service="] : ["\0", "="]
            return endings.contains { end in
                let token = Data((key + end).utf8)
                var start = data.startIndex
                while let found = data.range(of: token, in: start..<data.endIndex) {
                    if found.lowerBound == data.startIndex || data[found.lowerBound - 1] == 0 { return true }
                    start = found.upperBound
                }
                return false
            }
        }
    }

    public static func read(gpu: GpuHardwareInfo) async -> DriverSettings {
        let args = await SystemAccess.readBootArgsIfAvailable()
        return inspect(gpu: gpu, bootArgs: args)
    }

    static func inspect(gpu: GpuHardwareInfo, bootArgs: String?, root: String = "") -> DriverSettings {
        let dates = modificationDates(root: root)
        let conf = try? String(contentsOfFile: root + DriverCatalog.confPath, encoding: .utf8)
        let configKeys = Set(DriverCatalog.all.filter { $0.storage == .confUserBlock || $0.storage == .confTopLevel }.map(\.key))
        let bootKeys = Set(DriverCatalog.all.map(\.key)).subtracting(configKeys)
        var keys: Set<String> = []
        func probe(_ path: String, _ candidates: Set<String>) {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: root + path), options: .mappedIfSafe) else { return }
            keys.formUnion(recognizedKeys(in: data, candidates: candidates.subtracting(keys)))
        }
        let installed = FileManager.default.isReadableFile(atPath: root + metal)
        if installed {
            // Only the Metal plugin can attest to these conditional policies.
            let policyKeys = Set(VTDPolicy.allCases.map(\.rawValue)).union(DriverCatalog.desktopTroubleshootingKeys)
            probe(metal, configKeys.union(policyKeys).union(["nvmultigpu", "applevtd", "dual-pool-ring",
                                                             vtdAutoMarker, reservedTail, NVKFenceDiagnostics.key]))
            let contract: Set<String> = [dynamicEncodeKey, dynamicEncodeMarker]
            if let data = try? Data(contentsOf: URL(fileURLWithPath: root + metal), options: .mappedIfSafe),
               let companion = try? Data(contentsOf: URL(fileURLWithPath: root + dynamicEncodeCompanion), options: .mappedIfSafe),
               recognizedKeys(in: data, candidates: contract, standalone: true) == contract,
               recognizedKeys(in: companion, candidates: [dynamicEncodeMarker], standalone: true).contains(dynamicEncodeMarker) {
                keys.insert(dynamicEncodeMarker)
                keys.formUnion(recognizedKeys(in: data, candidates: [dynamicEncodeTU104], standalone: true))
            }
        }
        let boostKey = "NVRM_610_BOOST"
        var fenceSupported: Bool?
        var reuseSupported: Bool?
        var nvkAppleVTD = false
        if let data = try? Data(contentsOf: URL(fileURLWithPath: root + nvk), options: .mappedIfSafe) {
            // The fence policy belongs to NVK. The Metal plugin cannot attest to its presence.
            let candidates = installed ? configKeys.subtracting(keys) : []
            let found = recognizedKeys(in: data, candidates: candidates.union([NVKFenceDiagnostics.key, "applevtd"]))
            fenceSupported = found.contains(NVKFenceDiagnostics.key)
            nvkAppleVTD = found.contains("applevtd")
            reuseSupported = found.contains(NVKFenceDiagnostics.key) && data.range(of: Data(NVKFenceDiagnostics.reuseMarker.utf8)) != nil
            keys.formUnion(found.intersection(configKeys))
            if candidates.contains(boostKey), !found.contains(boostKey) {
                let boostMarkers: Set<String> = [
                    "NVRM_610_%s", "BOOST", "WindowServer",
                    "nvrm: PERF_BOOST %s\n",
                    "nvrm: PERF_BOOST flags 0x%x INFINITE rc 0x%x\n",
                    "nvrm: PERF_BOOST lease refused (rc 0x%x), not asking again\n"
                ]
                if recognizedKeys(in: data, candidates: boostMarkers, standalone: true) == boostMarkers {
                    keys.insert(boostKey)
                }
            }
        }
        for path in kexts { probe(path, bootKeys) }
        if FileManager.default.isReadableFile(atPath: root + SystemAccess.zinkCglBridgePath) {
            probe(SystemAccess.zinkCglBridgePath, SystemAccess.allowedZinkEnvKeys)
            probe(zink, SystemAccess.allowedZinkEnvKeys)
        }
        return DriverSettings(conf: conf, bootArgs: bootArgs, keys: keys, gpu: gpu,
                              version: SystemAccess.readDriverVersion(at: root + SystemAccess.versionPath),
                              metalInstalled: installed, fileDates: dates, root: root,
                              nvkFenceSupported: fenceSupported, nvkReuseSupported: reuseSupported, nvkAppleVTD: nvkAppleVTD)
    }

    public func permits(_ plan: ApplyPlan) -> Bool {
        guard plan.changes.allSatisfy({ supportedIDs.contains($0.id) }) else { return false }
        guard supportedIDs.contains("nvenc-dynamic-boost"),
              plan.changes.contains(where: { $0.id == "nvenc-dynamic-boost" || $0.id == "gpu-boost" }),
              let resultingConf = plan.newConfText ?? conf,
              ConfigEngine.confGetAny(from: resultingConf, key: Self.dynamicEncodeKey) == "1" else { return true }
        let graphical = ConfigEngine.confGetAny(from: resultingConf, key: "NVRM_610_BOOST")
        return graphical == "0" || graphical == "apps"
    }

    public func stillMatches(_ other: DriverSettings, for plan: ApplyPlan) -> Bool {
        version == other.version && fileDates == other.fileDates && other.permits(plan) && (plan.newConfText == nil || conf == other.conf)
            && (plan.newBootArgs == nil || bootArgs == other.bootArgs)
    }

    public func verifies(_ plan: ApplyPlan) -> Bool {
        guard permits(plan) else { return false }
        return plan.changes.allSatisfy { change in
            guard overrides[change.id] == change.newValue else { return false }
            if change.descriptor.storage == .confUserBlock, let value = change.newValue {
                return configured[change.id] == value
            }
            return true
        }
    }
}

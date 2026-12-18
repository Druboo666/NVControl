import Foundation

public enum ConfigValidationError: Error, LocalizedError, Equatable, Sendable {
    case invalidValue(setting: String, reason: String)
    case unsafeCharacter(setting: String)

    public var errorDescription: String? {
        switch self {
        case let .invalidValue(setting, reason):
            return "\(setting): \(reason)"
        case let .unsafeCharacter(setting):
            return "\(setting): contains disallowed characters"
        }
    }
}

public struct FpsRule: Identifiable, Hashable, Sendable {
    public var id: UUID = UUID()
    public var appName: String
    public var limit: Int

    public init(appName: String, limit: Int) {
        self.appName = appName
        self.limit = limit
    }
}

public struct CardRule: Identifiable, Hashable, Sendable {
    public var id: UUID = UUID()
    public var appName: String
    public var gpuIndex: Int

    public init(appName: String, gpuIndex: Int) {
        self.appName = appName
        self.gpuIndex = gpuIndex
    }
}

public struct PendingChange: Identifiable, Equatable, Sendable {
    public let id: String
    public let descriptor: SettingDescriptor
    public let oldValue: String?
    public let newValue: String?

    public init(descriptor: SettingDescriptor, oldValue: String?, newValue: String?) {
        self.id = descriptor.id
        self.descriptor = descriptor
        self.oldValue = oldValue
        self.newValue = newValue
    }
}

public struct ApplyPlan: Equatable, Sendable {
    public let changes: [PendingChange]
    public let newConfText: String?
    public let newBootArgs: String?
    public let needsReboot: Bool
    public let needsRelogin: Bool

    public var isEmpty: Bool { changes.isEmpty }
}

public enum ConfigEngine {
    private static let safeTokenRegex = try! NSRegularExpression(pattern: "^[A-Za-z0-9._,=*-]{0,160}$")
    private static let keptLineRegex = try! NSRegularExpression(pattern: "^(NVMTL|NVK|NVRM)_[A-Z0-9_]+=[A-Za-z0-9._,=*-]{0,160}$")
    private static let appNameRegex = try! NSRegularExpression(pattern: "^[A-Za-z0-9._*-]{1,64}$")

    public static func isSafeValue(_ value: String) -> Bool {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return safeTokenRegex.firstMatch(in: value, range: range) != nil
    }

    public static func isKeptConfLine(_ line: String) -> Bool {
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        return keptLineRegex.firstMatch(in: line, range: range) != nil
    }

    public static func normalize(_ descriptor: SettingDescriptor, rawValue: String?) throws -> String? {
        guard let raw = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let lower = raw.lowercased()
        if ["default", "auto", "automatic", "unset"].contains(lower) {
            return nil
        }

        switch descriptor.kind {
        case .toggle:
            if ["1", "on", "yes", "true"].contains(lower) { return "1" }
            if ["0", "off", "no", "false"].contains(lower) { return "0" }
            throw ConfigValidationError.invalidValue(setting: descriptor.title, reason: "Expected on, off, or default")

        case let .choice(options):
            if let match = options.first(where: { $0.value.lowercased() == lower || $0.label.lowercased() == lower }) {
                return match.value
            }
            let allowed = options.map(\.value).joined(separator: ", ")
            throw ConfigValidationError.invalidValue(setting: descriptor.title, reason: "Allowed values: \(allowed)")

        case let .integer(minVal, maxVal, _, _):
            guard let n = Int(raw), n >= minVal, n <= maxVal else {
                throw ConfigValidationError.invalidValue(setting: descriptor.title, reason: "Must be between \(minVal) and \(maxVal)")
            }
            return String(n)

        case .fpsMap:
            if let single = Int(raw) {
                guard single == 0 || (single >= 10 && single <= 1000) else {
                    throw ConfigValidationError.invalidValue(setting: descriptor.title, reason: "FPS limit must be 0 or 10–1000")
                }
                return String(single)
            }
            guard isSafeValue(raw) else { throw ConfigValidationError.unsafeCharacter(setting: descriptor.title) }
            let parts = raw.split(separator: ",", omittingEmptySubsequences: false)
            guard !parts.isEmpty else {
                throw ConfigValidationError.invalidValue(setting: descriptor.title, reason: "Empty FPS rule list")
            }
            var normalized: [String] = []
            for part in parts {
                let kv = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard kv.count == 2 else {
                    throw ConfigValidationError.invalidValue(setting: descriptor.title, reason: "Expected App=FPS format")
                }
                let app = String(kv[0]).trimmingCharacters(in: .whitespaces)
                let numStr = String(kv[1]).trimmingCharacters(in: .whitespaces)
                let appRange = NSRange(app.startIndex..<app.endIndex, in: app)
                guard appNameRegex.firstMatch(in: app, range: appRange) != nil,
                      let n = Int(numStr),
                      (n == 0 || (n >= 10 && n <= 1000)) else {
                    throw ConfigValidationError.invalidValue(setting: descriptor.title, reason: "Invalid entry '\(part)'")
                }
                normalized.append("\(app)=\(n)")
            }
            let joined = normalized.joined(separator: ",")
            guard isSafeValue(joined) else { throw ConfigValidationError.unsafeCharacter(setting: descriptor.title) }
            return joined

        case .cardMap:
            if let single = Int(raw) {
                guard single >= 0 && single <= 7 else {
                    throw ConfigValidationError.invalidValue(setting: descriptor.title, reason: "GPU index must be 0–7")
                }
                return String(single)
            }
            guard isSafeValue(raw) else { throw ConfigValidationError.unsafeCharacter(setting: descriptor.title) }
            let parts = raw.split(separator: ",", omittingEmptySubsequences: false)
            var normalized: [String] = []
            for part in parts {
                let kv = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard kv.count == 2 else {
                    throw ConfigValidationError.invalidValue(setting: descriptor.title, reason: "Expected App=Index format")
                }
                let app = String(kv[0]).trimmingCharacters(in: .whitespaces)
                let numStr = String(kv[1]).trimmingCharacters(in: .whitespaces)
                let appRange = NSRange(app.startIndex..<app.endIndex, in: app)
                guard appNameRegex.firstMatch(in: app, range: appRange) != nil,
                      let n = Int(numStr), n >= 0, n <= 7 else {
                    throw ConfigValidationError.invalidValue(setting: descriptor.title, reason: "Invalid entry '\(part)'")
                }
                normalized.append("\(app)=\(n)")
            }
            let joined = normalized.joined(separator: ",")
            guard isSafeValue(joined) else { throw ConfigValidationError.unsafeCharacter(setting: descriptor.title) }
            return joined

        case .csvList:
            let items = raw
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            for item in items {
                let r = NSRange(item.startIndex..<item.endIndex, in: item)
                guard appNameRegex.firstMatch(in: item, range: r) != nil else {
                    throw ConfigValidationError.unsafeCharacter(setting: descriptor.title)
                }
            }
            let joined = items.joined(separator: ",")
            guard isSafeValue(joined) else { throw ConfigValidationError.unsafeCharacter(setting: descriptor.title) }
            return joined.isEmpty ? nil : joined
        }
    }

    // MARK: - Boot-args operations

    public static func bootArgGet(from line: String, key: String) -> String? {
        for token in line.split(whereSeparator: \.isWhitespace) {
            let parts = token.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if String(parts[0]) == key {
                return parts.count == 2 ? String(parts[1]) : ""
            }
        }
        return nil
    }

    public static func bootArgSet(in line: String, key: String, value: String?) -> String {
        var out: [String] = []
        var seen = false
        for tokenSub in line.split(whereSeparator: \.isWhitespace) {
            let token = String(tokenSub)
            let tokenKey = token.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
            if tokenKey == key {
                if let value, !seen {
                    out.append("\(key)=\(value)")
                }
                seen = true
            } else {
                out.append(token)
            }
        }
        if let value, !seen {
            out.append("\(key)=\(value)")
        }
        return out.joined(separator: " ")
    }

    public static func bootArgFlagGet(from line: String, key: String) -> String? {
        for token in line.split(whereSeparator: \.isWhitespace) {
            if String(token) == key {
                return "1"
            }
        }
        return nil
    }

    public static func bootArgFlagSet(in line: String, key: String, enabled: Bool) -> String {
        var out: [String] = []
        var seen = false
        for tokenSub in line.split(whereSeparator: \.isWhitespace) {
            let token = String(tokenSub)
            if token == key {
                if enabled, !seen {
                    out.append(key)
                }
                seen = true
            } else {
                out.append(token)
            }
        }
        if enabled, !seen {
            out.append(key)
        }
        return out.joined(separator: " ")
    }

    // MARK: - nvrm610.conf operations

    public static func confGetUserBlock(from text: String, key: String) -> String? {
        var inside = false
        var value: String?
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line == DriverCatalog.blockStart {
                inside = true
            } else if line == DriverCatalog.blockEnd {
                inside = false
            } else if inside {
                let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == key {
                    value = parts[1].trimmingCharacters(in: .whitespaces)
                }
            }
        }
        return value
    }

    public static func confGetAny(from text: String, key: String) -> String? {
        confAssignment(from: text, key: key)?.trimmingCharacters(in: .whitespaces)
    }

    /// NVMTL preserves spaces immediately after "=" when comparing process names.
    static func confAssignment(from text: String, key: String) -> String? {
        // NVMTL reads the file in order. The last assignment wins.
        var value: String?
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let parts = trimmed.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2, String(parts[0]).trimmingCharacters(in: .whitespaces) == key {
                value = String(parts[1])
            }
        }
        return value
    }

    public static func confSetUserBlock(in text: String, key: String, value: String?) -> String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }

        if let startIdx = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == DriverCatalog.blockStart }),
           let endIdx = lines[startIdx...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == DriverCatalog.blockEnd }) {
            var body = lines[(startIdx + 1)..<endIdx].filter { line in
                line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).first?.trimmingCharacters(in: .whitespaces) != key
            }
            if let value {
                let candidate = "\(key)=\(value)"
                body.append(candidate)
            }
            if body.isEmpty {
                lines.removeSubrange(startIdx...endIdx)
            } else {
                lines.replaceSubrange(startIdx...endIdx, with: [DriverCatalog.blockStart] + body + [DriverCatalog.blockEnd])
            }
        } else if let value {
            if !lines.isEmpty && !(lines.last?.isEmpty ?? true) {
                lines.append("")
            }
            lines.append(DriverCatalog.blockStart)
            lines.append("\(key)=\(value)")
            lines.append(DriverCatalog.blockEnd)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func confSetTopLevel(in text: String, key: String, value: String?) -> String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }

        var insideUserBlock = false
        var replaced = false
        var out: [String] = []

        for line in lines {
            if line == DriverCatalog.blockStart { insideUserBlock = true }
            else if line == DriverCatalog.blockEnd { insideUserBlock = false }

            if !insideUserBlock {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if !trimmed.hasPrefix("#") {
                    let parts = trimmed.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                    if parts.count == 2, String(parts[0]).trimmingCharacters(in: .whitespaces) == key {
                        if !replaced {
                            out.append("\(key)=\(value ?? "")")
                            replaced = true
                        }
                        continue
                    }
                }
            }
            out.append(line)
        }

        if !replaced, let value {
            if let startIdx = out.firstIndex(of: DriverCatalog.blockStart) {
                out.insert("\(key)=\(value)", at: startIdx)
            } else {
                out.append("\(key)=\(value)")
            }
        }
        return out.joined(separator: "\n") + "\n"
    }

    // MARK: - Snapshot & Plan

    public static func readAllValues(confText: String, bootArgs: String) -> [String: String] {
        var map: [String: String] = [:]
        for desc in DriverCatalog.editable {
            let value: String?
            switch desc.storage {
            case .bootArg:
                if desc.id == "nvrm-s3-fix" {
                    let primary = bootArgGet(from: bootArgs, key: desc.key)
                    let legacy = bootArgGet(from: bootArgs, key: "nvrmloqs3")
                    let raw = primary ?? legacy
                    value = (raw == "1") ? "1" : (raw != nil ? raw : nil)
                } else {
                    value = bootArgGet(from: bootArgs, key: desc.key)
                }
            case .bootArgFlag:
                value = bootArgFlagGet(from: bootArgs, key: desc.key)
            case .confUserBlock:
                value = confGetUserBlock(from: confText, key: desc.key)
            case .confTopLevel:
                value = confGetAny(from: confText, key: desc.key)
            }
            if let value, !value.isEmpty || DriverCatalog.vtdGroup.contains(where: { $0.id == desc.id }) ||
                DriverCatalog.stutterControls.contains(where: { $0.id == desc.id }) {
                map[desc.id] = value
            }
        }
        return map
    }

    public static func buildPlan(
        desiredValues: [String: String?],
        currentConfText: String,
        currentBootArgs: String
    ) throws -> ApplyPlan {
        let currentValues = readAllValues(confText: currentConfText, bootArgs: currentBootArgs)
        var changes: [PendingChange] = []
        var nextConf = currentConfText
        var nextBootArgs = currentBootArgs
        var confDirty = false
        var bootArgsDirty = false
        var needsReboot = false
        var needsRelogin = false

        for desc in DriverCatalog.editable {
            guard desiredValues.keys.contains(desc.id) else { continue }
            let rawDesired = desiredValues[desc.id] ?? nil
            if rawDesired == currentValues[desc.id] { continue }
            var normalized = try normalize(desc, rawValue: rawDesired)
            if desc.storage == .bootArgFlag, normalized == "0" {
                normalized = nil
            }
            if desc.storage == .bootArg, case .toggle = desc.kind, normalized == "0" {
                normalized = nil
            }
            let oldVal = currentValues[desc.id]
            if normalized == oldVal { continue }

            changes.append(PendingChange(descriptor: desc, oldValue: oldVal, newValue: normalized))
            switch desc.storage {
            case .bootArg:
                nextBootArgs = bootArgSet(in: nextBootArgs, key: desc.key, value: normalized)
                if desc.id == "nvrm-s3-fix" {
                    nextBootArgs = bootArgSet(in: nextBootArgs, key: "nvrmloqs3", value: nil)
                }
                bootArgsDirty = true
            case .bootArgFlag:
                nextBootArgs = bootArgFlagSet(in: nextBootArgs, key: desc.key, enabled: normalized == "1")
                bootArgsDirty = true
            case .confUserBlock:
                if let normalized {
                    let line = "\(desc.key)=\(normalized)"
                    guard isKeptConfLine(line) else {
                        throw ConfigValidationError.unsafeCharacter(setting: desc.title)
                    }
                }
                nextConf = confSetUserBlock(in: nextConf, key: desc.key, value: normalized)
                confDirty = true
            case .confTopLevel:
                if let normalized, !isSafeValue(normalized) {
                    throw ConfigValidationError.unsafeCharacter(setting: desc.title)
                }
                nextConf = confSetTopLevel(in: nextConf, key: desc.key, value: normalized)
                confDirty = true
            }
            if desc.effect == .reboot { needsReboot = true }
            if desc.effect == .relogin { needsRelogin = true }
        }

        return ApplyPlan(
            changes: changes,
            newConfText: confDirty ? nextConf : nil,
            newBootArgs: bootArgsDirty ? nextBootArgs : nil,
            needsReboot: needsReboot,
            needsRelogin: needsRelogin
        )
    }

    // MARK: - Helpers for Per-App Program Settings

    public static func parseFpsRules(_ raw: String?) -> (globalLimit: Int, appRules: [FpsRule]) {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return (0, [])
        }
        if let single = Int(raw) {
            return (single, [])
        }
        var globalLimit = 0
        var rules: [FpsRule] = []
        for part in raw.split(separator: ",") {
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2, let fps = Int(kv[1].trimmingCharacters(in: .whitespaces)) else { continue }
            let name = String(kv[0]).trimmingCharacters(in: .whitespaces)
            if name == "*" {
                globalLimit = fps
            } else if !name.isEmpty {
                rules.append(FpsRule(appName: name, limit: fps))
            }
        }
        return (globalLimit, rules)
    }

    public static func encodeFpsRules(globalLimit: Int, appRules: [FpsRule]) -> String? {
        let validRules = appRules.filter { !$0.appName.trimmingCharacters(in: .whitespaces).isEmpty }
        if validRules.isEmpty {
            return globalLimit > 0 ? String(globalLimit) : nil
        }
        var parts = validRules.map { "\($0.appName.trimmingCharacters(in: .whitespaces))=\($0.limit)" }
        parts.append("*=\(globalLimit)")
        return parts.joined(separator: ",")
    }

    public static func parseCardRules(_ raw: String?) -> (globalCard: Int?, appRules: [CardRule]) {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return (nil, [])
        }
        if let single = Int(raw) {
            return (single, [])
        }
        var globalCard: Int?
        var rules: [CardRule] = []
        for part in raw.split(separator: ",") {
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2, let idx = Int(kv[1].trimmingCharacters(in: .whitespaces)) else { continue }
            let name = String(kv[0]).trimmingCharacters(in: .whitespaces)
            if name == "*" {
                globalCard = idx
            } else if !name.isEmpty {
                rules.append(CardRule(appName: name, gpuIndex: idx))
            }
        }
        return (globalCard, rules)
    }

    public static func encodeCardRules(globalCard: Int?, appRules: [CardRule]) -> String? {
        let validRules = appRules.filter { !$0.appName.trimmingCharacters(in: .whitespaces).isEmpty }
        if validRules.isEmpty {
            return globalCard.map(String.init)
        }
        var parts = validRules.map { "\($0.appName.trimmingCharacters(in: .whitespaces))=\($0.gpuIndex)" }
        parts.append("*=\(globalCard ?? 0)")
        return parts.joined(separator: ",")
    }

    // MARK: - Shareable JSON Profile Export / Import

    public struct SavedProfile: Codable, Equatable, Sendable {
        public let schemaVersion: Int
        public let exportedAt: String
        public let gpuName: String
        public let settings: [String: String]

        public init(schemaVersion: Int = 1, exportedAt: String, gpuName: String, settings: [String: String]) {
            self.schemaVersion = schemaVersion
            self.exportedAt = exportedAt
            self.gpuName = gpuName
            self.settings = settings
        }
    }

    public static func exportProfileJSON(values: [String: String?], gpuName: String) throws -> Data {
        var clean: [String: String] = [:]
        for desc in DriverCatalog.all {
            if let raw = values[desc.id] ?? nil,
               let normalized = try normalize(desc, rawValue: raw) {
                clean[desc.id] = normalized
            }
        }
        let profile = SavedProfile(
            exportedAt: ISO8601DateFormatter().string(from: Date()),
            gpuName: gpuName,
            settings: clean
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(profile)
    }

    public static func importProfileJSON(_ data: Data) throws -> [String: String?] {
        let profile = try JSONDecoder().decode(SavedProfile.self, from: data)
        var result: [String: String?] = [:]
        for desc in DriverCatalog.all {
            if let raw = profile.settings[desc.id] {
                result[desc.id] = try normalize(desc, rawValue: raw)
            } else {
                result[desc.id] = nil
            }
        }
        return result
    }
}

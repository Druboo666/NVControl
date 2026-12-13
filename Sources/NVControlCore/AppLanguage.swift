public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case en = "en"
    case vi = "vi"
    case bn = "bn"
    case ru = "ru"
    case zh = "zh"

    public static func resolve(_ code: String?, fallback: AppLanguage = .en) -> AppLanguage {
        code.flatMap(AppLanguage.init(rawValue:)) ?? fallback
    }

    public var id: String { rawValue }
    public var shortLabel: String { rawValue.uppercased() }
    public var displayName: String {
        switch self {
        case .vi: return "Tiếng Việt"
        case .en: return "English"
        case .bn: return "বাংলা"
        case .ru: return "Русский"
        case .zh: return "简体中文"
        }
    }
}

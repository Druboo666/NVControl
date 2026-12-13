import Foundation

/// Match words in any order across a setting's label, description and driver key.
public struct SettingsSearch: Sendable {
    private let words: [String]

    public init(_ query: String) {
        words = Self.fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    public var isEmpty: Bool { words.isEmpty }

    public func matches(_ text: String) -> Bool {
        guard !isEmpty else { return true }
        let folded = Self.fold(text)
        return words.allSatisfy { folded.contains($0) }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "vi"))
            .replacingOccurrences(of: "đ", with: "d")
    }
}

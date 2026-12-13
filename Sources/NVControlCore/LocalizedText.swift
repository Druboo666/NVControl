import Foundation

/// English UI text that keeps its interpolated values separate from the sentence, so a
/// translation table can be keyed by the English source.
///
/// `"Update v\(version) is available"` has the key `"Update v{0} is available"`. A translation
/// uses the same `{0}`, `{1}`… placeholders and may put them in any order.
public struct LocalizedText: ExpressibleByStringInterpolation, Sendable {
    public let key: String
    public let arguments: [String]

    public init(_ text: String) {
        key = text
        arguments = []
    }

    public init(stringLiteral value: String) {
        self.init(value)
    }

    public init(stringInterpolation: StringInterpolation) {
        key = stringInterpolation.key
        arguments = stringInterpolation.arguments
    }

    public struct StringInterpolation: StringInterpolationProtocol {
        var key = ""
        var arguments: [String] = []

        public init(literalCapacity: Int, interpolationCount: Int) {
            key.reserveCapacity(literalCapacity + interpolationCount * 3)
            arguments.reserveCapacity(interpolationCount)
        }

        public mutating func appendLiteral(_ literal: String) {
            key += literal
        }

        public mutating func appendInterpolation<T>(_ value: T) {
            key += "{\(arguments.count)}"
            arguments.append(String(describing: value))
        }
    }

    public var english: String {
        Self.fill(key, with: arguments)
    }

    /// Looks the sentence up in `table`, falling back to English when it has no entry.
    /// Interpolated words that have their own entry (such as "running") are translated too.
    public func translated(using table: [String: String]) -> String {
        guard let template = table[key] else { return english }
        return Self.fill(template, with: arguments.map { table[$0] ?? $0 })
    }

    private static func fill(_ template: String, with arguments: [String]) -> String {
        guard !arguments.isEmpty else { return template }
        var result = ""
        var rest = template[...]
        while let open = rest.firstIndex(of: "{") {
            result += rest[..<open]
            let afterOpen = rest.index(after: open)
            if let close = rest[afterOpen...].firstIndex(of: "}"),
               let index = Int(rest[afterOpen..<close]),
               arguments.indices.contains(index) {
                result += arguments[index]
                rest = rest[rest.index(after: close)...]
            } else {
                result.append("{")
                rest = rest[afterOpen...]
            }
        }
        return result + rest
    }
}

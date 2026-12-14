import CHarperBridge
import Foundation

public enum HarperDialect: UInt32, Sendable { case american = 0, british, canadian, australian, indian }

public struct HarperSuggestion: Equatable, Sendable {
    public enum Kind: Sendable { case replace, insertAfter, remove }
    public let kind: Kind
    public let text: String
}

public struct HarperFinding: Equatable, Sendable {
    /// UTF-16 offsets into the linted text, usable directly as an `NSRange`.
    public let start: Int
    public let end: Int
    /// Harper's lint kind key, for example "Spelling" or "Agreement".
    public let kind: String
    public let message: String
    public let rule: String
    public let suggestions: [HarperSuggestion]
    public var nsRange: NSRange { NSRange(location: start, length: end - start) }
}

/// Thin wrapper over `harper_bridge.h`. Not thread-safe per instance: keep it inside one actor or queue.
public final class HarperChecker: @unchecked Sendable {
    private let handle: OpaquePointer

    /// Builds the dictionary and rule set (about 200 ms and 90 MB). Returns nil if the bridge fails.
    public init?(dialect: HarperDialect = .american, disabledRules: [String] = [], extraWords: [String] = []) {
        let made = Self.withCStrings(disabledRules) { disabled in
            Self.withCStrings(extraWords) { extra in
                hb_checker_new(dialect.rawValue, disabled, disabledRules.count, extra, extraWords.count)
            }
        }
        guard let made else { return nil }
        handle = made
    }

    deinit { hb_checker_free(handle) }

    public func lint(_ text: String) -> [HarperFinding] {
        var text = text
        guard let result = text.withUTF8({ buffer in hb_lint(handle, buffer.baseAddress, buffer.count) }) else { return [] }
        defer { hb_result_free(result) }
        let count = hb_result_count(result)
        guard count > 0, let base = hb_result_findings(result) else { return [] }
        return (0..<count).map { index in
            let finding = base[index]
            let suggestions = (0..<finding.suggestion_count).map { position -> HarperSuggestion in
                let suggestion = finding.suggestions[position]
                let kind: HarperSuggestion.Kind = suggestion.kind == 0 ? .replace : (suggestion.kind == 1 ? .insertAfter : .remove)
                return HarperSuggestion(kind: kind, text: String(cString: suggestion.text))
            }
            return HarperFinding(start: Int(finding.start), end: Int(finding.end), kind: String(cString: finding.kind),
                                 message: String(cString: finding.message), rule: String(cString: finding.rule), suggestions: suggestions)
        }
    }

    private static func withCStrings<R>(_ strings: [String], _ body: (UnsafePointer<UnsafePointer<CChar>?>?) -> R) -> R {
        var pointers: [UnsafePointer<CChar>?] = strings.map { UnsafePointer(strdup($0)) }
        defer { pointers.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
        return pointers.withUnsafeBufferPointer { body($0.baseAddress) }
    }
}

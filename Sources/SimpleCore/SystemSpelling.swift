import Foundation
#if canImport(UIKit)
import UIKit

/// Spelling through `UITextChecker`, which is main-actor only. The text is checked in small slices with a yield
/// between them, so a long message never holds the main thread (and the keyboard's keys) for more than a few ms.
@MainActor
public enum SystemSpelling {
    /// Characters per slice; one slice takes well under a frame.
    public static let sliceLength = 300

    private static let checker = UITextChecker()

    /// The `UITextChecker` language for a code like "en" or "es", preferring the user's region.
    public static func checkerLanguage(for code: String) -> String? {
        let available = UITextChecker.availableLanguages
        for preferred in Locale.preferredLanguages.map({ $0.replacingOccurrences(of: "-", with: "_") })
        where preferred.hasPrefix(code) {
            if let exact = available.first(where: { $0 == preferred }) { return exact }
        }
        return available.first(where: { $0 == code }) ?? available.first(where: { $0.hasPrefix(code + "_") })
    }

    /// Misspelled words in `text`, or nil when the checker has no dictionary for `languageCode`.
    /// `ignoring` holds lowercase words to accept (chat shorthand).
    public static func check(_ text: String, languageCode: String, ignoring: Set<String> = []) async -> [ReviewIssue]? {
        guard let language = checkerLanguage(for: languageCode) else { return nil }
        let ns = text as NSString
        var issues: [ReviewIssue] = []
        var sliceStart = 0
        while sliceStart < ns.length {
            if Task.isCancelled { return issues }
            var sliceEnd = min(ns.length, sliceStart + sliceLength)
            // End the slice on whitespace so no word is cut in two.
            while sliceEnd < ns.length, !isBoundary(ns.character(at: sliceEnd)) { sliceEnd += 1 }
            let slice = NSRange(location: sliceStart, length: sliceEnd - sliceStart)
            var offset = slice.location
            while offset < NSMaxRange(slice) {
                let range = checker.rangeOfMisspelledWord(in: text, range: NSRange(location: offset, length: NSMaxRange(slice) - offset), startingAt: offset, wrap: false, language: language)
                guard range.location != NSNotFound, range.length > 0 else { break }
                offset = NSMaxRange(range)
                let word = ns.substring(with: range)
                if shouldSkip(word, ignoring: ignoring) { continue }
                let found = SpellingChoice.cleaned(Array((checker.guesses(forWordRange: range, in: text, language: language) ?? []).prefix(4)), for: word)
                // The common-word list is English; other languages keep the checker's order.
                let undoubled = SpellingChoice.preferringUndoubled(found, for: word)
                let guesses = languageCode == "en" ? SpellingChoice.rerank(undoubled, for: word) : undoubled
                issues.append(ReviewIssue(kind: .spelling, source: .systemSpelling, range: range, original: word, replacement: guesses.first,
                                          message: "“\(word)” may be misspelled.", alternatives: SpellingChoice.alternatives(guesses, for: word, besides: guesses.first)))
            }
            sliceStart = sliceEnd
            await Task.yield()
        }
        return issues
    }

    private static func isBoundary(_ unit: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    private static func shouldSkip(_ word: String, ignoring: Set<String>) -> Bool {
        if ignoring.contains(word.lowercased()) { return true }
        if word.contains(where: \.isNumber) || word.contains("@") || word.contains("/") || word.contains("_") { return true }
        let letters = word.filter(\.isLetter)
        return letters.count >= 2 && letters.count <= 6 && letters.allSatisfy(\.isUppercase)
    }
}
#else
public enum SystemSpelling {
    @MainActor
    public static func check(_ text: String, languageCode: String, ignoring: Set<String> = []) async -> [ReviewIssue]? { nil }
}
#endif

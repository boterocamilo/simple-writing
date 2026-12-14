import Foundation
import NaturalLanguage

/// Keeps a message's language steady while the user types, without trapping a short message
/// in the wrong language.
///
/// The S6 proposal (keep under 25 chars, switch only from 40) failed on real chat: a Spanish
/// message locked onto English from its first letters and, being short, never switched
/// (device report, 2026-12-14). The rules now:
/// - Under 8 characters nothing is committed; a confident guess is used for that check only.
/// - From 8 characters, a guess of at least 0.5 commits the first language.
/// - Switching needs two agreeing checks in a row, or one confident (0.9) check of 40 or more.
/// - Only whole words are read: the word being typed is left out.
/// - The user can pin the language for the message (`pin`); `reset` starts a new message.
///
/// Guesses are ranked, not hinted: `NLLanguageRecognizer` hints act as a filter (hinting English
/// turns Danish and French into English), so the recognizer runs unhinted and its hypotheses are
/// weighted afterwards: the user's languages ×4, widely used ones ×2, and languages the device can
/// check ×2 (a dictionary exists). That settles near-ties such as Spanish with typos read as
/// Catalan, which the iPhone has no dictionary for.
public struct LanguageHysteresis: Sendable {
    public struct Detection: Equatable, Sendable {
        public var language: String
        public var confidence: Double
        /// Other candidates, best first, as (language, probability).
        public var alternatives: [(String, Double)]
        public init(language: String, confidence: Double, alternatives: [(String, Double)] = []) {
            self.language = language; self.confidence = confidence; self.alternatives = alternatives
        }
        public static func == (lhs: Detection, rhs: Detection) -> Bool {
            lhs.language == rhs.language && lhs.confidence == rhs.confidence
        }
    }

    public static let commitLength = 8
    public static let longLength = 40
    public static let acceptAt = 0.5
    public static let switchAt = 0.9
    /// Widely used languages: a near-tie with a rarer neighbour goes their way.
    public static let common: Set<String> = ["en", "es", "fr", "de", "pt", "it", "ru", "ja", "zh", "nl", "pl", "tr", "ar", "ko"]

    public private(set) var current: String?
    /// Chosen by the user for this message; wins over detection until `reset`.
    public private(set) var pinned: String?
    /// The latest ranked candidates, best first, for a language menu.
    public private(set) var lastCandidates: [String] = []
    private var pending: String?
    public private(set) var userLanguages: [String]
    /// The language when nothing is detected and none is committed. Nil: the user's first language.
    /// The Mac sets "en", Harper's language, so digits or a link never switch Harper off.
    public var fallbackLanguage: String?
    /// Languages something can check on this device (a spelling dictionary, Harper).
    public private(set) var checkableLanguages: Set<String> = []

    public init(current: String? = nil, userLanguages: [String] = LanguageHysteresis.systemLanguages()) {
        self.current = current
        self.userLanguages = userLanguages
    }

    /// Language codes without a region ("en", "es"), in the user's preference order.
    public static func systemLanguages() -> [String] {
        Locale.preferredLanguages.map(baseCode)
    }

    /// "en-US" → "en"; "zh-Hans" stays as is.
    public static func baseCode(_ identifier: String) -> String {
        if identifier.lowercased().hasPrefix("zh") { return identifier.contains("Hant") ? "zh-Hant" : "zh-Hans" }
        return String(identifier.prefix { $0 != "-" && $0 != "_" }).lowercased()
    }

    public mutating func setUserLanguages(_ languages: [String]) {
        var seen = Set<String>()
        userLanguages = languages.map(Self.baseCode).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    public mutating func setCheckableLanguages(_ languages: [String]) {
        checkableLanguages = Set(languages.map(Self.baseCode))
    }

    /// The user chose the language for this message; `nil` goes back to detecting.
    public mutating func pin(_ language: String?) {
        pinned = language
        if let language { current = language; pending = nil }
    }

    /// A new message: forget the language, the pin and any pending switch.
    public mutating func reset() {
        current = nil; pinned = nil; pending = nil; lastCandidates = []
    }

    /// Detects with `NLLanguageRecognizer`, ranks the guesses, and applies the rules. Only whole
    /// words count: half a word swings the guess ("…mi queri" reads as Catalan 0.8).
    public mutating func update(with text: String) -> String {
        let settled = Self.settledText(text)
        let detection = Self.detect(settled).map { Self.rank($0, userLanguages: userLanguages, checkable: checkableLanguages) }
        if let detection { lastCandidates = [detection.language] + detection.alternatives.map(\.0) }
        return update(length: settled.count, detection: detection)
    }

    /// `text` without the word still being typed, unless that word is all there is.
    public static func settledText(_ text: String) -> String {
        guard let last = text.last, !last.isWhitespace, !last.isPunctuation,
              let cut = text.lastIndex(where: \.isWhitespace) else { return text }
        return String(text[...cut])
    }

    /// The pure part, testable without the recogniser. `detection` is nil when no detection was made.
    public mutating func update(length: Int, detection: Detection?) -> String {
        if let pinned { return pinned }
        let fallback = current ?? fallbackLanguage ?? userLanguages.first ?? "en"
        guard let detection, detection.language != "und" else { return fallback }
        let language = detection.language
        if length < Self.commitLength {
            return current ?? (detection.confidence >= Self.acceptAt ? language : fallback)
        }
        guard detection.confidence >= Self.acceptAt else { return fallback }
        guard let existing = current else {
            current = language
            return language
        }
        if language == existing { pending = nil; return existing }
        if detection.confidence >= Self.switchAt, length >= Self.longLength {
            current = language; pending = nil
        } else if pending == language {
            current = language; pending = nil
        } else {
            pending = language
        }
        return current ?? existing
    }

    /// Re-weights the recognizer's guesses: the user's languages ×4, widely used ones ×2. The
    /// confidence becomes the winner's share of the weighted total.
    public static func rank(_ detection: Detection, userLanguages: [String], checkable: Set<String> = []) -> Detection {
        let all = [(detection.language, detection.confidence)] + detection.alternatives
        func weight(_ code: String) -> Double {
            let base: Double = userLanguages.contains(code) ? 4 : (common.contains(code) ? 2 : 1)
            return checkable.contains(code) ? base * 2 : base
        }
        let scored = all.filter { $0.1 >= 0.1 || $0.0 == detection.language }
            .map { ($0.0, $0.1 * weight($0.0)) }
            .sorted { $0.1 > $1.1 }
        let total = scored.reduce(0) { $0 + $1.1 }
        guard let best = scored.first, total > 0 else { return detection }
        return Detection(language: best.0, confidence: best.1 / total,
                         alternatives: scored.dropFirst().map { ($0.0, $0.1 / total) })
    }

    /// The language's name for display, such as "Spanish" or "español", capitalised for a label.
    /// `nil` for "und" or a code the locale can't name.
    public static func displayName(of code: String, locale: Locale = .current) -> String? {
        guard code != "und", !code.isEmpty, let name = locale.localizedString(forLanguageCode: code), name != code else { return nil }
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }

    public static func detect(_ text: String) -> Detection? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 4).sorted { $0.value > $1.value }
        guard let best = hypotheses.first else { return nil }
        return Detection(language: baseCode(best.key.rawValue), confidence: best.value,
                         alternatives: hypotheses.dropFirst().map { (baseCode($0.key.rawValue), $0.value) })
    }
}

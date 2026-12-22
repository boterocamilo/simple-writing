#if canImport(AppKit)
import AppKit
public typealias PlatformColor = NSColor
#else
import UIKit
public typealias PlatformColor = UIColor
#endif

public enum WritingTone: String, CaseIterable, Sendable {
    case professional = "Professional"
    case friendly = "Friendly"
    case confident = "Confident"
    case concise = "Concise"

    public var instruction: String {
        switch self {
        case .professional: "polished, courteous and professional"
        case .friendly: "warm, friendly and approachable"
        case .confident: "confident and direct, without hedging words like \"I think\" or \"just\""
        case .concise: "as concise as possible, removing filler while keeping every key point"
        }
    }
}

public extension PlatformColor {
    /// Simple's accent, deep orange #C93400, as a fill: white text on it is 5.3:1. There is no
    /// purple in the palette.
    static let simpleAccent = PlatformColor(red: 0.788, green: 0.204, blue: 0, alpha: 1)

    /// The accent as text and tint on plain backgrounds, readable in both modes (WCAG AA, 4.5:1):
    /// a deeper #B02E00 in light mode (6.5:1 on white, 5.1:1 on light grey bars) and a lighter
    /// #FF8A5C in dark mode (7.3:1 on black, 4.9:1 on dark grey buttons). #C93400 itself is only
    /// 3.3:1 on dark backgrounds (accessibility audit, 2026-12-14).
    static let simpleAccentText: PlatformColor = {
        let light = PlatformColor(red: 0.690, green: 0.180, blue: 0, alpha: 1)
        let dark = PlatformColor(red: 1.0, green: 0.541, blue: 0.361, alpha: 1)
        #if canImport(AppKit)
        return NSColor(name: "simpleAccentText") { appearance in
            appearance.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil ? dark : light
        }
        #else
        return UIColor { $0.userInterfaceStyle == .dark ? dark : light }
        #endif
    }()
}

/// The only corner radii in Simple (CLAUDE.md): controls, cards and sheets.
public enum SimpleRadius {
    public static let control: CGFloat = 8
    public static let card: CGFloat = 12
    public static let sheet: CGFloat = 22
}

/// The app's light or dark look: follow the system, or always one of them.
public enum AppAppearance: String, CaseIterable, Sendable, Identifiable {
    case system, light, dark

    public static let defaultsKey = "appearance"
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .system: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// The saved choice in `defaults`, Automatic when none.
    public static func saved(in defaults: UserDefaults = .standard) -> AppAppearance {
        defaults.string(forKey: defaultsKey).flatMap(AppAppearance.init(rawValue:)) ?? .system
    }
}

public enum SuggestionKind: String, CaseIterable, Sendable {
    case correctness = "Correctness"
    case clarity = "Clarity"
    case delivery = "Delivery"
    case style = "Style"

    public var color: PlatformColor {
        switch self { case .correctness: .systemRed; case .clarity: .systemBlue; case .delivery: .systemTeal; case .style: .systemOrange }
    }
}

public struct WritingSuggestion: Equatable, Sendable {
    public let id = UUID()
    public let kind: SuggestionKind
    public let title: String
    public let explanation: String
    /// The exact text at `range` when the suggestion was made; replacements are refused if the field no longer matches.
    public let original: String
    public let replacement: String?
    public let range: NSRange
    public let isSpelling: Bool

    public init(kind: SuggestionKind, title: String, explanation: String, original: String, replacement: String?, range: NSRange, isSpelling: Bool = false) {
        self.kind = kind; self.title = title; self.explanation = explanation
        self.original = original; self.replacement = replacement; self.range = range; self.isSpelling = isSpelling
    }

    public var ignoreKey: String { "\(title)|\(original.lowercased())" }

    /// `title` as a heading. Engines name their rules in their own way ("Its Contraction (Harper)", "Word order.");
    /// people see one style: sentence case, no engine name, no full stop. `title` itself stays as it is, because
    /// `ignoreKey` is built from it.
    public var displayTitle: String {
        if isSpelling { return "Possible misspelling" }
        var words = title
        let engine = " (Harper)"
        if words.hasSuffix(engine) {
            words = String(words.dropLast(engine.count))
            let parts = words.split(separator: " ")
            words = parts.enumerated().map { index, word in
                // Acronyms keep their capitals.
                index == 0 || (word.count > 1 && word.allSatisfy(\.isUppercase)) ? String(word) : word.lowercased()
            }.joined(separator: " ")
        }
        return words.hasSuffix(".") ? String(words.dropLast()) : words
    }

    /// `explanation` without the part that only repeats the change (it is already drawn as before → after); nil when
    /// nothing else is left.
    public var displayExplanation: String? {
        guard let replacement else { return explanation.isEmpty ? nil : explanation }
        var text = explanation
        for repeated in ["Replace “\(original)” with “\(replacement)”.", "Replace with “\(replacement)”."] {
            text = text.replacingOccurrences(of: repeated, with: "")
        }
        text = text.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    /// The same finding at `offset` code units further on (for a long field checked a window at a time).
    public func shifted(by offset: Int) -> WritingSuggestion {
        guard offset != 0 else { return self }
        return WritingSuggestion(kind: kind, title: title, explanation: explanation, original: original, replacement: replacement,
                                 range: NSRange(location: range.location + offset, length: range.length), isSpelling: isSpelling)
    }

    /// The job this finding belongs to, by Simple's visual language: spelling (red circle), grammar
    /// (blue square) or style (green triangle). Clarity, delivery and style findings are all style.
    public var job: Job {
        if isSpelling { return .spelling }
        return kind == .correctness ? .grammar : .style
    }

    public enum Job: String, Sendable {
        case spelling = "Spelling", grammar = "Grammar", style = "Style"

        public var color: PlatformColor {
            switch self {
            case .spelling: .systemRed
            case .grammar: .systemBlue
            case .style: .systemGreen
            }
        }

        /// The soft fill behind the job's name and its fix, the same on every surface. Dark mode needs more of the
        /// colour to be seen at all.
        public static func tintOpacity(dark: Bool) -> Double { dark ? 0.28 : 0.16 }
    }
}

public struct WritingAnalysis: Sendable {
    public let suggestions: [WritingSuggestion]
    public let words: Int
    public let readability: Int
    public let tone: String

    public init(suggestions: [WritingSuggestion], words: Int, readability: Int, tone: String) {
        self.suggestions = suggestions; self.words = words; self.readability = readability; self.tone = tone
    }
}

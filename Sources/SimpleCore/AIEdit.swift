import Foundation
import NaturalLanguage

/// Shapes Apple Intelligence's fixes for display. The model often returns a whole clause or sentence as "original"
/// even when one word or one mark changes ("Can we meet on Thursday" → "Can we meet on Thursday?"), and its kind and
/// explanation are unreliable (a word-order fix labelled style, an explanation cut off mid-quote). These helpers are
/// pure, so the app, the keyboard and the Mac share one tested behaviour.
public enum AIEdit {
    /// The part of `original` that actually changes, the text that replaces it, and where it starts inside
    /// `original` (UTF-16). Whole words both sides share at the start and the end are dropped. A pure insertion keeps
    /// the word next to it ("Thursday" → "Thursday?"), and a pure deletion takes the space before the deleted words
    /// along, so applying the fix never leaves a double space.
    public static func narrowed(original: String, replacement: String) -> (original: String, replacement: String, offset: Int) {
        let before = tokens(original), after = tokens(replacement)
        guard !before.isEmpty else { return (original, replacement, 0) }
        var prefix = 0
        while prefix < before.count, prefix < after.count, before[prefix].text == after[prefix].text { prefix += 1 }
        var suffix = 0
        while suffix < before.count - prefix, suffix < after.count - prefix,
              before[before.count - 1 - suffix].text == after[after.count - 1 - suffix].text { suffix += 1 }
        // Identical words: whitespace or nothing changed; leave the finding as the model gave it.
        if prefix + suffix == before.count, prefix + suffix == after.count { return (original, replacement, 0) }

        if before.count - prefix - suffix == 0 {
            // Pure insertion: keep a neighbouring word on both sides, so there is something to strike and replace.
            if suffix > 0 { suffix -= 1 } else { prefix -= 1 }
        }
        let ns = original as NSString, replacementNS = replacement as NSString
        let first = before[prefix], last = before[before.count - 1 - suffix]
        var start = first.range.location
        let end = NSMaxRange(last.range)
        let newText: String
        if after.count - prefix - suffix > 0 {
            let from = after[prefix].range.location, to = NSMaxRange(after[after.count - 1 - suffix].range)
            newText = replacementNS.substring(with: NSRange(location: from, length: to - from))
        } else {
            // Pure deletion: also remove the whitespace before the first deleted word.
            if prefix > 0 { start = NSMaxRange(before[prefix - 1].range) }
            newText = ""
        }
        return (ns.substring(with: NSRange(location: start, length: end - start)), newText, start)
    }

    /// What kind of change a (narrowed) fix makes, when it can be told from the text alone.
    public enum Change: Equatable, Sendable {
        /// Only punctuation differs. `added` is set when the fix only appends punctuation ("?" in "Thursday?").
        case punctuation(added: String?)
        /// Only letter case differs.
        case capitalization
        /// The same words, in another order.
        case wordOrder
        /// Anything else: trust the model's kind and explanation.
        case other
    }

    public static func classify(original: String, replacement: String) -> Change {
        guard original != replacement else { return .other }
        let letters = { (text: String) in text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined() }
        let originalLetters = letters(original), replacementLetters = letters(replacement)
        if !originalLetters.isEmpty, originalLetters == replacementLetters {
            if replacement.hasPrefix(original) {
                let tail = String(replacement.dropFirst(original.count))
                if tail.allSatisfy({ $0.isPunctuation }) { return .punctuation(added: tail) }
            }
            return .punctuation(added: nil)
        }
        if !originalLetters.isEmpty, originalLetters.lowercased() == replacementLetters.lowercased() { return .capitalization }
        let words = { (text: String) in text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }).map(String.init) }
        let originalWords = words(original), replacementWords = words(replacement)
        if originalWords.count > 1, originalWords != replacementWords, originalWords.sorted() == replacementWords.sorted() { return .wordOrder }
        return .other
    }

    /// A short reason for a change `classify` recognised, or nil for `.other`.
    public static func reason(for change: Change) -> String? {
        switch change {
        case .punctuation(let added?) where !added.isEmpty: "Add “\(added)”."
        case .punctuation: "Punctuation."
        case .capitalization: "Capital letter."
        case .wordOrder: "Word order."
        case .other: nil
        }
    }

    /// Whitespace-separated tokens with their UTF-16 ranges.
    /// Whether `replacement` is in another language than the text: a translation, not a fix
    /// ("Hola que mas mi querida" → "Hello, how are you, my dear"). Only judged when the
    /// replacement has at least three words and the recognizer is sure (0.8); a single word
    /// proves nothing. `expected` is the text's language when known, else the original's.
    public static func changesLanguage(original: String, replacement: String, expected: String?) -> Bool {
        guard replacement.split(whereSeparator: \.isWhitespace).count >= 3,
              let replacementLanguage = confidentLanguage(of: replacement) else { return false }
        guard let reference = expected ?? confidentLanguage(of: original) else { return false }
        return replacementLanguage != reference
    }

    private static func confidentLanguage(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first, confidence >= 0.8 else { return nil }
        return LanguageHysteresis.baseCode(language.rawValue)
    }

    static func tokens(_ text: String) -> [(text: String, range: NSRange)] {
        let ns = text as NSString
        var result: [(String, NSRange)] = []
        var start: Int?
        for index in 0...ns.length {
            let isSpace = index == ns.length || (Unicode.Scalar(ns.character(at: index)).map { CharacterSet.whitespacesAndNewlines.contains($0) } ?? false)
            if isSpace, let begin = start {
                let range = NSRange(location: begin, length: index - begin)
                result.append((ns.substring(with: range), range))
                start = nil
            } else if !isSpace, start == nil {
                start = index
            }
        }
        return result
    }
}

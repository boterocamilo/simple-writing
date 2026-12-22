import Foundation
import FoundationModels

/// Grammar/clarity/tone checks and rewrites using Apple's on-device language model (macOS/iOS 26+ with Apple Intelligence).
/// Text never leaves the device. Every entry point degrades to "no result" when the model is unavailable.
@MainActor
public enum AIWriter {
    /// Paragraphs longer than this are skipped; the on-device context window is small.
    private static let maxParagraphLength = 2_500
    private static var paragraphCache: [String: [WritingSuggestion]] = [:]
    /// Paragraphs the model failed on, and when. They are not asked again for `retryAfter`, so a rate limit or a busy
    /// model is not hit on every keystroke; after that they are tried afresh.
    private static var failedAt: [String: ContinuousClock.Instant] = [:]
    static let retryAfter: Duration = .seconds(20)

    /// What one `proofreadWithStats` call did, for diagnostics: paragraphs answered from cache, asked fresh, and failed.
    public struct ProofreadStats: Equatable, Sendable {
        public var cached = 0
        public var asked = 0
        public var failed = 0
        /// The last error the model returned, if any.
        public var lastError: String?
        public var summary: String {
            var parts: [String] = []
            if cached > 0 { parts.append("\(cached) cached") }
            if asked > 0 { parts.append("\(asked) asked") }
            if failed > 0 { parts.append("\(failed) failed: \(lastError ?? "unknown")") }
            return parts.joined(separator: ", ")
        }
    }

    public static var isAvailable: Bool {
        if #available(macOS 26, iOS 26, *) { return SystemLanguageModel.default.isAvailable }
        return false
    }

    /// True when the model is available and supports `languageCode` (for example "es"). Languages Apple does not
    /// report as supported are left to spelling only.
    public static func isAvailable(forLanguage languageCode: String) -> Bool {
        guard #available(macOS 26, iOS 26, *), SystemLanguageModel.default.isAvailable else { return false }
        return SystemLanguageModel.default.supportsLocale(Locale(identifier: languageCode))
    }

    /// Loads the model into memory ahead of the first check; a cold first request can otherwise take a minute.
    public static func prewarm() {
        guard #available(macOS 26, iOS 26, *), isAvailable else { return }
        LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations)).prewarm()
    }

    /// Proofreads `text` paragraph by paragraph; unchanged paragraphs come from cache, so typing only re-checks the edited one.
    /// `language` is the text's language code when the caller knows it ("es"); the model is told
    /// to stay in it, and a suggestion in another language is dropped.
    public static func proofread(_ text: String, language: String? = nil) async -> [WritingSuggestion] {
        await proofreadWithStats(text, language: language).suggestions
    }

    /// `proofread`, plus what it did. `stats.failed > 0` means some paragraphs were not checked, so the findings are
    /// not the whole story.
    public static func proofreadWithStats(_ text: String, language: String? = nil) async -> (suggestions: [WritingSuggestion], stats: ProofreadStats) {
        guard #available(macOS 26, iOS 26, *), isAvailable else { return ([], ProofreadStats()) }
        let nsText = text as NSString
        var paragraphs: [(String, NSRange)] = []
        nsText.enumerateSubstrings(in: NSRange(location: 0, length: nsText.length), options: .byParagraphs) { paragraph, range, _, _ in
            if let paragraph, paragraph.contains(where: \.isLetter), range.length <= maxParagraphLength { paragraphs.append((paragraph, range)) }
        }
        var found: [WritingSuggestion] = []
        var stats = ProofreadStats()
        for (paragraph, range) in paragraphs {
            if Task.isCancelled { return ([], stats) }
            let local: [WritingSuggestion]
            // Per language: the same words checked as Catalan and then as Spanish are two questions.
            let key = "\(language ?? "auto")|\(paragraph)"
            if let cached = paragraphCache[key] {
                local = cached
                stats.cached += 1
            } else if let failed = failedAt[key], ContinuousClock.now - failed < retryAfter {
                stats.failed += 1
                stats.lastError = stats.lastError ?? "waiting to retry"
                continue
            } else {
                stats.asked += 1
                switch await proofreadParagraph(paragraph, language: language) {
                case .success(let result):
                    local = result
                    failedAt[key] = nil
                    if Task.isCancelled { return ([], stats) }
                    if paragraphCache.count > 500 { paragraphCache.removeAll() }
                    paragraphCache[key] = local
                case .failure(let error):
                    // Not cached as a result: a failure (rate limit, model busy) must not read as "no problems".
                    if Task.isCancelled { return ([], stats) }
                    if failedAt.count > 100 { failedAt.removeAll() }
                    failedAt[key] = .now
                    stats.failed += 1
                    stats.lastError = String(describing: error)
                    continue
                }
            }
            found += local.map { WritingSuggestion(kind: $0.kind, title: $0.title, explanation: $0.explanation, original: $0.original, replacement: $0.replacement, range: NSRange(location: $0.range.location + range.location, length: $0.range.length)) }
        }
        return (found, stats)
    }

    public static func rewrite(_ text: String, tone: WritingTone) async -> String? {
        guard #available(macOS 26, iOS 26, *), isAvailable else { return nil }
        let session = LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations), instructions: """
            Rewrite the user's text so it reads \(tone.instruction). Fix any grammar, spelling and punctuation mistakes. \
            Keep the original meaning, language, names, numbers, links and line breaks. \
            Reply with only the rewritten text: no preamble, no quotes, no explanation.
            """)
        guard let output = try? await session.respond(to: text).content.trimmingCharacters(in: .whitespacesAndNewlines), !output.isEmpty else { return nil }
        return WritingEngine.withEdges(of: text, around: output)
    }

    @available(macOS 26, iOS 26, *)
    private static func proofreadParagraph(_ paragraph: String, language: String?) async -> Result<[WritingSuggestion], Error> {
        let languageName = language.flatMap { Locale(identifier: "en").localizedString(forLanguageCode: $0) }
        let stayInLanguage = languageName.map { "The text is written in \($0). Every replacement must be in \($0) too. " }
            ?? "Every replacement must be in the same language as the text. "
        let session = LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations), instructions: """
            You are a meticulous proofreader. \(stayInLanguage)Never translate the text into another language, \
            and never report a problem only because the text is not in English. \
            Report every grammar, spelling, punctuation, word-choice, clarity and tone problem in the user's text. \
            "original" must be copied verbatim from the text and be as short as possible (a few words). \
            Use kind "correctness" for grammar, spelling and punctuation; "clarity" for wordy or confusing phrasing; \
            "delivery" for tone that is too harsh, hesitant or informal; "style" for weak or repetitive word choice. \
            "replacement" must be what a fluent native speaker would naturally write (for example "he and I", not "I and he"). \
            Never report text that is already correct. Return an empty list if there are no problems.
            """)
        let issues: [GeneratedContent]
        do {
            let response = try await session.respond(to: paragraph, schema: proofreadSchema, options: GenerationOptions(sampling: .greedy))
            issues = try response.content.value([GeneratedContent].self, forProperty: "issues")
        } catch {
            return .failure(error)
        }

        let nsParagraph = paragraph as NSString
        var claimed: [NSRange] = []
        var suggestions: [WritingSuggestion] = []
        // Longest first: when the model reports both "wi" → "we" and "meet wi" → "we meet", the combined fix claims the
        // words and the smaller one, which it already contains, is the one left out (not the other way round).
        let ordered = issues.enumerated().sorted { lhs, rhs in
            let left = ((try? lhs.element.value(String.self, forProperty: "original")) ?? "").utf16.count
            let right = ((try? rhs.element.value(String.self, forProperty: "original")) ?? "").utf16.count
            return left != right ? left > right : lhs.offset < rhs.offset
        }.map(\.element)
        for issue in ordered {
            guard let original = try? issue.value(String.self, forProperty: "original"),
                  let replacement = try? issue.value(String.self, forProperty: "replacement"),
                  !original.trimmingCharacters(in: .whitespaces).isEmpty, original != replacement,
                  // The model sometimes "improves" Spanish by translating it into English.
                  !AIEdit.changesLanguage(original: original, replacement: replacement, expected: language),
                  let range = WritingEngine.wordRanges(of: original, in: paragraph).first(where: { candidate in !claimed.contains { NSIntersectionRange($0, candidate).length > 0 } })
                    ?? exactRange(of: original, in: nsParagraph, excluding: claimed)
            else { continue }
            claimed.append(range)
            var kind = (try? issue.value(String.self, forProperty: "kind")).flatMap { SuggestionKind(rawValue: $0.capitalized) } ?? .correctness
            let explanation = (try? issue.value(String.self, forProperty: "explanation")) ?? "Suggested improvement."
            // Show only the words that change, and name the change when the text alone says what it is: the model
            // often returns a whole sentence for one "?" and calls word order "style".
            let narrow = AIEdit.narrowed(original: nsParagraph.substring(with: range), replacement: replacement)
            let change = AIEdit.classify(original: narrow.original, replacement: narrow.replacement)
            if change != .other { kind = .correctness }
            let fixRange = NSRange(location: range.location + narrow.offset, length: (narrow.original as NSString).length)
            suggestions.append(WritingSuggestion(kind: kind, title: AIEdit.reason(for: change) ?? explanation,
                                                 explanation: "Replace “\(narrow.original)” with “\(narrow.replacement)”.",
                                                 original: narrow.original, replacement: narrow.replacement, range: fixRange))
        }
        return .success(suggestions.sorted { $0.range.location < $1.range.location })
    }

    private static func exactRange(of original: String, in text: NSString, excluding claimed: [NSRange]) -> NSRange? {
        let range = text.range(of: original)
        return range.location == NSNotFound || claimed.contains(where: { NSIntersectionRange($0, range).length > 0 }) ? nil : range
    }

    @available(macOS 26, iOS 26, *)
    private static let proofreadSchema: GenerationSchema = {
        let string = DynamicGenerationSchema(type: String.self)
        let issue = DynamicGenerationSchema(name: "Issue", properties: [
            .init(name: "original", description: "Exact text copied verbatim from the input that has the problem (a few words)", schema: string),
            .init(name: "replacement", description: "Corrected text that should replace original", schema: string),
            .init(name: "kind", schema: DynamicGenerationSchema(name: "Kind", anyOf: ["correctness", "clarity", "delivery", "style"])),
            .init(name: "explanation", description: "Why it should change, under 10 words", schema: string)
        ])
        let report = DynamicGenerationSchema(name: "Report", properties: [.init(name: "issues", schema: DynamicGenerationSchema(arrayOf: issue, maximumElements: 20))])
        // Building from these literals cannot fail; a failure would be a programming error caught on first launch.
        return try! GenerationSchema(root: report, dependencies: [])
    }()
}

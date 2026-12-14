import Foundation
import HarperKit
import SimpleCore

/// What ran, is running or was left out for one check. Shown in the review footer.
struct EngineNote: Sendable, Equatable {
    enum Engine: String, Sendable { case harper = "Harper", spelling = "Spelling", rules = "Rules", ai = "Apple Intelligence" }
    enum State: Sendable, Equatable { case ran, pending, skipped(String) }
    var engine: Engine
    var state: State
}

struct CheckReport: Sendable {
    var issues: [ReviewIssue] = []
    var notes: [EngineNote] = []
    var language = "en"
    /// Languages to offer when the user taps the language label: theirs, then the detector's
    /// other guesses. And whether they chose the language themselves.
    var languageChoices: [String] = []
    var languagePinned = false
    var freeMemoryMB = 0
    /// Debug detail from the Apple Intelligence layer, e.g. "1 cached" or "1 failed: rate limited".
    var aiSummary = ""

    /// Where the system speller flagged words (UTF-16 locations); nil when it has no dictionary for the language.
    var systemSpellingLocations: Set<Int>?

    var aiPending: Bool { notes.contains { $0.engine == .ai && $0.state == .pending } }
    var harperPending: Bool { notes.contains { $0.engine == .harper && $0.state == .pending } }

    /// For example "Harper · Spelling · Apple Intelligence pending".
    var footer: String {
        var parts = notes.filter { $0.state == .ran }.map(\.engine.rawValue)
        for note in notes {
            switch note.state {
            case .pending: parts.append("\(note.engine.rawValue) pending")
            case .skipped(let reason) where note.engine == .harper: parts.append("Harper off (\(reason))")
            case .skipped("failed") where note.engine == .ai: parts.append("Apple Intelligence didn't answer")
            default: break
            }
        }
        return parts.isEmpty ? "No engine ran" : parts.joined(separator: " · ")
    }
}

/// Checks the text the keyboard collected, in layers, off the main thread, so findings appear as soon as each is ready:
/// 1. instant: spelling (`UITextChecker`, main actor, in small slices) and the local rules, in tens of milliseconds;
/// 2. Harper for English, on its own actor (`HarperWorker`), warmed up when the keyboard loads so a pass takes ~2 ms;
/// 3. Apple Intelligence proofreading, deferred (~2 s on an iPhone 17 Pro).
actor KeyboardChecker {
    /// Whether Apple Intelligence also proofreads English when Harper ran. On: Harper misses agreement and word-choice errors such as "we sends" and "though" for "through" (see docs/keyboard-review-mode.md). Findings are merged behind Harper's.
    static let aiProofreadsEnglish = true
    /// Longest text checked in one pass.
    static let maxCharacters = WholeMessageReader.maxCharacters

    static let shared = KeyboardChecker()

    private var language = LanguageHysteresis()

    /// The languages the user writes in: system languages, then the keyboards they added.
    func setUserLanguages(_ languages: [String]) { language.setUserLanguages(languages) }

    /// Languages something can check here (a spelling dictionary or Harper); they win near-ties.
    func setCheckableLanguages(_ languages: [String]) { language.setCheckableLanguages(languages) }

    /// The user chose the message's language (`nil`: detect again). The next check uses it.
    func pinLanguage(_ code: String?) { language.pin(code) }

    /// Layer 1. Never waits for Harper or Apple Intelligence; `harperPending` and `aiPending` say what comes next.
    func checkInstant(_ snapshot: TextSnapshot) async -> CheckReport {
        let started = ContinuousClock.now
        var report = CheckReport()
        let text = String(snapshot.text.prefix(Self.maxCharacters))
        // An empty field is a new message: detect its language afresh and forget a chosen one.
        if text.allSatisfy(\.isWhitespace) { language.reset() }
        guard !snapshot.isSecure, text.contains(where: \.isLetter) else { return report }
        report.language = language.update(with: text)
        report.languagePinned = language.pinned != nil
        var seen = Set<String>()
        // Only languages something can check here; the current one stays so the label names it.
        let others = (language.userLanguages + language.lastCandidates + ["en", "es", "fr", "de", "pt", "it"])
            .filter { language.checkableLanguages.isEmpty || language.checkableLanguages.contains($0) }
        report.languageChoices = ([report.language] + others)
            .filter { LanguageHysteresis.displayName(of: $0) != nil && seen.insert($0).inserted }
        report.freeMemoryMB = KeyboardLog.freeMemoryMB
        let isEnglish = report.language == "en"

        // Spelling: UITextChecker, in slices on the main actor.
        let systemSpelling = await SystemSpelling.check(text, languageCode: report.language, ignoring: ChatProfile.wordSet)
        report.notes.append(EngineNote(engine: .spelling, state: systemSpelling == nil ? .skipped("no dictionary") : .ran))
        report.systemSpellingLocations = systemSpelling.map { Set($0.map(\.range.location)) }
        if Task.isCancelled { return report }

        // Local rules (English phrases). Hints without a fix are left out: the card would have nothing to accept.
        var rules: [ReviewIssue] = []
        if isEnglish {
            rules = WritingEngine.analyze(text, primary: [], systemChecker: false).suggestions
                .filter { $0.replacement != nil }
                .map { ReviewIssue($0, source: .rules) }
            report.notes.append(EngineNote(engine: .rules, state: .ran))
            report.notes.append(EngineNote(engine: .harper, state: .pending))
        }

        switch await Self.aiPlan(language: report.language, harperRan: isEnglish) {
        case .run: report.notes.append(EngineNote(engine: .ai, state: .pending))
        case .unsupportedLanguage: report.notes.append(EngineNote(engine: .ai, state: .skipped("language not supported")))
        case .unavailable, .notNeeded: break
        }

        report.issues = IssueMerge.merge([systemSpelling ?? [], rules])
        KeyboardLog.checker.info("instant check \(text.utf16.count) chars, language \(report.language, privacy: .public), \(report.issues.count) issues in \(Self.ms(since: started)) ms, free \(report.freeMemoryMB) MB")
        return report
    }

    /// Layer 2: adds Harper's findings (English) to the instant report. Harper findings win over the same range.
    func checkHarper(_ snapshot: TextSnapshot, after instant: CheckReport) async -> CheckReport {
        guard instant.harperPending else { return instant }
        let started = ContinuousClock.now
        let text = String(snapshot.text.prefix(Self.maxCharacters))
        let result = await HarperWorker.shared.lint(text)
        var report = instant
        guard !Task.isCancelled else { return report }
        report.notes = instant.notes.map { note in
            guard note.engine == .harper else { return note }
            return EngineNote(engine: .harper, state: result.skipReason.map { .skipped($0) } ?? .ran)
        }
        guard let findings = result.findings else { return report }
        var harperIssues = Self.issues(from: findings, in: text)
        // The system speller knows names Harper does not, so a capitalised word it accepts is probably a name: drop
        // Harper's spelling finding there. Lowercase words keep Harper's finding ("wi" is in the system lexicon as an
        // abbreviation, but in a sentence it is a typo for "we").
        if let flagged = instant.systemSpellingLocations {
            harperIssues = harperIssues.filter { issue in
                guard issue.kind == .spelling, !flagged.contains(issue.range.location) else { return true }
                return !(issue.original.first?.isUppercase ?? false)
            }
        }
        report.issues = IssueMerge.merge([harperIssues, instant.issues])
        KeyboardLog.checker.info("harper layer \(text.utf16.count) chars, \(harperIssues.count) findings in \(Self.ms(since: started)) ms")
        return report
    }

    /// Layer 3: adds Apple Intelligence findings. Returns the report unchanged when the layer fails.
    func checkDeferred(_ snapshot: TextSnapshot, after fast: CheckReport) async -> CheckReport {
        guard fast.aiPending else { return fast }
        let started = ContinuousClock.now
        let text = String(snapshot.text.prefix(Self.maxCharacters))
        let (found, stats) = await AIWriter.proofreadWithStats(text, language: fast.language)
        var report = fast
        report.notes = fast.notes.map { note in
            guard note.engine == .ai else { return note }
            if Task.isCancelled { return EngineNote(engine: .ai, state: .skipped("cancelled")) }
            // A paragraph the model failed on was not checked: say so rather than "ran".
            return EngineNote(engine: .ai, state: stats.failed > 0 ? .skipped("failed") : .ran)
        }
        report.aiSummary = stats.summary
        if Task.isCancelled { return report }
        let ai = found.compactMap { suggestion -> ReviewIssue? in
            guard NSMaxRange(suggestion.range) <= (text as NSString).length else { return nil }
            let kind: IssueKind = suggestion.kind == .correctness ? .grammar : .style
            return ReviewIssue(kind: kind, source: .appleIntelligence, range: suggestion.range, original: suggestion.original, replacement: suggestion.replacement, message: suggestion.title)
        }
        let chosen = SpellingChoice.applyingAIChoices(ai, to: fast.issues)
        report.issues = IssueMerge.merge([SpellingChoice.absorbing(ai, into: chosen), ai])
        // Debug footer: what the model said, and how much of it survived the merge (the rest overlapped other cards).
        let shown = report.issues.filter { $0.source == .appleIntelligence }.count
        report.aiSummary += (report.aiSummary.isEmpty ? "" : ", ") + "\(ai.count) found, \(shown) shown"
        #if DEBUG
        for finding in ai {
            KeyboardLog.checker.debug("ai finding \(finding.original, privacy: .private) → \(finding.replacement ?? "-", privacy: .private) at \(finding.range.location)")
        }
        #endif
        KeyboardLog.checker.info("ai proofread \(text.utf16.count) chars, \(ai.count) findings in \(Self.ms(since: started)) ms")
        return report
    }

    enum AIPlan { case run, unavailable, unsupportedLanguage, notNeeded }

    @MainActor
    private static func aiPlan(language: String, harperRan: Bool) -> AIPlan {
        guard AIWriter.isAvailable else { return .unavailable }
        guard AIWriter.isAvailable(forLanguage: language) else { return .unsupportedLanguage }
        return language != "en" || !harperRan || aiProofreadsEnglish ? .run : .notNeeded
    }

    // MARK: Mapping

    static func issues(from findings: [HarperFinding], in text: String) -> [ReviewIssue] {
        let ns = text as NSString
        return findings.compactMap { finding in
            var range = finding.nsRange
            guard range.length > 0, NSMaxRange(range) <= ns.length else { return nil }
            var original = ns.substring(with: range)
            var replacement: String?
            let issueKind = kind(forHarper: finding.kind)
            if issueKind == .spelling {
                // Spelling: every candidate is a plain replacement. Re-rank, take the best, offer the rest.
                let replacements = finding.suggestions.filter { $0.kind == .replace }.map(\.text)
                let candidates = SpellingChoice.rerank(SpellingChoice.preferringUndoubled(SpellingChoice.cleaned(replacements, for: original), for: original), for: original)
                if let best = candidates.first {
                    return ReviewIssue(kind: .spelling, source: .harper, range: range, original: original, replacement: best,
                                       message: finding.message, alternatives: SpellingChoice.alternatives(candidates, for: original, besides: best))
                }
            }
            if let first = finding.suggestions.first {
                switch first.kind {
                case .replace: replacement = first.text
                case .insertAfter: replacement = original + first.text
                case .remove:
                    // Take the space before the word along, so removing it does not leave two spaces.
                    if range.location > 0, ns.character(at: range.location - 1) == 0x20 {
                        range = NSRange(location: range.location - 1, length: range.length + 1)
                        original = ns.substring(with: range)
                    }
                    replacement = ""
                }
            }
            if replacement == original { return nil }
            return ReviewIssue(kind: issueKind, source: .harper, range: range, original: original, replacement: replacement, message: finding.message)
        }
    }

    static func kind(forHarper key: String) -> IssueKind {
        switch key {
        case "Spelling", "Typo": .spelling
        case "Style", "Readability", "Redundancy", "Repetition", "Enhancement", "WordChoice", "Regionalism": .style
        default: .grammar
        }
    }

    static func ms(since start: ContinuousClock.Instant) -> Int {
        let parts = (ContinuousClock.now - start).components
        return Int(parts.seconds * 1_000 + parts.attoseconds / 1_000_000_000_000_000)
    }
}

/// Owns the Harper checker, on its own actor so a slow Harper step never holds up the instant layer.
/// `prewarm()` runs when the keyboard loads: it creates the checker (~150–220 ms) and runs one lint with typos (~20 ms),
/// which builds Harper's shared spelling search, before the user needs a result.
actor HarperWorker {
    /// Harper needs about 105-155 MB resident (device run, 2026-12-13). Load it only when this much is still free, in MB.
    static let memoryThresholdMB = 160

    static let shared = HarperWorker()

    private var harper: HarperChecker?
    private var skipReason: String?
    private var loadAttempted = false
    private var warmed = false

    struct Result: Sendable {
        var findings: [HarperFinding]?
        var skipReason: String?
    }

    func prewarm() {
        guard let checker = loadIfPossible(), !warmed else { return }
        let started = ContinuousClock.now
        // Real typos build Harper's spelling search (shared by all threads in our patched harper-core); doing it here
        // keeps it off the user's first check. Not a nonsense word: that would build the 0.7 s distance-4 search,
        // which the patch no longer uses.
        _ = checker.lint("Ths sentense has a tipo in it.")
        warmed = true
        KeyboardLog.checker.info("harper warm-up in \(KeyboardChecker.ms(since: started)) ms, free \(KeyboardLog.freeMemoryMB) MB")
    }

    func lint(_ text: String) -> Result {
        guard let checker = loadIfPossible() else { return Result(findings: nil, skipReason: skipReason ?? "unavailable") }
        let started = ContinuousClock.now
        let findings = checker.lint(text)
        warmed = true
        KeyboardLog.checker.info("harper lint \(text.utf16.count) chars in \(KeyboardChecker.ms(since: started)) ms, \(findings.count) findings")
        return Result(findings: findings, skipReason: nil)
    }

    /// Creates the Harper checker once per process, if memory allows. A low-memory skip is retried on the next call.
    private func loadIfPossible() -> HarperChecker? {
        if let harper { return harper }
        guard !loadAttempted || skipReason?.hasPrefix("low memory") == true else { return nil }
        let free = KeyboardLog.freeMemoryMB
        guard free >= Self.memoryThresholdMB else {
            skipReason = "low memory"
            KeyboardLog.checker.notice("harper skipped: \(free) MB free, needs \(Self.memoryThresholdMB) MB")
            return nil
        }
        loadAttempted = true
        let started = ContinuousClock.now
        let region = Locale.current.region?.identifier ?? "US"
        let dialect: HarperDialect = switch region {
        case "GB", "IE", "NZ": .british
        case "AU": .australian
        case "CA": .canadian
        case "IN": .indian
        default: .american
        }
        let created = HarperChecker(dialect: dialect, disabledRules: ChatProfile.disabledRules, extraWords: ChatProfile.extraWords)
        KeyboardLog.checker.info("harper load \(created == nil ? "failed" : "ok", privacy: .public) in \(KeyboardChecker.ms(since: started)) ms, free \(free) MB before, \(KeyboardLog.freeMemoryMB) MB after")
        guard let created else { skipReason = "failed to load"; return nil }
        harper = created
        skipReason = nil
        return created
    }
}

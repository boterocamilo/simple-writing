import Foundation
import SimpleCore

/// What `MacWritingEngine` and the app need from a Harper checker. Two implementations:
/// - `LocalHarper`: harper-core linked into the app through HarperKit. The default: no process, no pipe, ~3–5 ms
///   per dirty paragraph.
/// - `HarperEngine`: the harper-ls sidecar, used only when the app was built without the HarperBridge xcframework
///   (or with `SIMPLE_ENGINE=lsp`).
protocol HarperBackend: AnyObject, Sendable {
    /// Ready to lint (started and warmed up).
    var isRunning: Bool { get }
    /// Whether the most recent `lintPass` answered. For tests and the benchmark.
    var lastLintSucceeded: Bool { get }
    @discardableResult func start(timeout: TimeInterval) -> Bool
    func stop(timeout: TimeInterval)
    /// Findings for `text`, or nil when the checker is not ready or busy (the caller then uses the Apple checker).
    /// `complete` false means part of the text was left for `catchUp(_:)`.
    func lintPass(_ text: String, deadline: Date, waitForLock: Bool) -> (suggestions: [WritingSuggestion], complete: Bool)?
    /// Finishes a pass that missed its deadline, off the calling thread, then posts `HarperEngine.didCatchUp`.
    func catchUp(_ text: String)
    func addToDictionary(_ word: String)
}

extension HarperEngine: HarperBackend {}

/// The Harper checker the app uses, picked once by `HarperEngine.selection`.
enum Harper {
    static let shared: (any HarperBackend)? = {
        switch HarperEngine.selection.backend {
        case .harper:
            #if canImport(HarperKit)
            return LocalHarper(reportsStatus: true)
            #else
            return nil
            #endif
        case .lsp: return HarperEngine.shared
        case .apple: return nil
        }
    }()

    /// The harper-core version LocalHarper links. Outside the `#if` so the status line compiles without HarperKit.
    static let localVersion = "3.4.0"

    /// Whether this build links harper-core (HarperKit).
    static var isLinked: Bool {
        #if canImport(HarperKit)
        return true
        #else
        return false
        #endif
    }
}

#if canImport(HarperKit)
import HarperKit

/// harper-core 3.4.0 inside the app, through HarperKit's C ABI.
///
/// Threading: `HarperChecker` is not thread-safe, so every use goes through `lintLock`, like the sidecar engine:
/// the main thread lints with a short deadline and never waits behind a start or a catch-up (`waitForLock` false),
/// and a pass that misses its deadline is finished on `catchUpQueue`. Text is linted in the sidecar's chunks (whole
/// lines, ~1,000 UTF-16 units), each cached by its exact code units, so a keystroke re-lints only the chunk it touched.
final class LocalHarper: HarperBackend, @unchecked Sendable {
    static let version = Harper.localVersion

    // Guarded by `state`.
    private let state = NSLock()
    private var ready = false
    private var starting = false
    private var _lastLintSucceeded = false
    private var pendingCatchUp: String?

    // Guarded by `lintLock`.
    private let lintLock = NSLock()
    private var checker: HarperChecker?
    private var cache: [[UInt16]: [WritingSuggestion]] = [:]
    private var cacheOrder: [[UInt16]] = []
    private var userWords: Set<String>

    private let catchUpQueue = DispatchQueue(label: "simple.harper.local.catchup", qos: .userInitiated)
    private let dialect: HarperDialect
    /// Words the user added ("Add to dictionary"), one per line. The same file the sidecar used, so words carry over.
    private let dictionaryURL: URL?

    /// Only the engine the app uses writes the shared status line (`HarperEngine.status`); others (tests) leave it alone.
    private let reportsStatus: Bool

    init(support: URL? = HarperEngine.defaultSupportFolder, dialect: HarperDialect = LocalHarper.dialect(for: .current), reportsStatus: Bool = false) {
        self.dialect = dialect
        self.reportsStatus = reportsStatus
        dictionaryURL = support?.appendingPathComponent("dictionary.txt")
        let saved = dictionaryURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        userWords = Set(saved.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }

    static func dialect(for locale: Locale) -> HarperDialect {
        switch locale.region?.identifier {
        case "GB", "IE": .british
        case "AU", "NZ": .australian
        case "CA": .canadian
        case "IN": .indian
        default: .american
        }
    }

    var isRunning: Bool { state.lock(); defer { state.unlock() }; return ready }
    var lastLintSucceeded: Bool { state.lock(); defer { state.unlock() }; return _lastLintSucceeded }
    private func setLastLintSucceeded(_ value: Bool) { state.lock(); _lastLintSucceeded = value; state.unlock() }
    /// For tests.
    var cachedChunkCount: Int { lintLock.lock(); defer { lintLock.unlock() }; return cache.count }
    /// For tests.
    var userWordCountForTests: Int { lintLock.lock(); defer { lintLock.unlock() }; return userWords.count }

    // MARK: Lifecycle

    /// Builds the dictionary and rules (~150–220 ms), then lints a sentence with typos (~20 ms) to build Harper's spelling
    /// search, so neither lands on the user's first keystroke. Call it off the main thread. Safe to call again.
    @discardableResult
    func start(timeout: TimeInterval = 5) -> Bool {
        state.lock()
        if ready { state.unlock(); return true }
        starting = true
        state.unlock()
        defer { state.lock(); starting = false; state.unlock() }
        guard lintLock.lock(before: Date(timeIntervalSinceNow: timeout)) else { return false }
        defer { lintLock.unlock() }
        if checker == nil {
            report("Checks: Harper is starting; Apple spelling and grammar until it is ready.")
            guard let made = HarperChecker(dialect: dialect, disabledRules: ChatProfile.disabledRules, extraWords: ChatProfile.extraWords) else {
                report("Checks: Apple spelling and grammar. Harper could not load its dictionary.")
                return false
            }
            _ = made.lint("Ths sentense has a tipo in it.")
            checker = made
            cache.removeAll(); cacheOrder.removeAll()
        }
        state.lock(); ready = true; starting = false; state.unlock()
        report(HarperEngine.selection.reason)
        HarperEngine.post(HarperEngine.didBecomeReady, object: self)
        return true
    }

    private func report(_ status: String) { if reportsStatus { HarperEngine.status = status } }

    /// Frees the checker (~100–150 MB). A later `start()` builds it again.
    func stop(timeout: TimeInterval = 1) {
        guard lintLock.lock(before: Date(timeIntervalSinceNow: timeout)) else { return }
        defer { lintLock.unlock() }
        state.lock(); ready = false; state.unlock()
        checker = nil
        cache.removeAll(); cacheOrder.removeAll()
    }

    // MARK: Linting

    /// Lints `text` chunk by chunk. Chunks already seen come from the cache; new ones are linted until `deadline`, and
    /// any left after it are skipped and the pass marked incomplete, so the caller shows what it has and calls
    /// `catchUp(_:)`. Returns nil only when Harper is not ready, starting, or busy and `waitForLock` is false.
    func lintPass(_ text: String, deadline: Date = Date(timeIntervalSinceNow: 1), waitForLock: Bool = true) -> (suggestions: [WritingSuggestion], complete: Bool)? {
        setLastLintSucceeded(false)
        while !lintLock.try() {
            state.lock(); let busyStarting = starting; state.unlock()
            if busyStarting || !waitForLock || Date() >= deadline { return nil }
            usleep(1_000)
        }
        defer { lintLock.unlock() }
        guard let checker else { return nil }
        let nsText = text as NSString
        var results: [WritingSuggestion] = []
        var complete = true
        for chunkRange in HarperEngine.chunks(of: nsText) {
            let chunk = nsText.substring(with: chunkRange)
            guard chunk.contains(where: { !$0.isWhitespace }) else { continue }
            let key = Array(chunk.utf16)
            let found: [WritingSuggestion]
            if let cached = cache[key] {
                found = cached
            } else {
                guard Date() < deadline else { complete = false; continue }
                found = Self.suggestions(from: checker.lint(chunk), in: chunk)
                remember(found, for: key)
            }
            results += found.filter { !isUserWord($0) }.map { $0.shifted(by: chunkRange.location) }
        }
        setLastLintSucceeded(true)
        return (results, complete)
    }

    /// Same contract as `HarperEngine.catchUp(_:)`: only the latest text is kept, and `didCatchUp` (with the text) is
    /// posted when a pass completes, so the field still showing that text checks again from the cache.
    func catchUp(_ text: String) {
        guard isRunning else { return }
        state.lock()
        let duplicate = HarperEngine.same(text, pendingCatchUp)
        let queued = pendingCatchUp != nil
        if !duplicate { pendingCatchUp = text }
        state.unlock()
        guard !duplicate, !queued else { return }
        catchUpQueue.async { [weak self] in self?.runCatchUp() }
    }

    private func runCatchUp() {
        state.lock(); let text = pendingCatchUp; pendingCatchUp = nil; state.unlock()
        guard let text else { return }
        var pass: (suggestions: [WritingSuggestion], complete: Bool)?
        for _ in 0..<HarperEngine.catchUpAttempts {
            pass = lintPass(text, deadline: Date(timeIntervalSinceNow: HarperEngine.catchUpBudget))
            state.lock(); let newer = pendingCatchUp != nil; state.unlock()
            if pass?.complete == true || newer { break }
        }
        if pass?.complete == true {
            HarperEngine.post(HarperEngine.didCatchUp, object: self, userInfo: [HarperEngine.caughtUpTextKey: text])
        }
    }

    /// Caller holds `lintLock`.
    private func remember(_ found: [WritingSuggestion], for key: [UInt16]) {
        cache[key] = found
        cacheOrder.append(key)
        if cacheOrder.count > 512 { cache[cacheOrder.removeFirst()] = nil }
    }

    // MARK: Dictionary

    /// Accepts `word` from now on and keeps it in `dictionary.txt` for the next launch. The checker is not rebuilt:
    /// its spelling findings for the word are dropped instead (see `isUserWord`), so this costs nothing.
    func addToDictionary(_ word: String) {
        let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty, !word.contains(where: \.isNewline) else { return }
        lintLock.lock()
        let added = userWords.insert(word).inserted
        lintLock.unlock()
        guard added, let dictionaryURL else { return }
        try? FileManager.default.createDirectory(at: dictionaryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: dictionaryURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data((word + "\n").utf8))
        } else {
            try? (word + "\n").write(to: dictionaryURL, atomically: true, encoding: .utf8)
        }
    }

    /// Caller holds `lintLock`. Exact, or the lowercase form of a word added in lowercase ("Simple" at a sentence start).
    private func isUserWord(_ suggestion: WritingSuggestion) -> Bool {
        suggestion.isSpelling && (userWords.contains(suggestion.original) || userWords.contains(suggestion.original.lowercased()))
    }

    // MARK: Mapping

    /// HarperKit findings → suggestions, in the same shape `HarperMapper` gives the sidecar's: "Rule Name (Harper)"
    /// titles (the ignore key and `relaxSpelling` depend on them), Harper's lint kind for the category, and the best fix
    /// first. Spelling candidates are cleaned and re-ranked (`SpellingChoice`: "wi" → "we", not "win").
    static func suggestions(from findings: [HarperFinding], in text: String) -> [WritingSuggestion] {
        let nsText = text as NSString
        return findings.compactMap { finding in
            var range = finding.nsRange
            guard range.length > 0, NSMaxRange(range) <= nsText.length else { return nil }
            var original = nsText.substring(with: range)
            let isSpelling = finding.rule == "SpellCheck"
            var replacements: [String]
            if finding.suggestions.first?.kind == .remove {
                // Take the space before the word along, so removing it does not leave two spaces.
                if range.location > 0, nsText.character(at: range.location - 1) == 0x20 {
                    range = NSRange(location: range.location - 1, length: range.length + 1)
                    original = nsText.substring(with: range)
                }
                replacements = [""]
            } else {
                replacements = finding.suggestions.compactMap { suggestion in
                    switch suggestion.kind {
                    case .replace: suggestion.text
                    case .insertAfter: original + suggestion.text
                    case .remove: nil
                    }
                }
                if isSpelling {
                    replacements = SpellingChoice.rerank(SpellingChoice.preferringUndoubled(SpellingChoice.cleaned(replacements, for: original), for: original), for: original)
                } else {
                    var seen: Set<String> = []
                    replacements = replacements.filter { $0 != original && seen.insert($0).inserted }
                }
            }
            let best = replacements.first
            let alternatives = isSpelling ? SpellingChoice.alternatives(replacements, for: original, besides: best)
                                          : Array(replacements.dropFirst())
            return WritingSuggestion(kind: HarperMapper.kind(rule: finding.rule, lintKind: finding.kind),
                                     title: HarperMapper.title(for: finding.rule),
                                     explanation: HarperMapper.explanation(finding.message, replacement: best, alternatives: alternatives),
                                     original: original, replacement: best, range: range, isSpelling: isSpelling)
        }
    }
}
#endif

import Foundation

/// What a finding is about. Each kind has a shape and a colour in the keyboard's review mode.
public enum IssueKind: String, CaseIterable, Sendable {
    case spelling = "Spelling"
    case grammar = "Grammar"
    case style = "Style"

    /// The same three kinds as the rest of the app, for their colours.
    public var job: WritingSuggestion.Job {
        switch self {
        case .spelling: .spelling
        case .grammar: .grammar
        case .style: .style
        }
    }
}

/// Which layer found an issue. The raw value is the merge priority: lower wins where ranges overlap.
public enum IssueSource: Int, Comparable, Sendable {
    case harper = 0
    case systemSpelling = 1
    case rules = 2
    case appleIntelligence = 3

    public static func < (lhs: IssueSource, rhs: IssueSource) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// One finding in the text a keyboard collected. `range` is UTF-16, into that collected text.
public struct ReviewIssue: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let kind: IssueKind
    public let source: IssueSource
    public var range: NSRange
    public let original: String
    /// nil when the engine only flags the text. An empty string means "delete the text".
    public let replacement: String?
    public let message: String
    /// Other fixes the user can pick instead of `replacement`, best first (spelling candidates).
    public let alternatives: [String]

    public init(id: UUID = UUID(), kind: IssueKind, source: IssueSource, range: NSRange, original: String, replacement: String?, message: String, alternatives: [String] = []) {
        self.id = id; self.kind = kind; self.source = source; self.range = range
        self.original = original; self.replacement = replacement; self.message = message; self.alternatives = alternatives
    }

    /// Stable across re-checks, so an ignored issue stays ignored when the text is checked again. A spelling key
    /// leaves the fix out: ignoring it means "this word is fine", whichever candidate an engine ranks first.
    public var ignoreKey: String {
        kind == .spelling ? "\(kind.rawValue)|\(original.lowercased())" : "\(kind.rawValue)|\(original.lowercased())|\(replacement ?? "")"
    }

    /// The same issue with `replacement` as the fix; the old fix becomes the first alternative.
    public func choosing(_ replacement: String) -> ReviewIssue {
        let others = SpellingChoice.alternatives([self.replacement ?? ""] + alternatives, for: original, besides: replacement)
        return ReviewIssue(id: id, kind: kind, source: source, range: range, original: original, replacement: replacement, message: message, alternatives: others)
    }

    /// `message` for people: engine markup such as Harper's backticks becomes curly quotes.
    public var displayMessage: String {
        var result = ""
        var open = true
        for character in message {
            if character == "`" { result.append(open ? "“" : "”"); open.toggle() } else { result.append(character) }
        }
        return result
    }

    /// UTF-16 length change if this issue's fix is applied.
    public var lengthDelta: Int { (replacement?.utf16.count ?? range.length) - range.length }

    /// The issue as the older suggestion type, for callers that still use `WritingSuggestion`.
    public init(_ suggestion: WritingSuggestion, source: IssueSource) {
        let kind: IssueKind
        switch suggestion.kind {
        case .correctness: kind = suggestion.isSpelling ? .spelling : .grammar
        case .clarity, .delivery, .style: kind = .style
        }
        self.init(kind: kind, source: source, range: suggestion.range, original: suggestion.original,
                  replacement: suggestion.replacement, message: suggestion.explanation)
    }
}

public enum IssueMerge {
    /// Lists in priority order (Harper, then system spelling, then rules, then AI). A finding is dropped when its
    /// range overlaps one already kept. The result is sorted by position.
    public static func merge(_ lists: [[ReviewIssue]]) -> [ReviewIssue] {
        var kept: [ReviewIssue] = []
        for list in lists {
            let ordered = list.sorted { ($0.source, $0.range.location) < ($1.source, $1.range.location) }
            for issue in ordered where !kept.contains(where: { overlaps($0.range, issue.range) }) {
                kept.append(issue)
            }
        }
        return kept.sorted { ($0.range.location, $0.range.length) < ($1.range.location, $1.range.length) }
    }

    static func overlaps(_ a: NSRange, _ b: NSRange) -> Bool {
        if a.location == b.location { return true }
        return NSIntersectionRange(a, b).length > 0
    }
}

public enum IssueShift {
    /// The issues that remain after `fixed` was applied: the fixed issue and any that overlapped it are gone,
    /// and those after it move by the change in length.
    public static func afterFix(_ issues: [ReviewIssue], fixed: ReviewIssue) -> [ReviewIssue] {
        let delta = fixed.lengthDelta
        let fixedEnd = NSMaxRange(fixed.range)
        return issues.compactMap { issue in
            if issue.id == fixed.id || IssueMerge.overlaps(issue.range, fixed.range) { return nil }
            var moved = issue
            if issue.range.location >= fixedEnd { moved.range.location += delta }
            return moved
        }
    }

    /// Caret position after a fix. A caret inside the fixed range lands at the end of the replacement.
    public static func caretAfterFix(_ caret: Int, fixed: ReviewIssue) -> Int {
        let end = NSMaxRange(fixed.range)
        if caret >= end { return caret + fixed.lengthDelta }
        if caret > fixed.range.location { return end + fixed.lengthDelta }
        return caret
    }
}

/// The sentence around an issue, split so a card can strike the wrong text and bold the fix.
public struct IssueContext: Equatable, Sendable {
    public var lead: String
    public var wrong: String
    public var tail: String

    public init(lead: String, wrong: String, tail: String) { self.lead = lead; self.wrong = wrong; self.tail = tail }

    /// At most about `radius` characters either side of the issue, cut at word boundaries and marked with "…".
    public static func make(text: String, issue: ReviewIssue, radius: Int = 48) -> IssueContext {
        let ns = text as NSString
        guard NSMaxRange(issue.range) <= ns.length else { return IssueContext(lead: "", wrong: issue.original, tail: "") }
        let sentence = WritingEngine.sentenceRange(containing: issue.range, in: text)
        var start = max(sentence.location, issue.range.location - radius)
        var end = min(NSMaxRange(sentence), NSMaxRange(issue.range) + radius)
        if start > sentence.location { start = wordStart(after: start, in: ns, limit: issue.range.location) }
        if end < NSMaxRange(sentence) { end = wordEnd(before: end, in: ns, limit: NSMaxRange(issue.range)) }
        var lead = ns.substring(with: NSRange(location: start, length: issue.range.location - start))
        var tail = ns.substring(with: NSRange(location: NSMaxRange(issue.range), length: max(0, end - NSMaxRange(issue.range))))
        if start > sentence.location { lead = "…" + lead }
        if end < NSMaxRange(sentence) { tail += "…" }
        return IssueContext(lead: lead.replacingOccurrences(of: "\n", with: " "), wrong: issue.original, tail: tail.replacingOccurrences(of: "\n", with: " "))
    }

    private static func wordStart(after index: Int, in text: NSString, limit: Int) -> Int {
        var i = index
        while i < limit, !isSpace(text.character(at: i - 1)) { i += 1 }
        return i
    }

    private static func wordEnd(before index: Int, in text: NSString, limit: Int) -> Int {
        var i = index
        while i > limit, !isSpace(text.character(at: i)) { i -= 1 }
        return i
    }

    private static func isSpace(_ unit: unichar) -> Bool {
        Unicode.Scalar(unit).map { CharacterSet.whitespacesAndNewlines.contains($0) } ?? false
    }
}

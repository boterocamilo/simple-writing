import Foundation

/// Picks the fix for a misspelled word when engines rank the candidates badly.
///
/// Harper ranks by spelling distance plus a small context model. For very short typos that model often prefers a
/// rarer word: "Can wi meet" gives "win" before "we". A typo of two or three letters is far more likely to be one of
/// the most common English words, so `rerank` moves such a word to the front. Apple Intelligence, which reads the
/// whole sentence, can overrule the choice later through `preferred(byAI:replacement:for:)`.
public enum SpellingChoice {
    /// The most frequent English words, most frequent first.
    static let commonWords: [String] = [
        "the", "of", "and", "to", "a", "in", "is", "it", "you", "that", "he", "was", "for", "on", "are", "with", "as",
        "i", "his", "they", "be", "at", "one", "have", "this", "from", "or", "had", "by", "not", "but", "what", "all",
        "were", "we", "when", "your", "can", "said", "there", "an", "each", "which", "she", "do", "how", "their", "if",
        "will", "up", "other", "about", "out", "many", "then", "them", "these", "so", "some", "her", "would", "make",
        "like", "him", "into", "time", "has", "look", "two", "more", "go", "see", "no", "way", "could", "my", "than",
        "been", "who", "its", "now", "did", "get", "come", "made", "may", "me", "our", "us", "am", "just", "know",
        "want", "here", "also", "very", "well", "good", "new", "any", "should", "where", "why", "yes", "too", "off",
        "own", "say", "got", "let", "put", "ask", "few", "use", "day"
    ]

    private static let rank: [String: Int] = {
        var ranks: [String: Int] = [:]
        for (index, word) in commonWords.enumerated() where ranks[word] == nil { ranks[word] = index }
        return ranks
    }()

    /// Longest typo (in letters) the common-word rule applies to. Longer typos are left to the engine: with three
    /// letters the rule already picks "new" for "ned" where "need" was meant.
    static let shortWordLimit = 2

    /// `candidates` with a common word moved to the front, for one narrow, frequent failure: a two-letter typo where
    /// the engine's first choice adds a letter ("wi" → "win") while a very common word of the same length is one
    /// substitution or swap away ("we"). Contractions ("I'm" for "im") and common first choices are kept. Among
    /// several common words the engine's order decides. Otherwise `candidates` comes back unchanged.
    public static func rerank(_ candidates: [String], for original: String) -> [String] {
        let typo = original.lowercased()
        guard let first = candidates.first, typo.count <= shortWordLimit, typo.allSatisfy(\.isLetter) else { return candidates }
        let lead = first.lowercased()
        guard rank[lead] == nil, !lead.contains("'"), !lead.contains("’"), lead.count > typo.count else { return candidates }
        guard let index = candidates.indices.first(where: { index in
            let word = candidates[index].lowercased()
            return rank[word] != nil && word.count == typo.count && editDistance(typo, word) == 1
        }) else { return candidates }
        var result = candidates
        result.insert(result.remove(at: index), at: 0)
        return result
    }

    /// `candidates` with the one that only drops a doubled letter moved to the front, in any
    /// language: a held or bounced key ("Hoola" → "Hola", "Thhe" → "The") is a far likelier slip
    /// than a different word ("Holla"). Otherwise `candidates` comes back unchanged.
    public static func preferringUndoubled(_ candidates: [String], for original: String) -> [String] {
        let typo = Array(original.lowercased())
        guard typo.count >= 3 else { return candidates }
        var undoubled: Set<String> = []
        for index in 1..<typo.count where typo[index] == typo[index - 1] && typo[index].isLetter {
            var shorter = typo
            shorter.remove(at: index)
            undoubled.insert(String(shorter))
        }
        guard !undoubled.isEmpty, let match = candidates.firstIndex(where: { undoubled.contains($0.lowercased()) }), match > 0 else {
            return candidates
        }
        var result = candidates
        result.insert(result.remove(at: match), at: 0)
        return result
    }

    /// The word in an Apple Intelligence fix that corrects `word`, when the fix rewrote more than
    /// that word ("Hoola que mas mi querisa" → "Hola, ¿qué más, mi querida?" gives "Hola" for
    /// "Hoola" and "querida" for "querisa"). The closest word wins, at most two edits away, and only
    /// when no other word is as close. `nil` when the fix keeps `word` as it is, since the model
    /// then thinks it is right. The result takes `word`'s capitalisation.
    public static func aiWord(for word: String, in aiReplacement: String) -> String? {
        let typo = word.lowercased()
        let words = aiReplacement.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" }).map(String.init)
        guard !words.contains(where: { $0.lowercased() == typo }) else { return nil }
        let scored = words.map { ($0, editDistance(typo, $0.lowercased())) }.filter { $0.1 <= 2 }
        guard let best = scored.min(by: { $0.1 < $1.1 }),
              scored.filter({ $0.1 == best.1 && $0.0.lowercased() != best.0.lowercased() }).isEmpty else { return nil }
        return matchingCase(best.0, like: word)
    }

    /// `candidate` capitalised like `word` where that is clear: "HOLA" for "HOOLA", "Hola" for
    /// "Hoola". Otherwise as the model wrote it, which keeps "Thursday" capitalised for "thursda".
    static func matchingCase(_ candidate: String, like word: String) -> String {
        if word.count > 1, word == word.uppercased(), word != word.lowercased() { return candidate.uppercased() }
        if let first = word.first, first.isUppercase { return candidate.prefix(1).uppercased() + candidate.dropFirst() }
        return candidate
    }

    /// The candidates worth offering for `original`: no repeats (ignoring case), not `original` itself, and no
    /// case-only variant of it ("WI" for "wi") unless nothing else is left.
    public static func cleaned(_ candidates: [String], for original: String) -> [String] {
        let typo = original.lowercased()
        var seen: Set<String> = []
        var result: [String] = []
        var caseOnly: [String] = []
        for candidate in candidates where !candidate.isEmpty && candidate != original {
            let key = candidate.lowercased()
            guard seen.insert(key).inserted else { continue }
            if key == typo { caseOnly.append(candidate) } else { result.append(candidate) }
        }
        return result.isEmpty ? caseOnly : result
    }

    /// The other fixes to offer next to `fix`: cleaned, without `fix`, and without case-only variants of `original`.
    public static func alternatives(_ candidates: [String], for original: String, besides fix: String?) -> [String] {
        let typo = original.lowercased(), chosen = fix?.lowercased()
        return cleaned(candidates, for: original).filter { $0.lowercased() != typo && $0.lowercased() != chosen }
    }

    /// The single-word fix Apple Intelligence chose for `word`, if its finding (`aiOriginal` → `aiReplacement`)
    /// changes exactly that word. "Can wi meet" → "Can we meet" gives "we" for "wi", with `offset` 4: where the word
    /// starts inside `aiOriginal`, in UTF-16.
    public static func preferred(byAI aiOriginal: String, replacement aiReplacement: String, for word: String) -> (word: String, offset: Int)? {
        let before = tokens(aiOriginal)
        let after = tokens(aiReplacement)
        guard before.count == after.count, !before.isEmpty else { return nil }
        let changed = zip(before, after).enumerated().filter { $0.element.0.text != $0.element.1.text }
        guard changed.count == 1, let pair = changed.first?.element else { return nil }
        let old = trimmed(pair.0.text), new = trimmed(pair.1.text)
        guard old == word, new.contains(where: \.isLetter), new != word,
              let inner = pair.0.text.range(of: old) else { return nil }
        let lead = pair.0.text[pair.0.text.startIndex..<inner.lowerBound].utf16.count
        return (new, pair.0.offset + lead)
    }

    /// Apple Intelligence reads the whole sentence, so where it fixes a word another engine flagged for spelling with
    /// a different fix ("Can wi meet" → "Can we meet" where Harper offered "win"), its word becomes the fix and the old
    /// one an alternative. The changed word must sit exactly at the issue, so a repeated typo inside one finding is not
    /// fixed twice. The AI finding itself is then dropped by the merge, since the ranges overlap.
    public static func applyingAIChoices(_ ai: [ReviewIssue], to issues: [ReviewIssue]) -> [ReviewIssue] {
        issues.map { issue in
            guard issue.kind == .spelling, let current = issue.replacement else { return issue }
            for finding in ai where NSIntersectionRange(finding.range, issue.range).length == issue.range.length {
                guard let fix = finding.replacement else { continue }
                if let choice = preferred(byAI: finding.original, replacement: fix, for: issue.original) {
                    // A one-word change: it must sit exactly at the issue.
                    guard finding.range.location + choice.offset == issue.range.location, choice.word != current else { continue }
                    return issue.choosing(choice.word)
                }
                // A rewrite of more than the word: take its closest word, in any language.
                if let word = aiWord(for: issue.original, in: fix), word != current {
                    return issue.choosing(word)
                }
            }
            return issue
        }
    }

    /// A longer Apple Intelligence fix that already contains a spelling fix replaces it: "Can meet wi" → "Can we meet"
    /// holds Harper's "we" for "wi", and fixes the word order too. Without this the merge keeps the earlier, smaller
    /// spelling fix and drops the combined one, because their ranges overlap. Returns `issues` without the absorbed ones.
    ///
    /// Absorbing is all or nothing, and only for a fix the merge will keep: every issue the fix overlaps must be a
    /// spelling issue it covers, and it must not overlap another Apple Intelligence fix that comes first. Otherwise a
    /// fix like "wi on Thursda" → "with you on Thursday" would take "Thursda" (it contains "Thursday"), then lose the
    /// merge to "wi" (it holds none of "we", "win", "wit"), and both cards would vanish.
    public static func absorbing(_ ai: [ReviewIssue], into issues: [ReviewIssue]) -> [ReviewIssue] {
        // Proposed: each AI fix that covers every issue it overlaps takes them (the first such fix, per issue).
        var absorber: [UUID: UUID] = [:]
        for finding in ai {
            let overlapped = issues.filter { IssueMerge.overlaps($0.range, finding.range) }
            guard !overlapped.isEmpty, overlapped.allSatisfy({ covers(finding, $0) }) else { continue }
            for issue in overlapped where absorber[issue.id] == nil { absorber[issue.id] = finding.id }
        }
        // Checked against the real merge: an issue whose absorbing fix does not survive comes back. The absorbed set only
        // shrinks, so this ends, and on return every absorbed issue's fix is in the merge result.
        while true {
            let kept = issues.filter { absorber[$0.id] == nil }
            let survivors = Set(IssueMerge.merge([kept, ai]).map(\.id))
            let lost = absorber.filter { !survivors.contains($0.value) }.map(\.key)
            if lost.isEmpty { return kept }
            for id in lost { absorber[id] = nil }
        }
    }

    /// Whether `finding` contains spelling issue `issue`, is longer, and its fix holds one of the issue's candidates.
    static func covers(_ finding: ReviewIssue, _ issue: ReviewIssue) -> Bool {
        guard issue.kind == .spelling, issue.source != .appleIntelligence, let fix = finding.replacement,
              finding.range.length > issue.range.length,
              NSIntersectionRange(finding.range, issue.range).length == issue.range.length else { return false }
        let candidates = Set(([issue.replacement].compactMap { $0 } + issue.alternatives).map { $0.lowercased() }.filter { !$0.isEmpty })
        let words = Set(fix.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" }).map(String.init))
        return !candidates.isDisjoint(with: words)
    }

    /// Whitespace-separated tokens with their UTF-16 offsets.
    private static func tokens(_ text: String) -> [(text: String, offset: Int)] {
        var result: [(String, Int)] = []
        var offset = 0
        var current = ""
        var start = 0
        for unit in text {
            if unit.isWhitespace {
                if !current.isEmpty { result.append((current, start)); current = "" }
            } else {
                if current.isEmpty { start = offset }
                current.append(unit)
            }
            offset += unit.utf16.count
        }
        if !current.isEmpty { result.append((current, start)) }
        return result
    }

    private static func trimmed(_ token: String) -> String {
        token.trimmingCharacters(in: .punctuationCharacters.subtracting(CharacterSet(charactersIn: "'’-")))
    }

    /// Optimal string alignment distance (Levenshtein plus adjacent swaps).
    static func editDistance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var table = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { table[i][0] = i }
        for j in 0...b.count { table[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                table[i][j] = min(table[i - 1][j] + 1, table[i][j - 1] + 1, table[i - 1][j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    table[i][j] = min(table[i][j], table[i - 2][j - 2] + 1)
                }
            }
        }
        return table[a.count][b.count]
    }
}

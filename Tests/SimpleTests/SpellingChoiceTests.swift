import Foundation
import Testing
@testable import SimpleCore

@Suite struct SpellingChoiceTests {
    // Harper 3.4 on "Can wi meet on Thursda" gives these, in this order (probe run, 2026-12-13).
    @Test func shortTypoPrefersTheCommonWord() {
        #expect(SpellingChoice.rerank(["win", "we", "wig", "WI"], for: "wi") == ["we", "win", "wig", "WI"])
    }

    @Test func keepsTheEngineOrderWhenItsFirstChoiceIsAlreadyCommon() {
        #expect(SpellingChoice.rerank(["the", "tea", "ten"], for: "teh") == ["the", "tea", "ten"])
        #expect(SpellingChoice.rerank(["to", "it", "of"], for: "ot") == ["to", "it", "of"])
    }

    @Test func leavesLongerWordsAlone() {
        #expect(SpellingChoice.rerank(["Thursday", "Thursdays", "Thurs"], for: "Thursda") == ["Thursday", "Thursdays", "Thurs"])
        #expect(SpellingChoice.rerank(["wine", "wise", "wipe"], for: "wiee") == ["wine", "wise", "wipe"])
    }

    @Test func onlyPromotesACommonWordOneEditAway() {
        // "the" is common but two edits from "wi".
        #expect(SpellingChoice.rerank(["win", "the"], for: "wi") == ["win", "the"])
    }

    @Test func theEngineOrderDecidesAmongCommonCandidates() {
        // "me" and "we" are both common and one edit from "ue"; the engine ranked "me" higher.
        #expect(SpellingChoice.rerank(["uex", "me", "we"], for: "ue") == ["me", "uex", "we"])
    }

    // Cases from the review of the first version, which reranked three-letter typos too.
    @Test func threeLetterTyposKeepTheEngineChoice() {
        #expect(SpellingChoice.rerank(["need", "new", "nod"], for: "ned") == ["need", "new", "nod"])
        #expect(SpellingChoice.rerank(["free", "are", "fry"], for: "fre") == ["free", "are", "fry"])
        #expect(SpellingChoice.rerank(["what", "was", "want"], for: "wat") == ["what", "was", "want"])
    }

    @Test func contractionsStayFirst() {
        #expect(SpellingChoice.rerank(["I'm", "in", "him"], for: "im") == ["I'm", "in", "him"])
        #expect(SpellingChoice.rerank(["I’d", "is", "it"], for: "id") == ["I’d", "is", "it"])
    }

    @Test func onlySameLengthCommonWordsAreLiftedOverALongerFirstChoice() {
        // The engine's first choice "ow" is as long as "oe" (a substitution itself), so it is kept.
        #expect(SpellingChoice.rerank(["ow", "on"], for: "oe") == ["ow", "on"])
        // "ode" adds a letter; "on" is common, as long as "oe" and one edit away: lifted.
        #expect(SpellingChoice.rerank(["ode", "on"], for: "oe") == ["on", "ode"])
        // "one" is common but longer, so it is not what gets lifted.
        #expect(SpellingChoice.rerank(["ode", "one"], for: "oe") == ["ode", "one"])
    }

    @Test func cleaningDropsRepeatsTheOriginalAndCaseOnlyVariants() {
        #expect(SpellingChoice.cleaned(["win", "we", "Win", "wi", "", "WI"], for: "wi") == ["win", "we"])
        // A case-only fix is kept when it is the only one ("uk" → "UK").
        #expect(SpellingChoice.cleaned(["UK"], for: "uk") == ["UK"])
        #expect(SpellingChoice.alternatives(["we", "win", "wig", "WI"], for: "wi", besides: "we") == ["win", "wig"])
        #expect(SpellingChoice.alternatives(["UK"], for: "uk", besides: "UK") == [])
    }

    @Test func keepsCapitalisedCandidatesAsTheyAre() {
        #expect(SpellingChoice.rerank(["Win", "We"], for: "Wi") == ["We", "Win"])
    }

    @Test func handlesEmptyAndNonLetterInput() {
        #expect(SpellingChoice.rerank([], for: "wi") == [])
        #expect(SpellingChoice.rerank(["4u", "we"], for: "4u") == ["4u", "we"])
    }

    @Test func editDistanceCountsSwapsAsOne() {
        #expect(SpellingChoice.editDistance("teh", "the") == 1)
        #expect(SpellingChoice.editDistance("wi", "we") == 1)
        #expect(SpellingChoice.editDistance("wi", "win") == 1)
        #expect(SpellingChoice.editDistance("", "abc") == 3)
        #expect(SpellingChoice.editDistance("kitten", "sitting") == 3)
    }

    // MARK: Apple Intelligence

    @Test func aiWordIsTakenFromAOneWordChange() {
        #expect(SpellingChoice.preferred(byAI: "wi", replacement: "we", for: "wi")?.word == "we")
        let inSentence = SpellingChoice.preferred(byAI: "Can wi meet", replacement: "Can we meet", for: "wi")
        #expect(inSentence?.word == "we")
        #expect(inSentence?.offset == 4)
        #expect(SpellingChoice.preferred(byAI: "wi,", replacement: "we,", for: "wi")?.word == "we")
        #expect(SpellingChoice.preferred(byAI: "(wi", replacement: "(we", for: "wi")?.offset == 1)
    }

    @Test func aiRewritesOfMoreThanTheWordAreNotUsed() {
        #expect(SpellingChoice.preferred(byAI: "Can wi meet", replacement: "Could we meet", for: "wi") == nil)
        #expect(SpellingChoice.preferred(byAI: "wi meet", replacement: "we can meet", for: "wi") == nil)
        #expect(SpellingChoice.preferred(byAI: "Can wi meet", replacement: "Can wi meet up", for: "wi") == nil)
        #expect(SpellingChoice.preferred(byAI: "meet", replacement: "see", for: "wi") == nil)
        #expect(SpellingChoice.preferred(byAI: "wi", replacement: "wi", for: "wi") == nil)
    }

    private func spelling(_ location: Int, _ original: String, _ replacement: String, alternatives: [String] = []) -> ReviewIssue {
        ReviewIssue(kind: .spelling, source: .harper, range: NSRange(location: location, length: (original as NSString).length),
                    original: original, replacement: replacement, message: "", alternatives: alternatives)
    }

    private func ai(_ location: Int, _ original: String, _ replacement: String) -> ReviewIssue {
        ReviewIssue(kind: .grammar, source: .appleIntelligence, range: NSRange(location: location, length: (original as NSString).length),
                    original: original, replacement: replacement, message: "")
    }

    @Test func aiChoiceBecomesTheFixAndTheOldFixAnAlternative() {
        let harper = spelling(4, "wi", "win", alternatives: ["we", "wig"])
        let updated = SpellingChoice.applyingAIChoices([ai(0, "Can wi meet", "Can we meet")], to: [harper])
        #expect(updated.count == 1)
        #expect(updated[0].id == harper.id)
        #expect(updated[0].replacement == "we")
        #expect(updated[0].alternatives == ["win", "wig"])
    }

    @Test func aiAgreeingOrElsewhereChangesNothing() {
        let harper = spelling(15, "Thursda", "Thursday")
        #expect(SpellingChoice.applyingAIChoices([ai(15, "Thursda", "Thursday")], to: [harper]) == [harper])
        #expect(SpellingChoice.applyingAIChoices([ai(0, "Can", "Could")], to: [harper]) == [harper])
        // A finding that covers only part of the word is not about this word.
        #expect(SpellingChoice.applyingAIChoices([ai(15, "Thurs", "Fri")], to: [harper]) == [harper])
    }

    @Test func aiChoiceOnlyAppliesToTheWordItChanged() {
        // "wi can wi": the model fixed only the first "wi", so the second keeps Harper's fix.
        let first = spelling(0, "wi", "win")
        let second = spelling(7, "wi", "win")
        let updated = SpellingChoice.applyingAIChoices([ai(0, "wi can wi", "we can wi")], to: [first, second])
        #expect(updated.map(\.replacement) == ["we", "win"])
    }

    @Test func aiDoesNotTouchGrammarOrStyleIssues() {
        let grammar = ReviewIssue(kind: .grammar, source: .harper, range: NSRange(location: 4, length: 2), original: "wi", replacement: "win", message: "")
        #expect(SpellingChoice.applyingAIChoices([ai(4, "wi", "we")], to: [grammar]) == [grammar])
    }
}

@Suite struct ReviewIssueChoiceTests {
    @Test func choosingSwapsTheFixAndKeepsTheRest() {
        let issue = ReviewIssue(kind: .spelling, source: .harper, range: NSRange(location: 4, length: 2), original: "wi",
                                replacement: "we", message: "m", alternatives: ["win", "wig"])
        let picked = issue.choosing("wig")
        #expect(picked.id == issue.id)
        #expect(picked.range == issue.range)
        #expect(picked.replacement == "wig")
        #expect(picked.alternatives == ["we", "win"])
        #expect(issue.choosing("we") == ReviewIssue(id: issue.id, kind: .spelling, source: .harper, range: issue.range, original: "wi",
                                                    replacement: "we", message: "m", alternatives: ["win", "wig"]))
    }

    @Test func spellingIgnoreKeyDoesNotDependOnTheFix() {
        let a = ReviewIssue(kind: .spelling, source: .harper, range: NSRange(location: 0, length: 2), original: "Wi", replacement: "win", message: "")
        #expect(a.ignoreKey == a.choosing("we").ignoreKey)
        let grammar = ReviewIssue(kind: .grammar, source: .harper, range: NSRange(location: 0, length: 2), original: "a", replacement: "an", message: "")
        #expect(grammar.ignoreKey.hasSuffix("|an"))
    }

    @Test func displayMessageTurnsBackticksIntoQuotes() {
        let issue = ReviewIssue(kind: .spelling, source: .harper, range: NSRange(location: 0, length: 2), original: "wi", replacement: "we",
                                message: "Did you mean to spell `wi` this way?")
        #expect(issue.displayMessage == "Did you mean to spell “wi” this way?")
        let plain = ReviewIssue(kind: .grammar, source: .rules, range: NSRange(location: 0, length: 1), original: "a", replacement: nil, message: "No marks here.")
        #expect(plain.displayMessage == "No marks here.")
    }
}

@Suite struct AbsorbingTests {
    private func issue(_ kind: IssueKind, _ source: IssueSource, _ location: Int, _ original: String, _ replacement: String, alternatives: [String] = []) -> ReviewIssue {
        ReviewIssue(kind: kind, source: source, range: NSRange(location: location, length: (original as NSString).length),
                    original: original, replacement: replacement, message: "", alternatives: alternatives)
    }

    // From the device screenshot, 2026-12-13: "Can meet wi on Thursda".
    @Test func aCombinedFixReplacesTheSpellingFixItContains() {
        let wi = issue(.spelling, .harper, 9, "wi", "we", alternatives: ["win", "wit"])
        let thursda = issue(.spelling, .systemSpelling, 15, "Thursda", "Thursday")
        let order = issue(.grammar, .appleIntelligence, 4, "meet wi", "we meet")
        let kept = SpellingChoice.absorbing([order], into: [wi, thursda])
        #expect(kept == [thursda])
        let merged = IssueMerge.merge([kept, [order]])
        #expect(merged.map(\.original) == ["meet wi", "Thursda"])
    }

    @Test func anAlternativeCountsToo() {
        let wi = issue(.spelling, .harper, 9, "wi", "win", alternatives: ["we"])
        #expect(SpellingChoice.absorbing([issue(.grammar, .appleIntelligence, 4, "meet wi", "we meet")], into: [wi]).isEmpty)
    }

    @Test func unrelatedOrSmallerFindingsAbsorbNothing() {
        let wi = issue(.spelling, .harper, 9, "wi", "we")
        // A fix that does not contain any of the spelling candidates leaves the spelling card alone.
        #expect(SpellingChoice.absorbing([issue(.grammar, .appleIntelligence, 4, "meet wi", "see them")], into: [wi]) == [wi])
        // Same size (a one-word AI fix) is `applyingAIChoices`' job, not this one.
        #expect(SpellingChoice.absorbing([issue(.grammar, .appleIntelligence, 9, "wi", "we")], into: [wi]) == [wi])
        // Elsewhere in the text.
        #expect(SpellingChoice.absorbing([issue(.grammar, .appleIntelligence, 20, "on Thursday", "Thursday")], into: [wi]) == [wi])
        // Grammar issues are never absorbed.
        let grammar = issue(.grammar, .harper, 9, "wi", "we")
        #expect(SpellingChoice.absorbing([issue(.grammar, .appleIntelligence, 4, "meet wi", "we meet")], into: [grammar]) == [grammar])
    }
}

@Suite struct AbsorbingIsAllOrNothingTests {
    private func issue(_ kind: IssueKind, _ source: IssueSource, _ location: Int, _ original: String, _ replacement: String, alternatives: [String] = []) -> ReviewIssue {
        ReviewIssue(kind: kind, source: source, range: NSRange(location: location, length: (original as NSString).length),
                    original: original, replacement: replacement, message: "", alternatives: alternatives)
    }
    private var wi: ReviewIssue { issue(.spelling, .harper, 9, "wi", "we", alternatives: ["win", "wit"]) }
    private var thursda: ReviewIssue { issue(.spelling, .systemSpelling, 15, "Thursda", "Thursday") }

    /// "Can meet wi on Thursda": the device showed only "wi" (2026-12-13).
    @Test func aFixThatCannotWinTakesNothing() {
        let wi = wi, thursda = thursda
        let reading = issue(.grammar, .appleIntelligence, 9, "wi on Thursda", "with you on Thursday")
        let kept = SpellingChoice.absorbing([reading], into: [wi, thursda])
        #expect(kept == [wi, thursda])
        #expect(IssueMerge.merge([kept, [reading]]).map(\.original) == ["wi", "Thursda"])
    }

    @Test func aFixCoveringEverythingItTouchesTakesAll() {
        let whole = issue(.grammar, .appleIntelligence, 4, "meet wi on Thursda", "we meet on Thursday?")
        let kept = SpellingChoice.absorbing([whole], into: [wi, thursda])
        #expect(kept.isEmpty)
        #expect(IssueMerge.merge([kept, [whole]]).map(\.original) == ["meet wi on Thursda"])
    }

    @Test func overlappingAIFixesOnlyTheFirstCounts() {
        let thursda = thursda
        let first = issue(.grammar, .appleIntelligence, 4, "meet wi", "meet with")      // holds none of wi's candidates
        let second = issue(.grammar, .appleIntelligence, 9, "wi on Thursda", "we on Thursday")
        // `second` would cover both, but it overlaps `first`, which the merge keeps ahead of it.
        let kept = SpellingChoice.absorbing([second, first], into: [wi, thursda])
        #expect(kept.count == 2)
        #expect(kept.contains(thursda))
    }
}

/// The third device report: "Hoola que mas mi querisa" (Spanish) offered "Holla", and Apple
/// Intelligence's whole-sentence fix was dropped.
@Suite struct AnyLanguageChoiceTests {
    @Test func aDoubledLetterIsTheLikelySlip() {
        #expect(SpellingChoice.preferringUndoubled(["Holla", "Hola"], for: "Hoola") == ["Hola", "Holla"])
        #expect(SpellingChoice.preferringUndoubled(["Then", "The"], for: "Thhe") == ["The", "Then"])
        #expect(SpellingChoice.preferringUndoubled(["need", "new"], for: "ned") == ["need", "new"], "no doubled letter: unchanged")
        #expect(SpellingChoice.preferringUndoubled(["coffee"], for: "cofee") == ["coffee"])
    }

    @Test func theClosestWordOfARewriteFixesTheTypo() {
        let fix = "Hola, ¿qué más, mi querida?"
        #expect(SpellingChoice.aiWord(for: "Hoola", in: fix) == "Hola")
        #expect(SpellingChoice.aiWord(for: "querisa", in: fix) == "querida")
        #expect(SpellingChoice.aiWord(for: "mi", in: fix) == nil, "kept as it is: the model thinks it is right")
        #expect(SpellingChoice.aiWord(for: "wi", in: "Can we meet on Thursday") == "we")
        #expect(SpellingChoice.aiWord(for: "Thursda", in: "Can we meet on Thursday") == "Thursday")
        #expect(SpellingChoice.aiWord(for: "HOOLA", in: "hola amigo") == "HOLA")
        #expect(SpellingChoice.aiWord(for: "xyzzy", in: "Hola amigo") == nil, "nothing close enough")
    }

    private func issue(_ location: Int, _ original: String, _ replacement: String, _ alternatives: [String]) -> ReviewIssue {
        ReviewIssue(kind: .spelling, source: .systemSpelling, range: NSRange(location: location, length: (original as NSString).length),
                    original: original, replacement: replacement, message: "", alternatives: alternatives)
    }

    @Test func aWholeSentenceFixChoosesTheWordsAndThenTakesTheirPlace() {
        let text = "Hoola que mas mi querisa"
        let hoola = issue(0, "Hoola", "Holla", ["Hola"])
        let querisa = issue(17, "querisa", "quería", ["quieras"])
        let fix = ReviewIssue(kind: .grammar, source: .appleIntelligence, range: NSRange(location: 0, length: (text as NSString).length),
                              original: text, replacement: "Hola, ¿qué más, mi querida?", message: "")
        let chosen = SpellingChoice.applyingAIChoices([fix], to: [hoola, querisa])
        #expect(chosen.map(\.replacement) == ["Hola", "querida"])
        #expect(chosen[0].alternatives.contains("Holla"))
        // Both spelling fixes now sit inside the AI fix, so it covers them and replaces both cards.
        let kept = SpellingChoice.absorbing([fix], into: chosen)
        #expect(kept.isEmpty)
        #expect(IssueMerge.merge([kept, [fix]]).map(\.id) == [fix.id])
    }
}

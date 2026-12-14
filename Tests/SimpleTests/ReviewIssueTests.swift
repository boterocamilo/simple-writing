import Foundation
import Testing
import SimpleCore

@Suite struct ReviewIssueTests {
    private func issue(_ source: IssueSource, _ location: Int, _ length: Int, original: String = "x", replacement: String? = "y", kind: IssueKind = .spelling) -> ReviewIssue {
        ReviewIssue(kind: kind, source: source, range: NSRange(location: location, length: length), original: original, replacement: replacement, message: "")
    }

    @Test func harperBeatsRulesBeatsAIOnTheSameRange() {
        let harper = issue(.harper, 4, 3, original: "teh", replacement: "the")
        let rule = issue(.rules, 4, 3, original: "teh", replacement: "tea")
        let ai = issue(.appleIntelligence, 2, 6, original: "a teh x", replacement: "z")
        let merged = IssueMerge.merge([[harper], [rule], [ai]])
        #expect(merged.map(\.source) == [.harper])
    }

    @Test func nonOverlappingFindingsAllSurviveSortedByPosition() {
        let merged = IssueMerge.merge([[issue(.harper, 20, 3)], [issue(.rules, 0, 4)], [issue(.appleIntelligence, 8, 2)]])
        #expect(merged.map(\.range.location) == [0, 8, 20])
    }

    @Test func touchingRangesDoNotOverlap() {
        let merged = IssueMerge.merge([[issue(.harper, 0, 3)], [issue(.rules, 3, 3)]])
        #expect(merged.count == 2)
    }

    @Test func fixShiftsLaterRangesByTheLengthDelta() {
        let fixed = issue(.harper, 2, 8, original: "recieved", replacement: "received")
        #expect(fixed.lengthDelta == 0)
        let growing = issue(.harper, 0, 2, original: "im", replacement: "I'm")
        let later = issue(.rules, 10, 4)
        let earlier = issue(.rules, 0, 0 + 0)
        let remaining = IssueShift.afterFix([later, growing], fixed: growing)
        #expect(remaining.count == 1)
        #expect(remaining[0].range.location == 11)
        #expect(IssueShift.afterFix([earlier], fixed: issue(.harper, 5, 2, replacement: "")).first?.range.location == 0)
    }

    @Test func fixDropsIssuesThatOverlapIt() {
        let fixed = issue(.harper, 5, 4)
        let overlapping = issue(.rules, 7, 5)
        #expect(IssueShift.afterFix([overlapping], fixed: fixed).isEmpty)
    }

    @Test func deletingShrinksLaterRanges() {
        let fixed = issue(.harper, 5, 4, original: "very", replacement: "")
        let later = issue(.rules, 12, 3)
        #expect(IssueShift.afterFix([later], fixed: fixed)[0].range.location == 8)
    }

    @Test func caretFollowsTheFix() {
        let fixed = issue(.harper, 5, 4, original: "abcd", replacement: "x")
        #expect(IssueShift.caretAfterFix(30, fixed: fixed) == 27)
        #expect(IssueShift.caretAfterFix(2, fixed: fixed) == 2)
        #expect(IssueShift.caretAfterFix(7, fixed: fixed) == 6)
    }

    @Test func ignoreKeyIsStableAcrossRanges() {
        #expect(issue(.harper, 1, 3, original: "Teh").ignoreKey == issue(.rules, 40, 3, original: "teh").ignoreKey)
    }
}

@Suite struct IssueContextTests {
    @Test func shortSentenceIsShownWhole() {
        let text = "Can we met on thursday? I want it."
        let range = (text as NSString).range(of: "met")
        let issue = ReviewIssue(kind: .grammar, source: .harper, range: range, original: "met", replacement: "meet", message: "")
        let context = IssueContext.make(text: text, issue: issue)
        #expect(context == IssueContext(lead: "Can we ", wrong: "met", tail: " on thursday?"))
    }

    @Test func longSentenceIsCutAtWordBoundaries() {
        let text = String(repeating: "alpha beta gamma ", count: 10) + "teh " + String(repeating: "delta epsilon ", count: 10) + "end."
        let range = (text as NSString).range(of: "teh")
        let issue = ReviewIssue(kind: .spelling, source: .harper, range: range, original: "teh", replacement: "the", message: "")
        let context = IssueContext.make(text: text, issue: issue, radius: 30)
        #expect(context.lead.hasPrefix("…"))
        #expect(context.tail.hasSuffix("…"))
        #expect(context.lead.count < 40 && context.tail.count < 40)
        #expect(!context.lead.dropFirst().hasPrefix("lpha") && !context.lead.hasPrefix("…lpha"))
    }
}

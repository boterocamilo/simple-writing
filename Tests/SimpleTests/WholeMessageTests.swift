import Foundation
import Testing
import SimpleCore

@MainActor
@Suite struct WholeMessageTests {
    private let message = "Can we met on thursday? I realy want to go though it before we sends it.\nThanks a lot, see you soon. 😀 Bye now."

    private func collect(_ proxy: FakeTextProxy, limit: Int = WholeMessageReader.maxCharacters) async -> WholeMessageReader.Result {
        await WholeMessageReader(maxCharacters: limit).collect(from: proxy, settle: {})
    }

    @Test func shortFieldNeedsNoWalking() async {
        let proxy = FakeTextProxy(text: "Hello there", window: 100)
        let result = await collect(proxy)
        #expect(result.snapshot.text == "Hello there")
        #expect(result.snapshot.caret == 11)
    }

    @Test func collectsTheWholeFieldAndRestoresTheCaret() async {
        for caret in [message.count, 0, 25, 60] {
            let proxy = FakeTextProxy(text: message, caret: caret, window: 20)
            let result = await collect(proxy)
            #expect(result.snapshot.text == message)
            #expect((result.snapshot.text as NSString).substring(to: result.snapshot.caret) == String(message.prefix(caret)))
            #expect(proxy.caret == caret)
            #expect(result.caretRestored)
            #expect(!result.snapshot.isPartial)
        }
    }

    @Test func worksWhenTheHostCountsCharactersNotUTF16() async {
        let proxy = FakeTextProxy(text: message, caret: message.count - 3, window: 15, unit: .characters)
        let result = await collect(proxy)
        #expect(proxy.caret == message.count - 3)
        #expect(result.snapshot.text.hasSuffix("Bye now."))
    }

    @Test func crossesParagraphStartsWhereTheHostReturnsNothing() async {
        let text = "First paragraph here.\nSecond one follows.\nThird is last."
        let proxy = FakeTextProxy(text: text, caret: text.count, window: 100)
        proxy.stopsAtNewline = true
        let result = await collect(proxy)
        #expect(result.snapshot.text == text)
        #expect(proxy.caret == text.count)
    }

    @Test func respectsTheCharacterCap() async {
        let long = String(repeating: "word ", count: 600)
        let proxy = FakeTextProxy(text: long, window: 50)
        let result = await collect(proxy, limit: 1_000)
        #expect(result.snapshot.utf16Length < 1_200)
        #expect(result.snapshot.isPartial)
        #expect(proxy.caret == long.count)
    }

    @Test func stopsAtTheTimeLimitAndStillRestores() async {
        let long = String(repeating: "word ", count: 600)
        let proxy = FakeTextProxy(text: long, caret: 1_500, window: 50)
        var clock = Date(timeIntervalSince1970: 0)
        let result = await WholeMessageReader().collect(from: proxy, now: { clock = clock.addingTimeInterval(0.4); return clock }, settle: {})
        #expect(result.timedOut)
        #expect(proxy.caret == 1_500)
    }

    @Test func secureFieldsGiveNoText() async {
        let proxy = FakeTextProxy(text: "hunter2")
        proxy.secure = true
        let result = await collect(proxy)
        #expect(result.snapshot.isSecure)
        #expect(result.snapshot.text.isEmpty)
        #expect(proxy.adjustCalls == 0)
    }
}

@MainActor
@Suite struct FixApplierTests {
    private func issue(in text: String, word: String, replacement: String, nth: Int = 0) -> ReviewIssue {
        var range = NSRange(location: 0, length: 0)
        var search = NSRange(location: 0, length: (text as NSString).length)
        for _ in 0...nth {
            range = (text as NSString).range(of: word, options: [], range: search)
            search = NSRange(location: NSMaxRange(range), length: (text as NSString).length - NSMaxRange(range))
        }
        return ReviewIssue(kind: .spelling, source: .harper, range: range, original: word, replacement: replacement, message: "")
    }

    @Test func replacesAWordAndPutsTheCaretBack() async {
        let text = "I realy want to go. Thanks"
        let proxy = FakeTextProxy(text: text, window: 200)
        let fix = issue(in: text, word: "realy", replacement: "really")
        let outcome = await FixApplier().apply(fix, in: TextSnapshot(text: text, caret: text.utf16.count), using: proxy, settle: {})
        #expect(outcome == .applied)
        #expect(proxy.text == "I really want to go. Thanks")
        #expect(proxy.caret == proxy.text.count)
    }

    @Test func replacesTheHostSelectionWhenItIsTheWrongWord() async {
        // Notes had "Thursda" selected when the user tapped Accept (device test, 2026-12-13).
        let text = "Can wi meet on Thursda"
        let fix = issue(in: text, word: "Thursda", replacement: "Thursday")
        let proxy = FakeTextProxy(text: text, caret: fix.range.location, window: 200)
        proxy.selection = fix.range.length
        let snapshot = TextSnapshot(text: text, caret: fix.range.location, selectionLength: fix.range.length)
        let outcome = await FixApplier().apply(fix, in: snapshot, using: proxy, settle: {})
        #expect(outcome == .applied)
        #expect(proxy.text == "Can wi meet on Thursday")
    }

    @Test func leavesAnUnrelatedSelectionAlone() async {
        let text = "Can wi meet on Thursda"
        let fix = issue(in: text, word: "Thursda", replacement: "Thursday")
        let proxy = FakeTextProxy(text: text, caret: 0, window: 200)
        proxy.selection = 3   // "Can" is selected
        let snapshot = TextSnapshot(text: text, caret: 0, selectionLength: 3)
        let outcome = await FixApplier().apply(fix, in: snapshot, using: proxy, settle: {})
        #expect(outcome != .applied)
        #expect(proxy.text == text)
    }

    @Test func fixingBackToFrontKeepsLaterRangesValid() async {
        let text = "Can we met on thursday? I realy want it."
        let proxy = FakeTextProxy(text: text, window: 200)
        var snapshot = TextSnapshot(text: text, caret: text.utf16.count)
        var issues = [issue(in: text, word: "met", replacement: "meet"), issue(in: text, word: "thursday", replacement: "Thursday"), issue(in: text, word: "realy", replacement: "really")]
        while let next = issues.first {
            let outcome = await FixApplier().apply(next, in: snapshot, using: proxy, settle: {})
            #expect(outcome == .applied)
            issues = IssueShift.afterFix(issues, fixed: next)
            snapshot = TextSnapshot(text: proxy.text, caret: IssueShift.caretAfterFix(snapshot.caret, fixed: next))
            #expect(snapshot.caret == proxy.text.utf16.count)
        }
        #expect(proxy.text == "Can we meet on Thursday? I really want it.")
    }

    @Test func emojiBeforeTheWordDoesNotThrowOffsets() async {
        for unit in [FakeTextProxy.Unit.utf16, .characters] {
            let text = "😀😀 hello teh end 😀"
            let proxy = FakeTextProxy(text: text, window: 200, unit: unit)
            let fix = issue(in: text, word: "teh", replacement: "the")
            let outcome = await FixApplier().apply(fix, in: TextSnapshot(text: text, caret: text.utf16.count), using: proxy, settle: {})
            #expect(outcome == .applied)
            #expect(proxy.text == "😀😀 hello the end 😀")
            #expect(proxy.caret == proxy.text.count)
        }
    }

    @Test func mismatchedTextIsSkippedAndNothingChanges() async {
        let text = "I realy want"
        let proxy = FakeTextProxy(text: "I realy want!", window: 200)
        let fix = issue(in: text, word: "realy", replacement: "really")
        let outcome = await FixApplier().apply(fix, in: TextSnapshot(text: text, caret: text.utf16.count), using: proxy, settle: {})
        #expect(outcome == .skipped("Text changed"))
        #expect(proxy.text == "I realy want!")
    }

    @Test func fixWithCaretInTheMiddleKeepsTheCaretThere() async {
        let text = "I realy want it today"
        let proxy = FakeTextProxy(text: text, caret: 14, window: 200)
        let fix = issue(in: text, word: "realy", replacement: "really")
        let outcome = await FixApplier().apply(fix, in: TextSnapshot(text: text, caret: 14), using: proxy, settle: {})
        #expect(outcome == .applied)
        #expect(proxy.text == "I really want it today")
        #expect(proxy.caret == 15)
    }
}

@Suite struct FixGuardTests {
    @Test func rejectsARepeatedWordInTheWrongPlace() {
        #expect(FixApplier.matches("so I realy", word: "realy", expectedBefore: "so I realy"))
        #expect(!FixApplier.matches("a surrealy", word: "realy", expectedBefore: "I realy"))
        #expect(FixApplier.matches("realy", word: "realy", expectedBefore: "I want to realy"))
    }
}

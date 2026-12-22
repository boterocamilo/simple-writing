import Foundation
import Testing
import SimpleCore
@testable import Simple

/// "Accept All" in the window's suggestion list.
struct ApplyAllTests {
    private func fix(_ original: String, _ replacement: String?, at location: Int) -> WritingSuggestion {
        WritingSuggestion(kind: .clarity, title: "t", explanation: "e", original: original, replacement: replacement,
                          range: NSRange(location: location, length: (original as NSString).length))
    }

    @Test func appliesEveryFixWhateverTheOrder() {
        let text = "We utilize it in order to recieve more."
        let fixes = [fix("utilize", "use", at: 3), fix("recieve", "receive", at: 26), fix("in order to", "to", at: 14)]
        #expect(SuggestionCarry.applyingAll(fixes, to: text) == "We use it to receive more.")
    }

    @Test func skipsAdviceStaleAndOverlappingFixes() {
        let text = "I think the the plan works."
        let fixes = [
            fix("I think", nil, at: 0),            // advice only: nothing to put in
            fix("the the", "the", at: 8),
            fix("the plan", "this plan", at: 12),   // overlaps the fix above: the later one goes in, the
                                                    // earlier waits for the next check
            fix("wrks", "works", at: 21),           // the words there changed
        ]
        #expect(SuggestionCarry.applyingAll(fixes, to: text) == "I think the this plan works.")
    }

    @Test func removesWordsWithAnEmptyFix() {
        #expect(SuggestionCarry.applyingAll([fix("very ", "", at: 3)], to: "Is very good") == "Is good")
    }
}

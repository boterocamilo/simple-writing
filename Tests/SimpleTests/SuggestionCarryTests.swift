import Foundation
import Testing
@testable import SimpleCore

/// Suggestions kept through an edit, the next one to show, and the wording people see.
struct SuggestionCarryTests {
    private func finding(_ original: String, _ replacement: String? = "fix", in text: String) -> WritingSuggestion {
        WritingSuggestion(kind: .style, title: "t", explanation: "e", original: original, replacement: replacement,
                          range: (text as NSString).range(of: original))
    }

    @Test func findsTheEditedSpan() {
        let edit = SuggestionCarry.edit(from: "We use teh app", to: "We use the app")
        #expect(edit.range == NSRange(location: 8, length: 2))
        #expect(edit.newLength == 2)
        #expect(SuggestionCarry.edit(from: "aa", to: "aaa").newLength == 1)
        #expect(SuggestionCarry.edit(from: "same", to: "same").range.length == 0)
    }

    @Test func acceptingOneFixKeepsTheOthers() {
        let old = "I has teh plan in order to win", new = "I has a much longer plan in order to win"
        let kept = SuggestionCarry.carried([finding("has", in: old), finding("teh", in: old), finding("in order to", in: old)], from: old, to: new)
        #expect(kept.map(\.original) == ["has", "in order to"])
        for suggestion in kept { #expect((new as NSString).substring(with: suggestion.range) == suggestion.original) }
    }

    @Test func dropsAFindingTypedAgainst() {
        #expect(SuggestionCarry.carried([finding("alot", in: "I know alot")], from: "I know alot", to: "I know alots").isEmpty)
        #expect(SuggestionCarry.carried([finding("alot", in: "I know alot")], from: "I know alot", to: "I know alot ").isEmpty)
        #expect(SuggestionCarry.carried([finding("know", in: "I know alot")], from: "I know alot", to: "I know alot now").count == 1)
    }

    @Test func rangesAreUTF16() {
        let old = "👩‍👩‍👧 teh cat are here", new = "👩‍👩‍👧 the cats, all of them, are here"
        let kept = SuggestionCarry.carried([finding("here", in: old)], from: old, to: new)
        #expect(kept.first.map { (new as NSString).substring(with: $0.range) } == "here")
    }

    @Test func nextGoesOnFromTheFixThenWraps() {
        let text = "one two three"
        let all = [finding("three", in: text), finding("one", in: text), finding("two", in: text)]
        #expect(SuggestionCarry.next(in: all, from: 4)?.original == "two")
        #expect(SuggestionCarry.next(in: all, from: 5)?.original == "three")
        #expect(SuggestionCarry.next(in: all, from: 12)?.original == "one")
        #expect(SuggestionCarry.next(in: [], from: 0) == nil)
    }

    @Test func aFindingIsFoundAgainWhereItMoved() {
        func finding(_ original: String, _ location: Int, _ fix: String? = "the") -> WritingSuggestion {
            WritingSuggestion(kind: .correctness, title: "t", explanation: "", original: original, replacement: fix,
                              range: NSRange(location: location, length: original.utf16.count))
        }
        let old = "teh cat and teh dog"
        // 20 characters go in at the start: the second "teh" is now nearer to where the first one is than to its own old place.
        let new = "Some more words here" + old
        let list = [finding("teh", 20), finding("teh", 32), finding("teh", 32, "ten")]
        #expect(SuggestionCarry.moved(finding("teh", 12), in: list, from: old, to: new)?.range.location == 32)
        #expect(SuggestionCarry.moved(finding("teh", 0), in: list, from: old, to: new)?.range.location == 20)
        #expect(SuggestionCarry.moved(finding("dog", 16), in: list, from: old, to: new) == nil)
    }

    @Test func titlesReadTheSameWhateverTheEngine() {
        func title(_ raw: String, spelling: Bool = false) -> String {
            WritingSuggestion(kind: .correctness, title: raw, explanation: "", original: "x", replacement: nil,
                              range: NSRange(location: 0, length: 1), isSpelling: spelling).displayTitle
        }
        #expect(title("Its Contraction (Harper)") == "Its contraction")
        #expect(title("Spell Check (Harper)", spelling: true) == "Possible misspelling")
        #expect(title("Use USA Name (Harper)") == "Use USA name")
        #expect(title("Word order.") == "Word order")
        #expect(title("Make this more concise") == "Make this more concise")
    }

    @Test func explanationsDoNotRepeatTheChange() {
        func explanation(_ raw: String, _ replacement: String? = "the") -> String? {
            WritingSuggestion(kind: .correctness, title: "t", explanation: raw, original: "teh", replacement: replacement,
                              range: NSRange(location: 0, length: 3)).displayExplanation
        }
        #expect(explanation("Replace “teh” with “the”.") == nil)
        #expect(explanation("Did you mean this? Replace with “the”. Also: “ten”.") == "Did you mean this? Also: “ten”.")
        #expect(explanation("Consider removing it.", nil) == "Consider removing it.")
    }
}

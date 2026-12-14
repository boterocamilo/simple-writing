import Foundation
import Testing
import HarperKit

@Suite struct HarperKitTests {
    @Test func findsTypoWithUTF16RangeAfterEmoji() throws {
        let checker = try #require(HarperChecker())
        let text = "😀 日本語 e\u{301} This is an test of teh checker."
        let findings = checker.lint(text)
        let ns = text as NSString
        #expect(findings.contains { ns.substring(with: $0.nsRange) == "teh" })
        for finding in findings { #expect(finding.end <= ns.length) }
    }

    @Test func chatProfileAcceptsShorthand() throws {
        let plain = try #require(HarperChecker())
        let chat = try #require(HarperChecker(disabledRules: ChatProfile.disabledRules, extraWords: ChatProfile.extraWords))
        let text = "brb, by the way I will be there asap"
        #expect(chat.lint(text).count <= plain.lint(text).count)
        #expect(chat.lint(text).allSatisfy { $0.kind != "Spelling" })
    }

    @Test func offersTheCorrection() throws {
        let checker = try #require(HarperChecker())
        let findings = checker.lint("I recieved teh email.")
        #expect(findings.contains { $0.suggestions.contains { $0.text == "the" } })
    }
}

@Suite struct HarperExampleTests {
    /// The sentence from docs/keyboard-review-mode.md. Harper with the chat profile should find the typo and the agreement error.
    @Test func exampleSentence() throws {
        let checker = try #require(HarperChecker(disabledRules: ChatProfile.disabledRules, extraWords: ChatProfile.extraWords))
        let text = "Can we met on thursday? I realy want to go though it before we sends it."
        let ns = text as NSString
        let found = checker.lint(text).map { "\(ns.substring(with: $0.nsRange))|\($0.kind)|\($0.rule)|\($0.suggestions.map(\.text))" }
        print("HARPER_EXAMPLE", found)
        #expect(found.contains { $0.hasPrefix("realy|Spelling") })
    }
}

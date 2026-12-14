import Foundation
import Testing
@testable import SimpleCore

@Suite struct AIEditTests {
    private func narrow(_ original: String, _ replacement: String) -> (String, String, Int) {
        let result = AIEdit.narrowed(original: original, replacement: replacement)
        // Applying the narrowed fix inside the original must give the model's replacement.
        let ns = original as NSString
        let applied = ns.replacingCharacters(in: NSRange(location: result.offset, length: (result.original as NSString).length), with: result.replacement)
        #expect(applied == replacement)
        return (result.original, result.replacement, result.offset)
    }

    // From the device screenshots, 2026-12-13.
    @Test func wordOrderKeepsOnlyTheSwappedWords() {
        let (original, replacement, offset) = narrow("Can meet we on Thursday", "Can we meet on Thursday")
        #expect(original == "meet we")
        #expect(replacement == "we meet")
        #expect(offset == 4)
        #expect(AIEdit.classify(original: original, replacement: replacement) == .wordOrder)
        #expect(AIEdit.reason(for: .wordOrder) == "Word order.")
    }

    @Test func aMissingQuestionMarkIsOneWord() {
        let (original, replacement, offset) = narrow("Can we meet on Thursday", "Can we meet on Thursday?")
        #expect(original == "Thursday")
        #expect(replacement == "Thursday?")
        #expect(offset == 15)
        let change = AIEdit.classify(original: original, replacement: replacement)
        #expect(change == .punctuation(added: "?"))
        #expect(AIEdit.reason(for: change) == "Add “?”.")
    }

    @Test func anInsertedWordKeepsANeighbour() {
        let (original, replacement, _) = narrow("see you on Thursday", "see you on this Thursday")
        #expect(original == "Thursday")
        #expect(replacement == "this Thursday")
        let (start, startReplacement, startOffset) = narrow("meet tomorrow", "Please meet tomorrow")
        #expect(start == "meet")
        #expect(startReplacement == "Please meet")
        #expect(startOffset == 0)
    }

    @Test func aDeletedWordTakesItsSpace() {
        let (original, replacement, offset) = narrow("I saw the the cat", "I saw the cat")
        #expect(original == " the")
        #expect(replacement == "")
        #expect(offset == 9)
    }

    @Test func singleWordAndWholeRewritesStayAsGiven() {
        let (original, replacement, offset) = narrow("recieve", "receive")
        #expect((original, replacement, offset) == ("recieve", "receive", 0))
        #expect(AIEdit.classify(original: original, replacement: replacement) == .other)
        let (whole, wholeReplacement, _) = narrow("gonna be late", "will arrive later")
        #expect(whole == "gonna be late")
        #expect(wholeReplacement == "will arrive later")
    }

    @Test func emojiOffsetsAreUTF16() {
        let (original, _, offset) = narrow("👋🏽 hi there friend", "👋🏽 hi there, friend")
        #expect(original == "there")
        #expect(offset == ("👋🏽 hi " as NSString).length)
    }

    @Test func classifiesCaseAndPunctuation() {
        #expect(AIEdit.classify(original: "monday", replacement: "Monday") == .capitalization)
        #expect(AIEdit.classify(original: "its", replacement: "it's") == .punctuation(added: nil))
        #expect(AIEdit.classify(original: "there friend", replacement: "there, friend") == .punctuation(added: nil))
        #expect(AIEdit.classify(original: "we was", replacement: "we were") == .other)
        #expect(AIEdit.classify(original: "a", replacement: "a") == .other)
        #expect(AIEdit.reason(for: .other) == nil)
    }
}

@Suite struct AIEditLanguageTests {
    @Test func aTranslationIsNotAFix() {
        #expect(AIEdit.changesLanguage(original: "Hola que mas mi querida", replacement: "Hello, how are you, my dear", expected: "es"))
        #expect(AIEdit.changesLanguage(original: "Hola que mas mi querida", replacement: "Hello, how are you, my dear", expected: nil))
    }

    @Test func aFixInTheSameLanguageIsKept() {
        #expect(!AIEdit.changesLanguage(original: "Hola que mas mi querida", replacement: "Hola, ¿qué más, mi querida?", expected: "es"))
        #expect(!AIEdit.changesLanguage(original: "querisa", replacement: "querida", expected: "es"), "one word proves nothing")
        #expect(!AIEdit.changesLanguage(original: "meet wi", replacement: "we meet", expected: "en"))
    }
}

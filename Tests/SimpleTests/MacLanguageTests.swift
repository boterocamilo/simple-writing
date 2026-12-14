#if canImport(HarperKit)
import AppKit
import Foundation
import Testing
import SimpleCore
@testable import Simple

/// The Mac app checks each text in its own language (2026-12-14): Harper, which knows only English,
/// must never see a Spanish message, or every word lights up with English guesses.
@Suite(.serialized) @MainActor struct MacLanguageTests {
    static let spanish = "Hoola, ¿cómo estás? Quería saber si podemos vernos mañana en la oficina."
    static let english = "I wanted to recieve your feedback on the proposal before we utilize it."

    @Test func spanishSkipsHarperAndIsSpelledInSpanish() throws {
        let result = MacWritingEngine.analyze(Self.spanish, harper: LocalHarperTests.engine, budget: nil, language: "es")
        #expect(!result.suggestions.contains { $0.title.hasSuffix("(Harper)") }, "Harper ran on Spanish")
        #expect(!result.suggestions.contains { ["cómo", "estás", "Quería", "mañana"].contains($0.original) },
                "correct Spanish flagged: \(result.suggestions.map(\.original))")
        let hoola = try #require(result.suggestions.first { $0.original == "Hoola" }, "the real typo was missed")
        #expect(hoola.replacement == "Hola")
        #expect(!result.suggestions.contains { $0.title == "Simpler word" }, "English phrase rules ran on Spanish")
    }

    @Test func englishStillGoesThroughHarper() {
        let result = MacWritingEngine.analyze(Self.english, harper: LocalHarperTests.engine, budget: nil, language: "en")
        #expect(result.suggestions.contains { $0.original == "recieve" && $0.title.hasSuffix("(Harper)") })
    }

    @Test func aFieldsLanguageIsDetectedPinnedAndReset() {
        let language = MacLanguage()
        #expect(language.update(with: Self.spanish) == "es")
        #expect(language.name == LanguageHysteresis.displayName(of: "es"))
        language.pin("ca")
        #expect(language.update(with: Self.spanish) == "ca", "a chosen language wins")
        #expect(language.isPinned)
        #expect(language.choices.first == "ca")
        language.reset()
        #expect(!language.isPinned)
        #expect(language.update(with: Self.english) == "en")
    }

    /// Review findings, 2026-12-14.
    @Test func aChosenLanguageSurvivesAnEmptyDocumentAndOnlyResetEndsIt() {
        let language = MacLanguage()
        language.pin("es")
        #expect(language.update(with: "") == "es", "choosing before typing must stick")
        #expect(language.update(with: Self.english) == "es")
        #expect(language.label.hasSuffix("(chosen)"))
        language.reset()
        #expect(!language.isPinned)
    }

    @Test func nothingDetectableFallsBackToEnglishNotTheFirstSystemLanguage() {
        let language = MacLanguage()
        #expect(language.update(with: "12345 678") == "en")
    }

    @Test func choicesAreLanguagesThisMacCanCheck() {
        let language = MacLanguage()
        language.update(with: Self.spanish)
        let checkable = Set(NSSpellChecker.shared.availableLanguages.map(LanguageHysteresis.baseCode) + ["en"])
        #expect(language.choices.dropFirst().allSatisfy { checkable.contains($0) })
        language.pin("tlh")   // no dictionary anywhere
        #expect(!language.canCheck)
        #expect(language.label.contains("can't check"))
    }

    @Test func theLanguageMenuOffersChoicesAndDetectAutomatically() {
        let language = MacLanguage()
        language.update(with: Self.spanish)
        final class Target: NSObject { @objc func choose(_ sender: Any?) {} }
        let target = Target()
        let item = language.menuItem(target: target, action: #selector(Target.choose(_:)))
        #expect(item.title.hasPrefix("Language: "))
        #expect(item.submenu?.items.first { $0.state == .on }?.representedObject as? String == "es")
        #expect(item.submenu?.items.contains { $0.title == "Detect Automatically" } == false)
        language.pin("es")
        let pinned = language.menuItem(target: target, action: #selector(Target.choose(_:)))
        #expect(pinned.submenu?.items.contains { $0.title == "Detect Automatically" } == true)
    }
}
#endif

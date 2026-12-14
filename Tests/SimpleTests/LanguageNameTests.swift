import Foundation
import Testing
@testable import SimpleCore

@Suite struct LanguageNameTests {
    @Test func namesLanguagesForTheKeyboardChip() {
        let english = Locale(identifier: "en")
        #expect(LanguageHysteresis.displayName(of: "es", locale: english) == "Spanish")
        #expect(LanguageHysteresis.displayName(of: "da", locale: english) == "Danish")
        #expect(LanguageHysteresis.displayName(of: "es", locale: Locale(identifier: "es")) == "Español")
        #expect(LanguageHysteresis.displayName(of: "und", locale: english) == nil)
        #expect(LanguageHysteresis.displayName(of: "", locale: english) == nil)
    }
}

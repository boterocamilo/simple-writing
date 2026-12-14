import Testing
import SimpleCore

@Suite struct LanguageHysteresisTests {
    private func detection(_ language: String, _ confidence: Double, alternatives: [(String, Double)] = []) -> LanguageHysteresis.Detection {
        .init(language: language, confidence: confidence, alternatives: alternatives)
    }

    @Test func shortTextKeepsThePreviousLanguage() {
        var state = LanguageHysteresis(current: "en", userLanguages: ["en"])
        #expect(state.update(length: 12, detection: detection("es", 0.95)) == "en")
    }

    @Test func noPreviousLanguageAdoptsTheFirstDetection() {
        var state = LanguageHysteresis(userLanguages: ["en"])
        #expect(state.update(length: 30, detection: detection("es", 0.8)) == "es")
    }

    @Test func lowConfidenceKeepsTheLanguage() {
        var state = LanguageHysteresis(current: "en", userLanguages: ["en"])
        #expect(state.update(length: 80, detection: detection("da", 0.4)) == "en")
        #expect(state.update(length: 82, detection: detection("da", 0.45)) == "en")
    }

    @Test func switchNeedsTwoAgreeingChecks() {
        var state = LanguageHysteresis(current: "en", userLanguages: ["en"])
        #expect(state.update(length: 30, detection: detection("es", 0.95)) == "en")
        #expect(state.update(length: 32, detection: detection("es", 0.96)) == "es")
    }

    @Test func oneLongConfidentCheckSwitchesAtOnce() {
        var state = LanguageHysteresis(current: "en", userLanguages: ["en"])
        #expect(state.update(length: 200, detection: detection("de", 0.97)) == "de")
    }

    @Test func aDifferentLanguageBetweenChecksResetsThePendingSwitch() {
        var state = LanguageHysteresis(current: "en", userLanguages: ["en"])
        _ = state.update(length: 30, detection: detection("es", 0.95))
        _ = state.update(length: 30, detection: detection("en", 0.95))
        #expect(state.update(length: 30, detection: detection("es", 0.95)) == "en")
    }

    @Test func rankingFavoursTheUsersLanguagesThenCommonOnesButIsNotAFilter() {
        let close = detection("pt", 0.5, alternatives: [("es", 0.45)])
        #expect(LanguageHysteresis.rank(close, userLanguages: ["es"]).language == "es")
        let clear = detection("da", 0.95, alternatives: [("es", 0.01)])
        #expect(LanguageHysteresis.rank(clear, userLanguages: ["es"]).language == "da")
        // The device report: Spanish with typos read as Catalan 0.59 / Spanish 0.39.
        let typos = detection("ca", 0.59, alternatives: [("es", 0.39), ("pt", 0.02)])
        #expect(LanguageHysteresis.rank(typos, userLanguages: ["en"]).language == "es")
        #expect(LanguageHysteresis.rank(typos, userLanguages: ["ca"]).language == "ca", "a Catalan speaker keeps Catalan")
    }

    /// The second device report: Catalan won on the phone, which has no Catalan dictionary.
    @Test func aCheckableLanguageWinsANearTieWithOneNothingCanCheck() {
        let tie = detection("ca", 0.7, alternatives: [("es", 0.3)])
        #expect(LanguageHysteresis.rank(tie, userLanguages: ["en"], checkable: ["en", "es"]).language == "es")
        let clearCatalan = detection("ca", 0.97, alternatives: [("es", 0.02)])
        #expect(LanguageHysteresis.rank(clearCatalan, userLanguages: ["en"], checkable: ["en", "es"]).language == "ca",
                "clear Catalan stays Catalan; the reviewer then says it can't check it")
    }

    @Test func aShortMessageIsNotLockedByItsFirstLetters() {
        var state = LanguageHysteresis(userLanguages: ["en"])
        #expect(state.update(length: 3, detection: detection("en", 0.9)) == "en")
        #expect(state.current == nil, "nothing is committed under 8 characters")
        #expect(state.update(length: 9, detection: detection("es", 0.6)) == "es")
        #expect(state.current == "es")
    }

    @Test func aWrongEarlyGuessIsCorrectedByTwoAgreeingChecks() {
        var state = LanguageHysteresis(userLanguages: ["en"])
        _ = state.update(length: 10, detection: detection("en", 0.8))
        #expect(state.update(length: 16, detection: detection("es", 0.7)) == "en")
        #expect(state.update(length: 24, detection: detection("es", 0.6)) == "es")
    }

    @Test func aPinnedLanguageWinsUntilReset() {
        var state = LanguageHysteresis(userLanguages: ["en"])
        state.pin("es")
        #expect(state.update(length: 200, detection: detection("en", 0.99)) == "es")
        state.reset()
        #expect(state.pinned == nil && state.current == nil)
        #expect(state.update(length: 30, detection: detection("en", 0.99)) == "en")
    }

    @Test func onlyWholeWordsAreRead() {
        #expect(LanguageHysteresis.settledText("Hoola que mas mi queri") == "Hoola que mas mi ")
        #expect(LanguageHysteresis.settledText("Hoola que ") == "Hoola que ")
        #expect(LanguageHysteresis.settledText("Hoola") == "Hoola")
        #expect(LanguageHysteresis.settledText("¿Qué tal?") == "¿Qué tal?")
    }

    @Test func theDeviceReportsSpanishMessageIsSpanish() {
        var state = LanguageHysteresis(userLanguages: ["en"])
        var language = ""
        let message = "Hoola que mas mi querisa"
        var seen: [String] = []
        for end in 1...message.count {
            language = state.update(with: String(message.prefix(end)))
            if end >= 10 { seen.append(language) }
        }
        #expect(language == "es")
        #expect(seen.allSatisfy { $0 == "es" }, "the language wavered once the first words were in: \(seen)")
    }

    @Test func recognizerDetectsAnEnglishSentence() {
        var state = LanguageHysteresis(userLanguages: ["en"])
        #expect(state.update(with: "Can we meet on Thursday? I really want to go through it before we send it.") == "en")
    }
}

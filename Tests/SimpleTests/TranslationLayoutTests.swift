import Testing
@testable import SimpleCore

@Suite struct TranslationLayoutTests {

    @Test func roundTripsAnyTextWhenNothingIsTranslated() {
        let samples = [
            "", "\n\n", "Hello", "Hello\n", "  Hello  \n\nWorld\r\n",
            "Hi team,\n\n- first point\n- second point\n\n1. one\n2) two\n\nThanks!",
            "---\n12:30\n-5 °C is cold\n• bullet", "Emoji 👋🏽 line\n\tTabbed"
        ]
        for sample in samples {
            #expect(TranslationLayout(sample).joined(with: [:]) == sample, "lost layout: \(sample.debugDescription)")
        }
    }

    @Test func translatesWordsAndKeepsListMarkersAndSpacing() {
        let layout = TranslationLayout("Hej,\n\n  - første punkt\n2. andet  \n---\n")
        #expect(layout.segments == ["Hej,", "første punkt", "andet"])
        let out = layout.joined(with: ["Hej,": "Hi,", "første punkt": "first point", "andet": "second"])
        #expect(out == "Hi,\n\n  - first point\n2. second  \n---\n")
    }

    @Test func aDashFollowedByANumberIsNotAListMarker() {
        #expect(TranslationLayout("-5 °C is cold").segments == ["-5 °C is cold"])
        #expect(TranslationLayout("2024. A year").segments == ["2024. A year"])
    }

    @Test func linesWithoutLettersAreNotSentToTheTranslator() {
        #expect(TranslationLayout("12:30\n***\nOK").segments == ["OK"])
    }

    @Test func repeatsAreKeptSoEveryLineIsReplaced() {
        let layout = TranslationLayout("Ja\nNej\nJa")
        #expect(layout.segments == ["Ja", "Nej", "Ja"])
        #expect(layout.joined(with: ["Ja": "Yes", "Nej": "No"]) == "Yes\nNo\nYes")
    }
}

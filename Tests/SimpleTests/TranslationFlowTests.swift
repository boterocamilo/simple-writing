import Foundation
import Testing
import SimpleTranslate

@Suite @MainActor struct TranslationFlowTests {

    @Test func asksBeforeDownloadingAndDownloadsNothingUntilYes() {
        let (translator, root) = isolatedTranslator()
        defer { try? FileManager.default.removeItem(at: root) }
        let flow = TranslationFlow(original: "Hej, hvordan går det med dig i dag? Jeg håber, du har det godt.", translator: translator, device: "this iPhone")
        flow.start()
        #expect(flow.step == .consent(pairs: ["daen"]))
        #expect(flow.consentText(["daen"]).contains("this iPhone"))
        #expect(flow.consentText(["daen"]).contains("never your text"))
        #expect(TranslationFlow.consentTitle(["daen", "enes"]) == "Download 2 language models?")
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test func cancelGoesIdleAndChangesAreReported() {
        let (translator, root) = isolatedTranslator()
        defer { try? FileManager.default.removeItem(at: root) }
        let flow = TranslationFlow(original: "Hej, hvordan går det med dig i dag?", translator: translator, device: "this Mac")
        var changes = 0
        flow.onChange = { changes += 1 }
        flow.start()
        flow.cancel()
        #expect(flow.step == .idle)
        #expect(changes == 2)
    }

    @Test func choosingTheTargetAsSourceMovesTheTarget() {
        let (translator, root) = isolatedTranslator(target: "de")
        defer { try? FileManager.default.removeItem(at: root) }
        let flow = TranslationFlow(original: "ok", translator: translator, device: "this Mac")
        flow.start()
        guard case .chooseLanguage(let note) = flow.step else { Issue.record("expected choose"); return }
        #expect(note.contains("couldn't tell"))
        flow.setSource("de")
        #expect(flow.source == "de")
        #expect(flow.target != "de")
    }

    @Test func undetectedSourcesStayInThePickerButUnsupportedOnesAreNamed() {
        let (translator, root) = isolatedTranslator()
        defer { try? FileManager.default.removeItem(at: root) }
        let flow = TranslationFlow(original: "我们星期四可以见面讨论这个提案吗？我想听听你的意见。", translator: translator, device: "this Mac")
        flow.start()
        #expect(flow.sourceChoices.contains("zh-Hans"))
        guard case .chooseLanguage(let note) = flow.step else { Issue.record("expected choose"); return }
        #expect(note.contains("can't translate from"))
        #expect(!flow.targetChoices.contains("ja"), "Japanese is a source only")
    }

    @Test(.enabled(if: stagedModels != nil, "no staged en→de models"))
    func translatesWhenThePairIsInstalled() async throws {
        let (translator, root) = isolatedTranslator(models: stagedModels, target: "de")
        defer { translator.shutdown(); try? FileManager.default.removeItem(at: root) }
        let flow = TranslationFlow(original: "Good morning.\n\nSee you tomorrow.", translator: translator, device: "this Mac")
        flow.start()
        guard case .translating = flow.step else { Issue.record("expected translating, got \(flow.step)"); return }
        for _ in 0..<200 { if case .translating = flow.step { try await Task.sleep(nanoseconds: 50_000_000) } else { break } }
        guard case .result(let german) = flow.step else { Issue.record("expected result, got \(flow.step)"); return }
        #expect(german.components(separatedBy: "\n").count == 3)
        #expect(flow.direction.contains("→"))
    }
}

@Suite @MainActor struct TranslationDirectionTests {
    @Test func swappingTradesTheLanguagesForTheSameText() {
        let (translator, root) = isolatedTranslator(target: "en")
        defer { try? FileManager.default.removeItem(at: root) }
        let flow = TranslationFlow(original: "Hola, ¿cómo estás? Nos vemos mañana en la oficina.", translator: translator, device: "this Mac")
        #expect(flow.source == "es" && flow.target == "en")
        flow.swapLanguages()
        #expect(flow.source == "en" && flow.target == "es")
        flow.cancel()
    }

    @Test func anExplicitDirectionWinsOverDetection() {
        let (translator, root) = isolatedTranslator(target: "de")
        defer { try? FileManager.default.removeItem(at: root) }
        let flow = TranslationFlow(original: "Hello there, how are you?", translator: translator, device: "this Mac", from: "en", to: "es")
        #expect(flow.source == "en" && flow.target == "es")
        let same = TranslationFlow(original: "Hello there", translator: translator, device: "this Mac", from: "en", to: "en")
        #expect(same.target != "en", "never English → English")
    }

    @Test func recentPairsAreKeptNewestFirstAndDistinctByBothLanguages() {
        let (translator, root) = isolatedTranslator()
        defer { try? FileManager.default.removeItem(at: root) }
        translator.rememberPair(from: "es", to: "en")
        translator.rememberPair(from: "es", to: "fr")
        translator.rememberPair(from: "en", to: "es")
        translator.rememberPair(from: "es", to: "en")
        #expect(translator.recentPairs.map(\.id) == ["es>en", "en>es", "es>fr"])
        #expect(Set(translator.recentPairs.map(\.id)).count == translator.recentPairs.count, "ids must be unique for SwiftUI")
        for n in 0..<6 { translator.rememberPair(from: "da", to: ["en", "es", "fr", "de", "it", "pt"][n]) }
        #expect(translator.recentPairs.count == 4)
    }
}

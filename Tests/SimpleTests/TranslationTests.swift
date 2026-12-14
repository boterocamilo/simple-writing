import AppKit
import Foundation
import Testing
import SimpleTranslate
@testable import Simple

/// A translator with its own empty model folder and its own preferences.
@MainActor
func isolatedTranslator(models: URL? = nil, target: String? = "en") -> (SimpleTranslator, URL) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("simple-translate-\(UUID().uuidString)", isDirectory: true)
    if let models {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: root.appendingPathComponent("ende"), withDestinationURL: models.appendingPathComponent("ende"))
    }
    let defaults = UserDefaults(suiteName: "simple-tests-\(UUID().uuidString)") ?? .standard
    let translator = SimpleTranslator(storage: LanguagePackStorage(root: root), defaults: defaults)
    if let target { translator.remember(target: target) }
    return (translator, root)
}

/// Plain's cached en→de models, or `$BERGAMOT_MODELS`; the engine tests skip without them.
let stagedModels: URL? = {
    let candidates = [
        ProcessInfo.processInfo.environment["BERGAMOT_MODELS"].map { URL(fileURLWithPath: $0) },
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/PlainTests")
    ].compactMap { $0 }
    return candidates.first { LanguagePackStorage(root: $0).isInstalled("ende") }
}()

@Suite @MainActor struct SimpleTranslatorTests {

    @Test func detectsTheLanguageOfRealSentences() {
        #expect(SimpleTranslator.detectLanguage(of: "Hej, hvordan går det med dig i dag? Jeg håber, du har det godt.") == "da")
        #expect(SimpleTranslator.detectLanguage(of: "Can we meet on Thursday to go over the proposal?") == "en")
        #expect(SimpleTranslator.detectLanguage(of: "¿Podemos vernos el jueves para revisar la propuesta?") == "es")
        #expect(SimpleTranslator.detectLanguage(of: "Kan vi ses på torsdag?") != nil)
        #expect(SimpleTranslator.detectLanguage(of: "ok") == nil, "too short to tell")
        #expect(SimpleTranslator.detectLanguage(of: "12:30 — 45 %") == nil, "no letters")
    }

    @Test func theTargetIsNeverTheSource() {
        let (translator, root) = isolatedTranslator(target: "de")
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(translator.defaultTarget(for: "da") == "de")
        #expect(translator.defaultTarget(for: "de") != "de")
        translator.remember(target: "fr")
        #expect(translator.defaultTarget(for: "da") == "fr")
    }

    @Test func anUnsupportedSavedTargetIsIgnored() {
        let (translator, root) = isolatedTranslator(target: "ja")   // a source only
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(BergamotLanguages.targets.contains(translator.defaultTarget(for: "en")))
        #expect(translator.defaultTarget(for: "en") != "ja")
    }

    @Test func missingPairsListBothLegsOfAPivot() {
        let (translator, root) = isolatedTranslator()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(translator.missingPairs(from: "da", to: "es") == ["daen", "enes"])
        #expect(translator.missingPairs(from: "en", to: "en").isEmpty)
        #expect(translator.installed().isEmpty)
    }

    @Test func describesPairsAndErrorsInPlainWords() {
        #expect(SimpleTranslator.describe(pair: "daen").contains("→"))
        #expect(SimpleTranslator.message(for: BergamotError.unsupportedPairing).contains("Mozilla"))
        #expect(SimpleTranslator.message(for: URLError(.notConnectedToInternet)).contains("offline"))
        #expect(SimpleTranslator.message(for: BergamotError.checksumMismatch("model.bin")).contains("didn't finish"))
        #expect(SimpleTranslator.message(for: URLError(.timedOut)).contains("connection"))
        #expect(SimpleTranslator.message(for: BergamotError.timedOut).contains("restarted"))
        #expect(SimpleTranslator.message(for: NSError(domain: "WKErrorDomain", code: 4)) == "Translation didn't finish. Try again.")
    }

    @Test func nothingToTranslateComesBackUnchanged() async throws {
        let (translator, root) = isolatedTranslator()
        defer { try? FileManager.default.removeItem(at: root) }
        // No letters means no engine and no download.
        #expect(try await translator.translate("12:30\n\n---", from: "en", to: "de") == "12:30\n\n---")
    }

    @Test(.enabled(if: stagedModels != nil, "no staged en→de models"))
    func translatesKeepingTheLayout() async throws {
        let (translator, root) = isolatedTranslator(models: stagedModels)
        defer { translator.shutdown(); try? FileManager.default.removeItem(at: root) }
        #expect(translator.missingPairs(from: "en", to: "de").isEmpty)

        var previews = 0
        let out = try await translator.translate("Good morning,\n\n- The weather is nice.\n- We are late.\n", from: "en", to: "de") { _ in previews += 1 }
        print("TRANSLATED: \(out.debugDescription)")
        let lines = out.components(separatedBy: "\n")
        #expect(lines.count == 5)
        #expect(lines[1].isEmpty && lines[4].isEmpty)
        #expect(lines[2].hasPrefix("- ") && lines[3].hasPrefix("- "))
        #expect(!out.contains("weather"))
        #expect(previews >= 1)
        #expect(translator.installed().map(\.pair) == ["ende"])
    }
}

@Suite @MainActor struct TranslatePanelTests {

    @Test func asksBeforeDownloadingAModel() {
        let (translator, root) = isolatedTranslator()
        defer { try? FileManager.default.removeItem(at: root) }
        let panel = TranslatePanel(translator: translator)
        defer { panel.close() }

        panel.present(original: "Hej, hvordan går det med dig i dag? Jeg håber, du har det godt.", near: .zero, onAccept: nil)

        #expect(panel.step == .consent(["daen"]))
        #expect(panel.frame.width == TranslatePanel.width)
        #expect(panel.frame.height > 0)
        #expect(!FileManager.default.fileExists(atPath: root.path), "nothing may be downloaded before the user agrees")
    }

    @Test func asksForTheLanguageWhenItCannotTell() {
        let (translator, root) = isolatedTranslator()
        defer { try? FileManager.default.removeItem(at: root) }
        let panel = TranslatePanel(translator: translator)
        defer { panel.close() }
        panel.present(original: "ok", near: .zero, onAccept: nil)
        #expect(panel.step == .chooseLanguage)
    }

    @Test func chineseIsNamedAsUnsupportedNotShownAsAnotherLanguage() {
        let (translator, root) = isolatedTranslator()
        defer { try? FileManager.default.removeItem(at: root) }
        let panel = TranslatePanel(translator: translator)
        defer { panel.close() }
        panel.present(original: "我们星期四可以见面讨论这个提案吗？我想听听你的意见。", near: .zero, onAccept: nil)
        #expect(panel.step == .chooseLanguage)
        #expect(panel.flow?.source == "zh-Hans")
    }

    @Test func aPivotAsksForBothModelsByCount() {
        let (translator, root) = isolatedTranslator(target: "es")
        defer { try? FileManager.default.removeItem(at: root) }
        let panel = TranslatePanel(translator: translator)
        defer { panel.close() }
        panel.present(original: "Hej, hvordan går det med dig i dag? Jeg håber, du har det godt.", near: .zero, onAccept: nil)
        #expect(panel.step == .consent(["daen", "enes"]))
        #expect(TranslationFlow.consentTitle(["daen", "enes"]) == "Download 2 language models?")
    }

    @Test func closingResetsTheCard() {
        let (translator, root) = isolatedTranslator()
        defer { try? FileManager.default.removeItem(at: root) }
        let panel = TranslatePanel(translator: translator)
        panel.present(original: "Hej, hvordan går det med dig i dag?", near: .zero, onAccept: nil)
        panel.close()
        #expect(panel.step == .idle)
        #expect(!panel.isVisible)
    }

    @Test(.enabled(if: stagedModels != nil, "no staged en→de models"))
    func translatesOfflineAndOffersReplace() async throws {
        let (translator, root) = isolatedTranslator(models: stagedModels, target: "de")
        defer { translator.shutdown(); try? FileManager.default.removeItem(at: root) }
        let panel = TranslatePanel(translator: translator)
        defer { panel.close() }

        var accepted: String?
        panel.present(original: "Can we meet on Thursday to go over the proposal?", near: .zero) { accepted = $0 }
        #expect(panel.step == .translating, "an installed pair translates straight away")

        for _ in 0..<200 where panel.step == .translating { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(panel.step == .result)

        panel.accept()
        let german = try #require(accepted)
        #expect(german.localizedCaseInsensitiveContains("Donnerstag"), "unexpected: \(german)")
        #expect(panel.step == .idle)
    }
}

@Suite @MainActor struct LicencesTests {
    @Test func theLicencesWindowCarriesEveryNotice() {
        let text = LicencesWindowController.text
        for needed in ["Gaurabh Chakraborty", "Harper", "Automattic", "Apache License", "Mozilla Public License Version 2.0",
                       "Permission is hereby granted", "Marian-NMT", "SentencePiece", "firefox-translations-models"] {
            #expect(text.contains(needed), "\(needed) is missing from the licences window")
        }
    }
}

@Suite struct RustNoticesTests {
    @Test func theRustNoticesAreBundledAndShown() {
        #expect(SimpleLicences.hasRustNotices)
        #expect(SimpleLicences.text.contains("RUST LIBRARIES IN HARPER"))
        #expect(SimpleLicences.text.contains("harper-core 3.4.0"))
    }
}

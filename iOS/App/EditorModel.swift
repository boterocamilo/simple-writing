import Foundation
import Observation
import UIKit
import SimpleCore
import SimpleTranslate

/// The in-app document: instant rule checks on every edit, then on-device AI checks once typing pauses.
@MainActor @Observable
final class EditorModel {
    static let sample = "Hello team,\n\nI wanted to recieve your feedback on the proposal. We utilize the new workflow in order to make our approvals faster, and I think it will be very helpful!!\n\nThank you"
    private static let storageKey = "document"

    var text: String {
        didSet {
            guard text != oldValue else { return }
            UserDefaults.standard.set(text, forKey: Self.storageKey)
            refresh()
        }
    }
    var tone: WritingTone = .professional
    private(set) var suggestions: [WritingSuggestion] = []
    private(set) var analysis = WritingAnalysis(suggestions: [], words: 0, readability: 100, tone: "Neutral")
    private(set) var isRewriting = false
    /// Set when a rewrite is ready to review; nil hides the preview.
    var rewrite: Rewrite?
    var message: String?
    /// The translation in progress; nil hides the translate sheet.
    var translation: TranslationFlow?
    /// What the translation covers: the selection when there was one, else the whole document.
    private(set) var translationRange = NSRange(location: 0, length: 0)
    /// The editor's selection (UTF-16), kept so Translate can take just that.
    var selection = NSRange(location: 0, length: 0)

    struct Rewrite: Identifiable {
        let id = UUID()
        let original: String
        let rewritten: String
        let tone: WritingTone
        /// What was rewritten: the selection when there was one, else the whole document.
        let range: NSRange
    }

    /// The document's language, detected like the keyboard does ("es"); checks run in it.
    private(set) var language = "en"
    private var languageDetector: LanguageHysteresis = {
        var detector = LanguageHysteresis()
        detector.setUserLanguages(Locale.preferredLanguages
            + UITextInputMode.activeInputModes.compactMap(\.primaryLanguage).filter { $0 != "dictation" && $0 != "emoji" })
        detector.setCheckableLanguages(UITextChecker.availableLanguages + ["en"])
        return detector
    }()
    private var ignored: Set<String> = []
    /// The rules' findings, and Apple Intelligence's, which are carried over an edit that leaves their words
    /// alone until the model's next answer (`SuggestionCarry`).
    @ObservationIgnored private var instant: [WritingSuggestion] = []
    @ObservationIgnored private var modelFindings: (found: [WritingSuggestion], text: String, language: String) = ([], "", "")
    private var proofreadTask: Task<Void, Never>?

    init() {
        text = UserDefaults.standard.string(forKey: Self.storageKey) ?? Self.sample
        refresh()
    }

    func refresh() {
        let current = text
        if current.allSatisfy(\.isWhitespace) { languageDetector.reset() }
        language = languageDetector.update(with: current)
        let language = language
        let result = WritingEngine.analyze(current, language: language)
        analysis = result
        instant = result.suggestions
        let carried = modelFindings.language == language ? SuggestionCarry.carried(modelFindings.found, from: modelFindings.text, to: current) : []
        modelFindings = (carried, current, language)
        combine()
        proofreadTask?.cancel()
        proofreadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            let found = await AIWriter.proofread(current, language: language)
            guard let self, !Task.isCancelled, self.text == current else { return }
            self.modelFindings = (found, current, language)
            self.combine()
        }
    }

    private func combine() {
        suggestions = WritingEngine.merge(instant, modelFindings.found).filter { !ignored.contains($0.ignoreKey) }
    }

    /// Applies a suggestion only if the text it refers to is still there.
    func apply(_ suggestion: WritingSuggestion) {
        let nsText = text as NSString
        guard let replacement = suggestion.replacement, NSMaxRange(suggestion.range) <= nsText.length,
              nsText.substring(with: suggestion.range) == suggestion.original else { refresh(); return }
        text = nsText.replacingCharacters(in: suggestion.range, with: replacement)
    }

    func ignore(_ suggestion: WritingSuggestion) {
        ignored.insert(suggestion.ignoreKey)
        combine()
    }

    /// Puts in every fix there is.
    func applyAll() { text = SuggestionCarry.applyingAll(suggestions, to: text) }

    /// Add to Dictionary: the word is right, here and wherever this device checks spelling.
    func learn(_ suggestion: WritingSuggestion) {
        UITextChecker.learnWord(suggestion.original)
        instant.removeAll { $0.isSpelling && $0.original == suggestion.original }
        modelFindings.found.removeAll { $0.isSpelling && $0.original == suggestion.original }
        combine()
    }

    /// The selection, or the whole document when nothing is selected; what Rewrite and Translate work on.
    private var chosenRange: NSRange {
        let length = (text as NSString).length
        return selection.length > 0 && NSMaxRange(selection) <= length ? selection : NSRange(location: 0, length: length)
    }

    /// Rewrites the selection, or the whole document when nothing is selected.
    func startRewrite() { startRewrite(tone, range: chosenRange) }

    /// The same words again, for another version.
    func retry(_ rewrite: Rewrite) {
        self.rewrite = nil
        startRewrite(rewrite.tone, range: rewrite.range)
    }

    private func startRewrite(_ tone: WritingTone, range: NSRange) {
        let document = text
        guard NSMaxRange(range) <= (document as NSString).length, !isRewriting else { return }
        let original = (document as NSString).substring(with: range)
        guard original.contains(where: \.isLetter) else { message = "There's nothing to rewrite yet."; return }
        isRewriting = true
        Task { [weak self] in
            let rewritten = await AIWriter.rewrite(original, tone: tone) ?? WritingEngine.rewrite(original, tone: tone)
            guard let self else { return }
            self.isRewriting = false
            guard self.text == document else { self.message = "The text changed while rewriting, so the rewrite was discarded."; return }
            self.rewrite = Rewrite(original: original, rewritten: rewritten, tone: tone, range: range)
        }
    }

    func accept(_ rewrite: Rewrite) {
        let ns = text as NSString
        guard NSMaxRange(rewrite.range) <= ns.length, ns.substring(with: rewrite.range) == rewrite.original else {
            message = "The text changed, so the rewrite was not applied."
            return
        }
        text = ns.replacingCharacters(in: rewrite.range, with: rewrite.rewritten)
        self.rewrite = nil
    }

    /// Translates the selection, or the whole document when nothing is selected.
    func startTranslation() {
        let range = chosenRange
        let original = (text as NSString).substring(with: range)
        guard original.contains(where: \.isLetter) else { message = "There's nothing to translate yet."; return }
        translationRange = range
        translation = TranslationFlow(original: original, translator: .app, device: UIDevice.thisDevice)
    }

    /// Puts a translation in place of what was translated, unless that text changed meanwhile.
    func acceptTranslation(_ translated: String, of original: String) {
        let ns = text as NSString
        guard NSMaxRange(translationRange) <= ns.length, ns.substring(with: translationRange) == original else {
            message = "The text changed while translating, so the translation was not applied."
            return
        }
        text = ns.replacingCharacters(in: translationRange, with: translated)
    }

    func clear() { text = "" }
}

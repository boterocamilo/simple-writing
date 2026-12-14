import AppKit
import Observation
import SimpleCore
import SimpleTranslate

/// The Mac window's document: its text, language, suggestions, and the rewrite and translation
/// previews. The SwiftUI window draws it; nothing here knows about views.
@MainActor @Observable
final class MacEditorModel {
    static let sample = "Hello team,\n\nI wanted to recieve your feedback on the proposal. We utilize the new workflow in order to make our approvals faster, and I think it will be very helpful!!\n\nThank you"
    private static let storageKey = "macDocument"

    var text: String {
        didSet {
            guard text != oldValue else { return }
            scheduleSave()
            refresh()
        }
    }
    /// The selection in the editor (UTF-16), so Translate can take just that.
    var selection = NSRange(location: 0, length: 0)

    private(set) var suggestions: [WritingSuggestion] = []
    private(set) var analysis = WritingAnalysis(suggestions: [], words: 0, readability: 100, tone: "Neutral")
    /// Harper's state, for the sidebar.
    var checkerStatus = HarperEngine.status
    /// A one-off message (a rewrite that couldn't apply, Launch at Login); stays until dismissed.
    var notice: String?
    /// Set while the document's language is one this Mac can't check.
    private(set) var languageNotice: String?

    /// Shown in a sheet until accepted or dismissed.
    var rewrite: Rewrite?
    private(set) var rewritingTone: WritingTone?
    var translation: Translation?

    struct Rewrite: Identifiable {
        let id = UUID()
        let original: String
        let rewritten: String
        let tone: WritingTone
    }

    /// A translation of the document or of `range` in it, offered with Replace.
    struct Translation: Identifiable {
        let id = UUID()
        let flow: TranslationFlow
        let range: NSRange
    }

    @ObservationIgnored let language = MacLanguage()
    /// Bumped when the language changes, so views that show it redraw (MacLanguage isn't observable).
    private(set) var languageRevision = 0
    @ObservationIgnored private var ignored: Set<String> = []
    @ObservationIgnored private var proofreadTask: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init() {
        text = UserDefaults.standard.string(forKey: Self.storageKey) ?? Self.sample
    }

    // MARK: Checking

    func refresh() {
        let current = text
        let code = language.update(with: current)
        languageRevision += 1
        let result = MacWritingEngine.analyze(current, language: code)
        analysis = result
        suggestions = result.suggestions.filter { !ignored.contains($0.ignoreKey) }
        languageNotice = language.canCheck ? nil : "Simple can't check \(language.name) on this Mac. Choose the language if that's wrong."
        proofreadTask?.cancel()
        proofreadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            let found = await AIWriter.proofread(current, language: code)
            guard let self, !Task.isCancelled, self.text == current, !found.isEmpty else { return }
            self.suggestions = WritingEngine.merge(result.suggestions, found).filter { !self.ignored.contains($0.ignoreKey) }
        }
    }

    /// Re-checks only if the editor still shows `caughtUp` (Harper finished a slow pass in the background).
    func refresh(ifShowing caughtUp: String) {
        if HarperEngine.same(text, caughtUp) { refresh() }
    }

    func chooseLanguage(_ code: String?) {
        language.pin(code)
        refresh()
    }

    /// Applies a suggestion only if the text it refers to is still there.
    func apply(_ suggestion: WritingSuggestion) {
        let ns = text as NSString
        guard let replacement = suggestion.replacement, NSMaxRange(suggestion.range) <= ns.length,
              ns.substring(with: suggestion.range) == suggestion.original else { refresh(); return }
        text = ns.replacingCharacters(in: suggestion.range, with: replacement)
    }

    /// Applies every suggestion that has a fix in one edit, so the document is checked again once.
    func applyAll() {
        text = Self.applyingAll(suggestions, to: text)
    }

    /// `text` with every fix put in, last first so the earlier ranges stay valid. A fix whose words changed,
    /// or that overlaps one already made, is left out.
    nonisolated static func applyingAll(_ suggestions: [WritingSuggestion], to text: String) -> String {
        let edited = NSMutableString(string: text)
        var limit = edited.length
        for suggestion in suggestions.sorted(by: { $0.range.location > $1.range.location }) {
            guard let replacement = suggestion.replacement, NSMaxRange(suggestion.range) <= limit,
                  edited.substring(with: suggestion.range) == suggestion.original else { continue }
            edited.replaceCharacters(in: suggestion.range, with: replacement)
            limit = suggestion.range.location
        }
        return edited as String
    }

    func ignore(_ suggestion: WritingSuggestion) {
        ignored.insert(suggestion.ignoreKey)
        suggestions.removeAll { $0.ignoreKey == suggestion.ignoreKey }
    }

    func newDocument() {
        language.reset()
        ignored = []
        text = ""
        refresh()   // even when the document was already empty
    }

    /// Saves a second after typing stops, not on every keystroke (each write wakes the defaults
    /// daemon and every defaults observer).
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, !Task.isCancelled else { return }
            self.saveNow()
        }
    }

    /// Writes the document now (the app is quitting).
    func saveNow() {
        saveTask?.cancel()
        UserDefaults.standard.set(text, forKey: Self.storageKey)
    }

    // MARK: Rewrite

    func startRewrite(_ tone: WritingTone) {
        let original = text
        guard original.contains(where: \.isLetter), rewritingTone == nil else { return }
        rewritingTone = tone
        Task { [weak self] in
            let rewritten = await AIWriter.rewrite(original, tone: tone) ?? WritingEngine.rewrite(original, tone: tone)
            guard let self else { return }
            self.rewritingTone = nil
            guard self.text == original else { self.notice = "The text changed while rewriting, so the rewrite was discarded."; return }
            self.rewrite = Rewrite(original: original, rewritten: rewritten, tone: tone)
        }
    }

    func accept(_ rewrite: Rewrite) {
        self.rewrite = nil
        guard text == rewrite.original else { notice = "The text changed, so the rewrite was not applied."; return }
        text = rewrite.rewritten
    }

    // MARK: Translate

    /// Translates the selection, or the whole document when nothing is selected.
    func startTranslation() {
        let ns = text as NSString
        let range = selection.length > 0 && NSMaxRange(selection) <= ns.length ? selection : NSRange(location: 0, length: ns.length)
        let original = ns.substring(with: range)
        guard original.contains(where: \.isLetter) else { notice = "There's nothing to translate yet."; return }
        translation = Translation(flow: TranslationFlow(original: original, translator: .shared, device: "this Mac"), range: range)
    }

    /// Puts the translation in place of what was translated, unless that text changed meanwhile.
    func acceptTranslation(_ translated: String, for translation: Translation) {
        self.translation = nil
        let ns = text as NSString
        guard NSMaxRange(translation.range) <= ns.length, ns.substring(with: translation.range) == translation.flow.original else {
            notice = "The text changed while translating, so the translation was not applied."
            return
        }
        text = ns.replacingCharacters(in: translation.range, with: translated)
    }
}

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
    /// The suggestion the keyboard is on; nil until a shortcut is used.
    private(set) var current: WritingSuggestion?
    /// Counts the shortcuts used. The views scroll to `current` when this changes, not when a re-check renews it.
    private(set) var steps = 0
    /// The text `current` was found in.
    @ObservationIgnored private var currentText = ""
    /// The Write page is on screen, so the shortcuts have something to act on.
    var isShown = false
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
        /// What was rewritten: the selection when there was one, else the whole document.
        let range: NSRange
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
    /// Harper's and the rules' findings, and Apple Intelligence's. The model's answer takes a second or more, so its
    /// findings are carried over an edit that leaves their words alone until the next one (`SuggestionCarry`).
    @ObservationIgnored private var instant: [WritingSuggestion] = []
    @ObservationIgnored private var modelFindings: (found: [WritingSuggestion], text: String, language: String) = ([], "", "")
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
        instant = result.suggestions
        let carried = modelFindings.language == code ? SuggestionCarry.carried(modelFindings.found, from: modelFindings.text, to: current) : []
        modelFindings = (carried, current, code)
        combine()
        languageNotice = language.canCheck ? nil : "Simple can't check \(language.name) on this Mac. Choose the language if that's wrong."
        proofreadTask?.cancel()
        proofreadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            let found = await AIWriter.proofread(current, language: code)
            guard let self, !Task.isCancelled, self.text == current else { return }
            self.modelFindings = (found, current, code)
            self.combine()
        }
    }

    private func combine() {
        suggestions = WritingEngine.merge(instant, modelFindings.found).filter { !ignored.contains($0.ignoreKey) }
        current = current.flatMap { SuggestionCarry.moved($0, in: suggestions, from: currentText, to: text) }
        currentText = text
    }

    // MARK: From the keyboard

    /// The first press picks the first suggestion; from then on the keys work the buttons of the one picked.
    func perform(_ shortcut: SuggestionShortcut) {
        defer { steps += 1; currentText = text }
        let ordered = suggestions.sorted { $0.range.location < $1.range.location }
        guard let current, let index = ordered.firstIndex(where: { $0.id == current.id }) else {
            self.current = ordered.first
            return
        }
        func show(_ step: Int) { if ordered.indices.contains(index + step) { self.current = ordered[index + step] } }
        switch shortcut {
        case .previous: show(-1)
        case .next: show(1)
        case .ignore:
            ignore(current)
            self.current = SuggestionCarry.next(in: suggestions, from: current.range.location)
        case .accept:
            guard current.replacement != nil else { return show(1) }
            apply(current)
            self.current = SuggestionCarry.next(in: suggestions, from: current.range.location)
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
        text = SuggestionCarry.applyingAll(suggestions, to: text)
    }

    func ignore(_ suggestion: WritingSuggestion) {
        ignored.insert(suggestion.ignoreKey)
        combine()
    }

    /// Add to Dictionary: the word is right, here and in every app that uses the Mac's dictionary.
    func learn(_ suggestion: WritingSuggestion) {
        NSSpellChecker.shared.learnWord(suggestion.original)
        if let harper = Harper.shared { DispatchQueue.global(qos: .utility).async { harper.addToDictionary(suggestion.original) } }
        instant.removeAll { $0.isSpelling && $0.original == suggestion.original }
        modelFindings.found.removeAll { $0.isSpelling && $0.original == suggestion.original }
        combine()
    }

    func newDocument() {
        language.reset()
        ignored = []
        modelFindings = ([], "", "")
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

    /// The selection, or the whole document when nothing is selected; what Rewrite and Translate work on.
    private var chosenRange: NSRange {
        let length = (text as NSString).length
        return selection.length > 0 && NSMaxRange(selection) <= length ? selection : NSRange(location: 0, length: length)
    }

    /// Rewrites the selection, or the whole document when nothing is selected.
    func startRewrite(_ tone: WritingTone) { startRewrite(tone, range: chosenRange) }

    /// The same words again, for another version.
    func retry(_ rewrite: Rewrite) {
        self.rewrite = nil
        startRewrite(rewrite.tone, range: rewrite.range)
    }

    private func startRewrite(_ tone: WritingTone, range: NSRange) {
        let document = text
        guard NSMaxRange(range) <= (document as NSString).length, rewritingTone == nil else { return }
        let original = (document as NSString).substring(with: range)
        guard original.contains(where: \.isLetter) else { notice = "There's nothing to rewrite yet."; return }
        rewritingTone = tone
        Task { [weak self] in
            let rewritten = await AIWriter.rewrite(original, tone: tone) ?? WritingEngine.rewrite(original, tone: tone)
            guard let self else { return }
            self.rewritingTone = nil
            guard self.text == document else { self.notice = "The text changed while rewriting, so the rewrite was discarded."; return }
            self.rewrite = Rewrite(original: original, rewritten: rewritten, tone: tone, range: range)
        }
    }

    func accept(_ rewrite: Rewrite) {
        self.rewrite = nil
        let ns = text as NSString
        guard NSMaxRange(rewrite.range) <= ns.length, ns.substring(with: rewrite.range) == rewrite.original else {
            notice = "The text changed, so the rewrite was not applied."
            return
        }
        text = ns.replacingCharacters(in: rewrite.range, with: rewrite.rewritten)
    }

    // MARK: Translate

    /// Translates the selection, or the whole document when nothing is selected.
    func startTranslation() {
        let range = chosenRange
        let original = (text as NSString).substring(with: range)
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

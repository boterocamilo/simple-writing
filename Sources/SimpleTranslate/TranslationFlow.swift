import Foundation
import Observation
import BergamotEngine

/// One translation, step by step, shared by the Mac card, the iOS sheet and the share extension:
/// detect the language → if a model is missing, ask before downloading it (the only network use
/// in Simple) → translate on the device, showing lines as they arrive → result.
///
/// SwiftUI observes it directly; AppKit sets `onChange`.
@MainActor @Observable
public final class TranslationFlow {

    public enum Step: Equatable, Sendable {
        case idle
        /// The language is unknown, unsupported, or the same as the target. The note says which.
        case chooseLanguage(note: String)
        /// The pairs to download, waiting for the user's yes.
        case consent(pairs: [String])
        case downloading(progress: Double)
        /// The text with the lines translated so far.
        case translating(partial: String)
        case result(String)
        case failed(String)
    }

    public let original: String
    public private(set) var step: Step = .idle
    public private(set) var source: String?
    public private(set) var target: String
    /// "this Mac" or "this iPhone", for the consent text.
    public let device: String
    /// Called after every step change, for views that don't observe (AppKit).
    @ObservationIgnored public var onChange: (() -> Void)?

    @ObservationIgnored private let translator: SimpleTranslator
    @ObservationIgnored private var work: Task<Void, Never>?

    /// `from` and `to` pin the direction (the Translate screen's language bar); without them the
    /// source is detected and the target is the remembered one.
    public init(original: String, translator: SimpleTranslator, device: String, from: String? = nil, to: String? = nil) {
        self.original = original
        self.translator = translator
        self.device = device
        let source = from ?? SimpleTranslator.detectLanguage(of: original)
        self.source = source
        target = to.flatMap { $0 != source ? $0 : nil } ?? translator.defaultTarget(for: source)
        sourceChoices = Self.sourceChoices(keeping: source)
    }

    /// Trades the two languages for the same text and starts again: for when the guess went the
    /// wrong way round. Does nothing when the target can't be translated from.
    public func swapLanguages() {
        guard let source, BergamotLanguages.sources.contains(target), BergamotLanguages.targets.contains(source) else { return }
        let oldTarget = target
        target = source
        self.source = oldTarget
        sourceChoices = Self.sourceChoices(keeping: oldTarget)
        start()
    }

    /// The other direction, as Apple's Translate does it: with a result, its translation becomes the
    /// text and the languages trade places (check a translation by translating it back); without one,
    /// the same text with the languages traded. Nil when the target can't be translated from.
    public func swapped() -> TranslationFlow? {
        guard let source, BergamotLanguages.sources.contains(target), BergamotLanguages.targets.contains(source) else { return nil }
        let text: String
        if case .result(let translated) = step { text = translated } else { text = original }
        cancel()
        return TranslationFlow(original: text, translator: translator, device: device, from: target, to: source)
    }

    // MARK: Steps

    /// Picks the next step for the current languages: choose, ask to download, or translate.
    public func start() {
        work?.cancel(); work = nil
        guard let source, source != target, BergamotLanguages.legs(from: source, to: target) != nil else {
            set(.chooseLanguage(note: chooseNote)); return
        }
        let missing = translator.missingPairs(from: source, to: target)
        if missing.isEmpty { translate() } else { set(.consent(pairs: missing)) }
    }

    public func setSource(_ code: String) {
        source = code
        sourceChoices = Self.sourceChoices(keeping: code)
        if source == target { target = translator.defaultTarget(for: code) }
        start()
    }

    public func setTarget(_ code: String) {
        target = code
        start()
    }

    /// The user said yes to the download.
    public func download() {
        guard case .consent(let pairs) = step else { return }
        set(.downloading(progress: 0))
        work = Task { [weak self, translator] in
            do {
                try await translator.download(pairs) { [weak self] fraction in
                    guard let self, case .downloading = self.step else { return }
                    self.set(.downloading(progress: fraction))
                }
                guard let self, !Task.isCancelled else { return }
                self.translate()
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.set(.failed(SimpleTranslator.message(for: error)))
            }
        }
    }

    /// Stops whatever runs (a download stops once nothing else wants it) and goes idle.
    public func cancel() {
        work?.cancel(); work = nil
        set(.idle)
    }

    private func translate() {
        guard let source else { set(.chooseLanguage(note: chooseNote)); return }
        set(.translating(partial: original))
        let target = target, original = original
        work = Task { [weak self, translator] in
            do {
                let translated = try await translator.translate(original, from: source, to: target) { [weak self] partial in
                    guard let self, !Task.isCancelled, case .translating = self.step else { return }
                    self.set(.translating(partial: partial))
                }
                guard let self, !Task.isCancelled else { return }
                translator.remember(target: target)
                translator.rememberPair(from: source, to: target)
                self.set(.result(translated))
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.set(.failed(SimpleTranslator.message(for: error)))
            }
        }
    }

    private func set(_ step: Step) {
        self.step = step
        onChange?()
    }

    /// Downloading or translating: the screen shouldn't be swiped away or the languages changed.
    public var isWorking: Bool {
        switch step {
        case .downloading, .translating: true
        default: false
        }
    }

    // MARK: Wording, shared by every screen

    /// Why the user has to choose a language.
    var chooseNote: String {
        if let source, source.count != 2 {
            return "Simple can't translate from \(Self.name(source)) yet. If that's wrong, choose the language below."
        }
        if let source {
            return source == target
                ? "The text is already in \(Self.name(target)). Choose another language."
                : "Mozilla doesn't offer this pair of languages."
        }
        return "Simple couldn't tell which language this is. Choose it below."
    }

    /// "Download Danish → English?" or "Download 2 language models?".
    public static func consentTitle(_ pairs: [String]) -> String {
        pairs.count == 1 ? "Download \(SimpleTranslator.describe(pair: pairs[0]))?" : "Download \(pairs.count) language models?"
    }

    /// What the download is, where it comes from, and what Mozilla sees.
    public func consentText(_ pairs: [String]) -> String {
        let what = pairs.map(SimpleTranslator.describe(pair:)).joined(separator: " and ")
        return "Simple translates on \(device). To do that it needs the \(what) model, a download "
            + "of about 20–40 MB\(pairs.count > 1 ? " each" : "") from Mozilla. Mozilla sees your IP address "
            + "and the languages, never your text. After that, translation works offline here."
    }

    /// "Danish → English" for the current languages.
    public var direction: String { "\(Self.name(source ?? "")) → \(Self.name(target))" }

    public static func name(_ code: String) -> String { BergamotLanguages.name(of: code) }

    /// Languages for a "from" picker: everything translatable, plus the detected language if
    /// the catalogue can't translate from it (so the picker never claims another language).
    /// Sorted once per change, never while a view draws.
    public private(set) var sourceChoices: [String] = []
    public var targetChoices: [String] { Self.sortedTargets }

    private static let sortedSources = sorted(BergamotLanguages.sources.filter { $0.count == 2 })
    private static let sortedTargets = sorted(BergamotLanguages.targets)
    /// Every language text can be translated from or into, sorted by name once.
    public static var sortedSourceChoices: [String] { sortedSources }
    public static var sortedTargetChoices: [String] { sortedTargets }

    static func sourceChoices(keeping extra: String?) -> [String] {
        guard let extra, !sortedSources.contains(extra) else { return sortedSources }
        return sorted(sortedSources + [extra])
    }

    static func sorted(_ codes: [String]) -> [String] {
        codes.sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
    }
}

/// One sheet per translation (SwiftUI's `sheet(item:)`).
extension TranslationFlow: Identifiable {}

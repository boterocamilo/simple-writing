import Foundation
import NaturalLanguage
@_exported import BergamotEngine
import SimpleCore

/// Translation for Simple's apps and share extension, with Bergamot running on the device.
/// Models download from Mozilla once per language pair, only after the user agrees
/// (`TranslationFlow` asks); after that, translation works offline.
///
/// The keyboard never links this: it needs WebKit (lint enforces it).
@MainActor
public final class SimpleTranslator {
    /// The App Group the iOS app and its share extension share models and settings through.
    public nonisolated static let appGroup = "group.app.simplewrite"
    /// The remembered target language. Settings' "Translate Into", the Translate screens and every
    /// flow read and write this one key.
    public nonisolated static let targetKey = "translationTarget"

    public let packs: LanguagePackManager
    private let engine: BergamotTranslationService
    private let defaults: UserDefaults

    /// - Parameters:
    ///   - storage: where models live; `defaultStorage()` picks the App Group when there is one.
    ///   - defaults: where the last target language is remembered.
    ///   - hostView: where the hidden engine view lives. iOS needs one (a detached view is
    ///     throttled); the Mac runs detached, with the 20 s idle teardown (spike S4).
    public init(
        storage: LanguagePackStorage? = nil,
        session: URLSession = .shared,
        defaults: UserDefaults = .standard,
        hostView: BergamotHostView? = nil
    ) {
        packs = LanguagePackManager(storage: storage ?? Self.defaultStorage(), session: session)
        engine = BergamotTranslationService(packManager: packs, hostView: hostView)
        self.defaults = defaults
    }

    /// The App Group's model folder when this process has the entitlement, else
    /// `Application Support/Simple/BergamotModels`.
    public nonisolated static func defaultStorage(appGroup: String? = SimpleTranslator.platformAppGroup) -> LanguagePackStorage {
        if let appGroup, let shared = LanguagePackStorage.appGroup(appGroup) { return shared }
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return LanguagePackStorage(root: base.appendingPathComponent("Simple/BergamotModels", isDirectory: true))
    }

    /// The App Group on iOS. Never on macOS: the Mac app has no group entitlement, and touching
    /// another group's container there asks the user for permission.
    public nonisolated static var platformAppGroup: String? {
        #if os(iOS)
        appGroup
        #else
        nil
        #endif
    }

    /// Settings shared by the iOS app and its share extension, or `.standard` without the App Group.
    public nonisolated static func sharedDefaults() -> UserDefaults {
        guard let group = platformAppGroup,
              FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil else { return .standard }
        return UserDefaults(suiteName: group) ?? .standard
    }

    // MARK: Languages

    /// The catalogue code of `text`'s language, or `nil` when it is too short or unsupported.
    /// The two letters "ok" are not a language, so very short text gives `nil`.
    public nonisolated static func detectLanguage(of text: String) -> String? {
        guard text.count(where: \.isLetter) >= 3 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(2_000)))
        let ranked = recognizer.languageHypotheses(withMaximum: 3).sorted { $0.value > $1.value }
        for (language, confidence) in ranked where confidence >= 0.3 {
            if let code = BergamotLanguages.normalize(language.rawValue), BergamotLanguages.sources.contains(code) {
                return code
            }
        }
        return nil
    }

    /// Where to translate `source` text: the saved choice, else the first preferred system
    /// language we can translate into, else English. Never the source itself.
    public func defaultTarget(for source: String?) -> String {
        var candidates: [String] = []
        if let saved = defaults.string(forKey: Self.targetKey) { candidates.append(saved) }
        candidates += Locale.preferredLanguages.compactMap(BergamotLanguages.normalize)
        candidates += ["en", "es"]
        return candidates.first { BergamotLanguages.targets.contains($0) && $0 != source } ?? "en"
    }

    public func remember(target: String) { defaults.set(target, forKey: Self.targetKey) }

    nonisolated static let recentKey = "translationRecentPairs"

    /// The last directions translated, newest first, at most four: quick choices such as
    /// Spanish → English and English → Spanish.
    public var recentPairs: [LanguagePair] {
        (defaults.stringArray(forKey: Self.recentKey) ?? []).compactMap { key in
            let parts = key.split(separator: ">").map(String.init)
            return parts.count == 2 ? LanguagePair(from: parts[0], to: parts[1]) : nil
        }
    }

    public func rememberPair(from source: String, to target: String) {
        let key = "\(source)>\(target)"
        let list = [key] + (defaults.stringArray(forKey: Self.recentKey) ?? []).filter { $0 != key }
        defaults.set(Array(list.prefix(4)), forKey: Self.recentKey)
    }

    /// The language pairs still to download for `source` → `target` (empty when ready offline).
    public func missingPairs(from source: String, to target: String) -> [String] {
        (BergamotLanguages.legs(from: source, to: target) ?? []).filter { !packs.storage.isInstalled($0) }
    }

    /// Downloads `pairs` one after another. Progress reports 0...1 over all of them.
    public func download(_ pairs: [String], progress: @escaping @MainActor (Double) -> Void) async throws {
        for (index, pair) in pairs.enumerated() {
            let watcher = Task { @MainActor [packs] in
                while !Task.isCancelled {
                    if case .downloading(let fraction) = packs.states[pair] {
                        progress((Double(index) + fraction) / Double(pairs.count))
                    }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
            defer { watcher.cancel() }
            try await packs.ensureInstalled(pair)
        }
        progress(1)
    }

    // MARK: Translate

    /// Translates `text` line by line, keeping its layout. `partial` receives the whole text
    /// with the lines translated so far, for a live preview. The pairs must be installed.
    public func translate(
        _ text: String, from source: String, to target: String,
        partial: (@MainActor (String) -> Void)? = nil
    ) async throws -> String {
        let layout = TranslationLayout(text)
        guard !layout.segments.isEmpty else { return text }
        guard BergamotLanguages.legs(from: source, to: target) != nil else { throw BergamotError.unsupportedPairing }
        var done: [String: String] = [:]
        let result = try await engine.translateBatch(
            layout.segments, from: Locale.Language(identifier: source), to: Locale.Language(identifier: target),
            onChunk: { chunk in
                done.merge(chunk) { _, new in new }
                partial?(layout.joined(with: done))
            }
        )
        return layout.joined(with: result)
    }

    /// Frees the engine now (the app is going away or memory is tight).
    public func shutdown() { engine.shutdown() }

    /// Installed pairs with their size on disk, for settings screens.
    public func installed() -> [(pair: String, bytes: Int64)] {
        packs.storage.installedPairs().map { ($0, packs.storage.size(of: $0)) }
    }

    public func remove(_ pair: String) { packs.remove(pair) }

    /// "Danish → English".
    public nonisolated static func describe(pair: String) -> String {
        "\(BergamotLanguages.name(of: String(pair.prefix(2)))) → \(BergamotLanguages.name(of: String(pair.suffix(2))))"
    }

    /// A message for an error the user can act on.
    public nonisolated static func message(for error: Error) -> String {
        switch error as? BergamotError {
        case .unsupportedPairing: return "Mozilla doesn't offer a model for this pair of languages yet."
        case .downloadFailed, .checksumMismatch: return "The language download didn't finish. Check your connection and try again."
        case .engineUnavailable, .badResponse: return "The translator couldn't start. Try again."
        case .timedOut: return "The translator stopped answering, so Simple restarted it. Try again."
        case .notInstalled: return "This language isn't downloaded yet."
        case nil:
            switch (error as? URLError)?.code {
            case .notConnectedToInternet?: return "You're offline. Downloading a language needs the internet once."
            case .timedOut?, .networkConnectionLost?, .cannotFindHost?, .cannotConnectToHost?, .dnsLookupFailed?, .secureConnectionFailed?:
                return "The language download didn't finish. Check your connection and try again."
            default: return "Translation didn't finish. Try again."
            }
        }
    }
}

/// A translation direction, such as Spanish → English. Identified by both languages, so Spanish →
/// English and Spanish → French are different chips.
public struct LanguagePair: Hashable, Sendable, Identifiable {
    public let from: String
    public let to: String
    public init(from: String, to: String) { self.from = from; self.to = to }
    public var id: String { "\(from)>\(to)" }
}

import Foundation
#if canImport(WebKit)

/// Offline translation with Bergamot (Marian-NMT compiled to WASM), fully on device once a
/// pair is downloaded. Non-English pairs pivot through English (`da→es` = `daen` + `enes`).
///
/// ```swift
/// let packs = LanguagePackManager(storage: .appGroup("group.app.simplewrite") ?? LanguagePackStorage())
/// let translator = BergamotTranslationService(packManager: packs, hostView: SuperviewHostView { view.window })
/// let out = try await translator.translateBatch(["Hej"], from: .init(identifier: "da"), to: .init(identifier: "en"), onChunk: nil)
/// ```
@MainActor
public final class BergamotTranslationService: BatchTranslationEngine, ObservableObject {

    /// Seconds of inactivity before the engine is torn down. Under spike S4's ~30–40 s
    /// demotion of a detached engine on macOS, and it gives back ~350 MB.
    public nonisolated static let defaultIdleTimeout: TimeInterval = 20

    private let packManager: LanguagePackManager
    private let host: BergamotEngineHost

    /// Segments per worker round trip: small enough to stream the first results quickly,
    /// large enough to amortise the bridge cost.
    private let chunkSize = 24

    /// - Parameters:
    ///   - hostView: where the hidden web view lives (detached when `nil`). On iOS pass a `SuperviewHostView`, or
    ///     long batches stall when iOS throttles a detached web view.
    ///   - blockNetwork: block every load from the engine page except its own assets.
    ///   - idleTimeout: tear the engine down after this many idle seconds; `nil` keeps it.
    public init(
        packManager: LanguagePackManager,
        hostView: BergamotHostView? = nil,
        blockNetwork: Bool = true,
        idleTimeout: TimeInterval? = BergamotTranslationService.defaultIdleTimeout
    ) {
        self.packManager = packManager
        self.recyclesEngine = hostView == nil
        self.host = BergamotEngineHost(
            storage: packManager.storage, hostView: hostView ?? DetachedHostView(),
            blockNetwork: blockNetwork, idleTimeout: idleTimeout
        )
    }

    /// A detached engine (no host view) is replaced after this long, between chunks of a batch.
    public static let recycleAfter: TimeInterval = 25
    private let recyclesEngine: Bool

    /// Whether the engine web view (and its WebContent process) exists right now.
    public var isEngineRunning: Bool { host.isRunning }

    /// Starts the engine ahead of the first request, such as when a translate screen opens.
    public func prewarm() async throws { try await host.prewarm() }

    /// Destroys the engine now, for a memory warning or an extension leaving the screen.
    public func shutdown() { host.shutdown() }

    public func canTranslate(from source: Locale.Language?, to target: Locale.Language) async -> Bool {
        resolveLegs(from: source, to: target) != nil
    }

    public func translateBatch(
        _ texts: [String],
        from source: Locale.Language?,
        to target: Locale.Language,
        onChunk: (@MainActor ([String: String]) -> Void)?
    ) async throws -> [String: String] {
        guard let legPairs = resolveLegs(from: source, to: target) else {
            throw BergamotError.unsupportedPairing
        }

        // Every required pair (both legs for a pivot) must be on disk.
        for pair in legPairs {
            try await packManager.ensureInstalled(pair)
        }

        // Dedupe, keeping the caller's order.
        var seen = Set<String>()
        let unique = texts.filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !unique.isEmpty else { return [:] }

        let pairTuples = legPairs.map { (from: String($0.prefix(2)), to: String($0.suffix(2))) }

        var result: [String: String] = [:]
        var index = 0
        while index < unique.count {
            try Task.checkCancellation()   // a closed card stops between chunks, freeing the engine
            // A detached web view slows down once the system demotes it; start a fresh one between chunks.
            if recyclesEngine { host.recycleIfOlder(than: Self.recycleAfter) }
            let slice = Array(unique[index..<min(index + chunkSize, unique.count)])
            index += chunkSize
            let translated = try await host.translate(pairs: pairTuples, texts: slice)
            var chunkMap: [String: String] = [:]
            for (original, out) in zip(slice, translated) where !out.isEmpty {
                result[original] = out
                chunkMap[original] = out
            }
            if !chunkMap.isEmpty { onChunk?(chunkMap) }
        }
        return result
    }

    /// The engine host, for tests and diagnostics in this package.
    var engineHost: BergamotEngineHost { host }

    // MARK: - Pairing

    /// The ordered pair keys for `source` → `target`, or `nil` when unsupported or the source
    /// is unknown.
    private func resolveLegs(from source: Locale.Language?, to target: Locale.Language) -> [String]? {
        guard let s = code(source), let t = code(target) else { return nil }
        return BergamotModelCatalog.legs(from: s, to: t)
    }

    private func code(_ language: Locale.Language?) -> String? {
        guard let identifier = language?.languageCode?.identifier, identifier.count == 2 else { return nil }
        return identifier.lowercased()
    }
}
#endif

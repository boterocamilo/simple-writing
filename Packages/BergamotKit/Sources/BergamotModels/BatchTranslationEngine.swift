import Foundation
import os

/// Engine-agnostic seam for batch translation. Unchanged from The Browser, so a host that
/// already talks to `BatchTranslationEngine` adopts the package without changes.
///
/// It lives in BergamotModels (no WebKit) so code that only names the protocol, such as a
/// keyboard handing work to the app, does not pull in the engine.
@MainActor
public protocol BatchTranslationEngine: AnyObject {

    /// Whether this engine can translate `source` → `target`. A concrete source is required
    /// to pick a model. Returns `true` for a supported pairing even if the model still needs
    /// downloading; `translateBatch` downloads it on first use.
    func canTranslate(from source: Locale.Language?, to target: Locale.Language) async -> Bool

    /// Translates `texts` (deduplicated internally) and returns a `text -> translation` map.
    /// `onChunk` fires on the main actor with each finished sub-batch, for progressive display.
    /// Throws on an unsupported pairing, a failed download or an engine error.
    func translateBatch(
        _ texts: [String],
        from source: Locale.Language?,
        to target: Locale.Language,
        onChunk: (@MainActor ([String: String]) -> Void)?
    ) async throws -> [String: String]
}

/// Errors from the translation engine and its model downloads.
public enum BergamotError: Error, Sendable, Equatable {
    case unsupportedPairing
    case notInstalled
    case engineUnavailable
    case badResponse
    case downloadFailed(String)
    case checksumMismatch(String)
    /// The engine stopped answering; it was torn down and the next request starts a fresh one.
    case timedOut
}

/// The package's own log (seam 1: replaces The Browser's `AppLogger.translation`).
/// Read it with `log stream --predicate 'subsystem == "app.simplewrite.bergamot"'`.
public enum BergamotLog {
    public static let subsystem = "app.simplewrite.bergamot"
    public static let models = Logger(subsystem: subsystem, category: "models")
    public static let engine = Logger(subsystem: subsystem, category: "engine")
}

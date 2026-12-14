import Foundation
import CryptoKit

/// Downloads and caches language pairs on demand. Each pair is three files fetched from the
/// Remote Settings CDN, checked against their SHA-256, and moved atomically into
/// `<root>/<pair>/` under canonical names.
///
/// Changes from The Browser:
/// - The URL session is injected (tests stub it; a host can pick its own policy).
/// - Files are hashed while streaming from disk in 1 MB chunks, off the main actor, instead
///   of being read whole into memory (a ~31 MB spike per model file before).
/// - `remove(_:)` resets the pair's state.
@MainActor
public final class LanguagePackManager: ObservableObject {

    public enum PackState: Equatable, Sendable {
        case idle
        case downloading(Double)   // 0...1 across the pair's files
        case installed
        case failed
    }

    /// Per-pair download state, for settings and translate screens.
    @Published public private(set) var states: [String: PackState] = [:]

    public let storage: LanguagePackStorage
    private let session: URLSession

    private var inflight: [String: Task<Void, Error>] = [:]
    /// Callers awaiting each pair's download, and how many of them were cancelled. When every
    /// caller has given up, the download stops.
    private var waiting: [String: Int] = [:]
    private var abandoned: [String: Int] = [:]
    private var recordsCache: [RemoteSettingsModelRecord]?
    private var recordsTask: Task<[RemoteSettingsModelRecord], Error>?

    public init(storage: LanguagePackStorage = LanguagePackStorage(), session: URLSession = .shared) {
        self.storage = storage
        self.session = session
    }

    /// Ensures `pair` is downloaded and verified (no-op if installed). Concurrent calls for the
    /// same pair share one download. Cancelling the calling task stops the download once no
    /// other caller still wants it; the pair's state then goes back to none.
    public func ensureInstalled(_ pair: String) async throws {
        if storage.isInstalled(pair) {
            states[pair] = .installed
            return
        }
        let task = inflight[pair] ?? startDownload(pair)
        waiting[pair, default: 0] += 1
        defer { waiting[pair, default: 1] -= 1 }
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            Task { @MainActor [weak self] in self?.abandon(pair, task) }
        }
    }

    private func startDownload(_ pair: String) -> Task<Void, Error> {
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.performDownload(pair)
                self.finished(pair)
            } catch {
                self.finished(pair)
                // A failure may come from a stale catalogue (a republished model), so fetch it afresh next time.
                self.recordsCache = nil
                self.states[pair] = Self.isCancellation(error) ? nil : .failed
                throw error
            }
        }
        inflight[pair] = task
        return task
    }

    private func finished(_ pair: String) {
        inflight[pair] = nil
        abandoned[pair] = nil
    }

    private func abandon(_ pair: String, _ task: Task<Void, Error>) {
        guard inflight[pair] == task else { return }
        abandoned[pair, default: 0] += 1
        if abandoned[pair, default: 0] >= waiting[pair, default: 0] {
            BergamotLog.models.notice("Bergamot download cancelled: \(pair, privacy: .public)")
            task.cancel()
        }
    }

    nonisolated static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    /// Deletes a pair and forgets its state.
    public func remove(_ pair: String) {
        storage.remove(pair)
        states[pair] = nil
    }

    // MARK: - Download

    private func performDownload(_ pair: String) async throws {
        states[pair] = .downloading(0)
        let files = try await filesFor(pair)

        let fm = FileManager.default
        try fm.createDirectory(at: storage.root, withIntermediateDirectories: true)
        sweepStaleDownloads()
        // A folder of our own: the app and an extension sharing the root may download the same pair.
        let tmpDir = storage.root.appendingPathComponent(".tmp-\(pair)-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        var done = 0
        for (file, url, expectedHash) in files {
            try Task.checkCancellation()
            let (downloaded, response) = try await session.download(from: url)
            let destination = tmpDir.appendingPathComponent(file.rawValue)
            // Move first: the session's temporary file is ours to dispose of.
            try fm.moveItem(at: downloaded, to: destination)
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            guard status == 200 else {
                throw BergamotError.downloadFailed("\(file.rawValue) HTTP \(status)")
            }
            let hex = try await Self.sha256Hex(of: destination)
            guard hex == expectedHash.lowercased() else {
                throw BergamotError.checksumMismatch(file.rawValue)
            }
            done += 1
            states[pair] = .downloading(Double(done) / Double(files.count))
        }

        try Task.checkCancellation()
        let finalDir = storage.directory(for: pair)
        if storage.isInstalled(pair) {
            // Another process sharing this root finished first; keep its copy, which may be in use.
            states[pair] = .installed
            return
        }
        try? fm.removeItem(at: finalDir)   // a partial folder, never a complete pair
        try fm.moveItem(at: tmpDir, to: finalDir)
        excludeFromBackup(finalDir)
        states[pair] = .installed
        BergamotLog.models.notice("Bergamot pair installed: \(pair, privacy: .public)")
    }

    /// Removes temporary download folders left by a crash more than an hour ago.
    private func sweepStaleDownloads() {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: storage.root.path)) ?? []
        for name in names where name.hasPrefix(".tmp-") {
            let url = storage.root.appendingPathComponent(name)
            let modified = (try? fm.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
            if let modified, modified.timeIntervalSinceNow < -3_600 { try? fm.removeItem(at: url) }
        }
    }

    /// SHA-256 of a file, read in 1 MB chunks so a model never sits in memory whole.
    /// Nonisolated and async, so it runs on the global executor, off the main actor.
    public nonisolated static func sha256Hex(of url: URL) async throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The model, lex and vocab files for `pair`: the newest record of each type, as a CDN URL
    /// and expected hash. Throws `unsupportedPairing` when the pair isn't a single-vocab model
    /// set the engine can load (split src/trg vocab pairs, such as into CJK, are not).
    private func filesFor(_ pair: String) async throws -> [(BergamotModelCatalog.File, URL, String)] {
        let from = String(pair.prefix(2)), to = String(pair.suffix(2))
        let all = try await records()
        func newest(_ type: String) -> RemoteSettingsModelRecord? {
            all.filter { $0.fromLang == from && $0.toLang == to && $0.fileType == type }
               .max { ($0.lastModified ?? 0) < ($1.lastModified ?? 0) }
        }
        guard let model = newest("model"), let lex = newest("lex"), let vocab = newest("vocab") else {
            throw BergamotError.unsupportedPairing
        }
        func spec(_ record: RemoteSettingsModelRecord, _ file: BergamotModelCatalog.File) throws
            -> (BergamotModelCatalog.File, URL, String) {
            guard let attachment = record.attachment,
                  let url = URL(string: BergamotModelCatalog.attachmentsBaseURL + attachment.location) else {
                throw BergamotError.unsupportedPairing
            }
            return (file, url, attachment.hash)
        }
        return [try spec(model, .model), try spec(lex, .lex), try spec(vocab, .vocab)]
    }

    private func records() async throws -> [RemoteSettingsModelRecord] {
        if let cached = recordsCache { return cached }
        if let task = recordsTask { return try await task.value }
        let session = self.session
        let task = Task { () -> [RemoteSettingsModelRecord] in
            let (data, response) = try await session.data(from: BergamotModelCatalog.recordsURL)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw BergamotError.downloadFailed("records")
            }
            return try JSONDecoder().decode(RemoteSettingsModelResponse.self, from: data).data
        }
        recordsTask = task
        do {
            let result = try await task.value
            recordsCache = result
            recordsTask = nil
            return result
        } catch {
            recordsTask = nil
            throw error
        }
    }

    private func excludeFromBackup(_ url: URL) {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}

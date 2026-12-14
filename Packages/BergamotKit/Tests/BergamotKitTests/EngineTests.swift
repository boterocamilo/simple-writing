import Foundation
import Network
import Testing
import WebKit
@testable import BergamotEngine

/// Drives the real engine (custom-scheme WKWebView, Web Worker, WASM) under macOS WebKit.
/// Ported from The Browser's BergamotEngineSmokeTests, without the hard-coded scratchpad path.
///
/// The translation tests need an `ende` pair on disk with canonical names
/// (`model.bin`, `lex.bin`, `vocab.spm`), in `$BERGAMOT_MODELS/ende` or Plain's test cache
/// `~/Library/Caches/PlainTests/ende`. They are skipped when neither exists.
@Suite(.serialized) @MainActor struct EngineTests {

    nonisolated static let modelsRoot: URL? = {
        let candidates = [
            ProcessInfo.processInfo.environment["BERGAMOT_MODELS"].map { URL(fileURLWithPath: $0) },
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/PlainTests")
        ].compactMap { $0 }
        return candidates.first { LanguagePackStorage(root: $0).isInstalled("ende") }
    }()

    /// A temporary storage root whose `ende` links to the staged models.
    func stagedStorage() throws -> LanguagePackStorage {
        let storage = LanguagePackStorage(root: temporaryRoot())
        if let source = Self.modelsRoot {
            try FileManager.default.createDirectory(at: storage.root, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(
                at: storage.directory(for: "ende"), withDestinationURL: source.appendingPathComponent("ende")
            )
        }
        return storage
    }

    @Test(.enabled(if: EngineTests.modelsRoot != nil, "no staged en→de models"))
    func translatesEnglishToGerman() async throws {
        let storage = try stagedStorage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let service = BergamotTranslationService(packManager: LanguagePackManager(storage: storage), idleTimeout: nil)
        defer { service.shutdown() }

        let texts = ["Hello, world. How are you today?", "The quick brown fox jumps over the lazy dog."]
        var chunks = 0
        let started = Date()
        let out = try await service.translateBatch(
            texts, from: Locale.Language(identifier: "en"), to: Locale.Language(identifier: "de"),
            onChunk: { _ in chunks += 1 }
        )
        print("BERGAMOT en→de in \(Int(Date().timeIntervalSince(started) * 1000)) ms (cold): \(out)")

        #expect(out.count == texts.count)
        #expect(chunks == 1)
        let first = try #require(out[texts[0]])
        #expect(!first.isEmpty && first != texts[0])
        #expect(first.localizedCaseInsensitiveContains("Hallo"), "unexpected German: \(first)")
    }

    /// More than one chunk (24 segments each), the shape of a long document.
    @Test(.enabled(if: EngineTests.modelsRoot != nil, "no staged en→de models"))
    func translatesManyChunksInOrder() async throws {
        let storage = try stagedStorage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let service = BergamotTranslationService(packManager: LanguagePackManager(storage: storage), idleTimeout: nil)
        defer { service.shutdown() }

        let texts = (1...50).map { "This is sentence number \($0) about the weather." }
        var chunkSizes: [Int] = []
        let out = try await service.translateBatch(
            texts + ["", texts[0]],   // empties and duplicates are dropped
            from: Locale.Language(identifier: "en"), to: Locale.Language(identifier: "de"),
            onChunk: { chunkSizes.append($0.count) }
        )
        #expect(out.count == texts.count)
        #expect(chunkSizes == [24, 24, 2])
        #expect(out[texts[49]]?.contains("50") == true)
    }

    @Test func pairsOutsideTheSchemeAreUnsupported() async throws {
        let service = BergamotTranslationService(packManager: LanguagePackManager(storage: LanguagePackStorage(root: temporaryRoot())))
        #expect(await service.canTranslate(from: Locale.Language(identifier: "da"), to: Locale.Language(identifier: "es")))
        #expect(!(await service.canTranslate(from: nil, to: Locale.Language(identifier: "en"))))
        #expect(!(await service.canTranslate(from: Locale.Language(identifier: "en"), to: Locale.Language(identifier: "en"))))
        await #expect(throws: BergamotError.unsupportedPairing) {
            _ = try await service.translateBatch(["x"], from: nil, to: Locale.Language(identifier: "en"), onChunk: nil)
        }
    }

    /// The engine boots without models (worker + WASM only), is torn down when idle, and
    /// boots again on the next request.
    @Test func idleTeardownGivesTheEngineBackAndItReboots() async throws {
        let storage = LanguagePackStorage(root: temporaryRoot())
        let service = BergamotTranslationService(packManager: LanguagePackManager(storage: storage), idleTimeout: 0.3)
        defer { service.shutdown() }

        try await service.prewarm()
        #expect(service.isEngineRunning)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        #expect(!service.isEngineRunning, "idle engine was not torn down")

        try await service.prewarm()
        #expect(service.isEngineRunning, "engine did not re-boot")
        service.shutdown()
        #expect(!service.isEngineRunning)
    }

    /// A shutdown while the engine is still starting wins: the boot gives up instead of bringing
    /// back an engine nobody wants, and the next request starts cleanly.
    @Test func shutdownDuringBootLeavesNoEngine() async throws {
        let service = BergamotTranslationService(packManager: LanguagePackManager(storage: LanguagePackStorage(root: temporaryRoot())), idleTimeout: nil)
        defer { service.shutdown() }
        let boot = Task { try await service.prewarm() }
        await Task.yield()
        service.shutdown()
        _ = await boot.result
        try await Task.sleep(nanoseconds: 1_500_000_000)
        #expect(!service.isEngineRunning, "the engine came back after shutdown")

        try await service.prewarm()
        #expect(service.isEngineRunning)
    }

    /// A shutdown (memory warning) during a translation fails it at once, not after the timeout.
    @Test(.enabled(if: EngineTests.modelsRoot != nil, "no staged en→de models"))
    func shutdownFailsATranslationInFlight() async throws {
        let storage = try stagedStorage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let service = BergamotTranslationService(packManager: LanguagePackManager(storage: storage), idleTimeout: nil)
        defer { service.shutdown() }
        try await service.prewarm()
        let texts = (1...24).map { "This is a fairly long sentence number \($0) about many different things." }
        let work = Task { try await service.engineHost.translate(pairs: [(from: "en", to: "de")], texts: texts) }
        try await Task.sleep(nanoseconds: 50_000_000)
        let started = Date()
        service.shutdown()
        let result = await work.result
        #expect(Date().timeIntervalSince(started) < 1, "the stranded request waited")
        if case .success = result { return }   // finished before the shutdown landed: fine
        #expect(throws: BergamotError.engineUnavailable) { try result.get() }
    }

    @Test func theRuleListIsNamedAfterItsRules() {
        #expect(BergamotNetworkBlock.identifier.hasPrefix("app.simplewrite.bergamot.block-all-but-assets."))
        #expect(BergamotNetworkBlock.identifier.count > "app.simplewrite.bergamot.block-all-but-assets.".count + 8)
    }

    /// The scheme handler only serves the engine's own files and well-formed pair keys.
    @Test func schemeHandlerServesOnlyKnownFiles() {
        let handler = BergamotAssetSchemeHandler(storage: LanguagePackStorage(root: temporaryRoot()))
        func served(_ path: String) -> Bool {
            URL(string: "bergamot-asset://engine" + path).map { handler.resolve($0).0 != nil } ?? false
        }
        #expect(served("/engine.html"))
        #expect(served("/bergamot-translator-worker.wasm"))
        #expect(handler.resolve(URL(string: "bergamot-asset://engine/bergamot-translator-worker.wasm")!).1 == "application/wasm")
        #expect(served("/models/ende/model.bin"))
        #expect(!served("/models/../model.bin"))
        #expect(!served("/models/EN-D/model.bin"))
        #expect(!served("/models/ende/secrets.txt"))
        #expect(!served("/ATTRIBUTION.txt"))
        #expect(!served("/etc/passwd"))
    }

    /// With the rule list on, the engine page cannot open a connection, even to loopback.
    /// The control run, with the rule off, proves the probe would have connected.
    @Test func theEnginePageCannotReachTheNetwork() async throws {
        let listener = try LoopbackListener()
        defer { listener.stop() }
        let port = try await listener.ready()
        let probe = """
        try { await fetch(url, {cache: "no-store"}); return "loaded"; }
        catch (e) { return "failed: " + e.message; }
        """
        let url = "http://127.0.0.1:\(port)/probe"

        let blocked = BergamotTranslationService(packManager: LanguagePackManager(storage: LanguagePackStorage(root: temporaryRoot())))
        defer { blocked.shutdown() }
        let blockedResult = try await blocked.engineHost.evaluate(probe, arguments: ["url": url]) as? String
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(listener.connections == 0, "blocked page reached loopback (\(blockedResult ?? "nil"))")
        #expect(blockedResult?.hasPrefix("failed") == true)

        let open = BergamotTranslationService(
            packManager: LanguagePackManager(storage: LanguagePackStorage(root: temporaryRoot())), blockNetwork: false
        )
        defer { open.shutdown() }
        _ = try await open.engineHost.evaluate(probe, arguments: ["url": url])
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(listener.connections > 0, "control run never connected, so the blocked result proves nothing")
    }
}

/// A TCP listener on 127.0.0.1 that counts connections and drops them.
final class LoopbackListener: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "bergamotkit.loopback")
    private let lock = NSLock()
    private var count = 0

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            self?.lock.withLock { self?.count += 1 }
            connection.cancel()
        }
    }

    var connections: Int { lock.withLock { count } }

    func ready() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
            nonisolated(unsafe) var resumed = false   // only touched on `queue`
            listener.stateUpdateHandler = { [listener] state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    resumed = true
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error):
                    resumed = true
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() { listener.cancel() }
}

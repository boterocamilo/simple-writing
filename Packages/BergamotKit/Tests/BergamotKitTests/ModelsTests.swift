import Foundation
import CryptoKit
import Testing
@testable import BergamotModels

@Suite struct CatalogTests {
    @Test func legsChainThroughEnglish() {
        #expect(BergamotModelCatalog.legs(from: "en", to: "de") == ["ende"])
        #expect(BergamotModelCatalog.legs(from: "da", to: "en") == ["daen"])
        #expect(BergamotModelCatalog.legs(from: "da", to: "es") == ["daen", "enes"])
        #expect(BergamotModelCatalog.legs(from: "en", to: "en") == nil)
        #expect(BergamotModelCatalog.legs(from: "zh-Hans", to: "en") == nil)
    }

    @Test func oneMalformedRecordDoesNotBreakTheList() throws {
        let json = """
        {"data": [
          {"fromLang": "en", "toLang": "de", "fileType": "model", "last_modified": 5,
           "attachment": {"hash": "ab", "location": "x/model.bin", "size": 31561787}},
          {"name": "something else entirely", "attachment": {"oops": true}},
          {"fromLang": "en"}
        ]}
        """
        let response = try JSONDecoder().decode(RemoteSettingsModelResponse.self, from: Data(json.utf8))
        #expect(response.data.count == 3)
        #expect(response.data[0].attachment?.size == 31_561_787)
        #expect(response.data[1].attachment == nil)
    }

    @Test func storageKnowsWhatIsInstalled() throws {
        let storage = LanguagePackStorage(root: temporaryRoot())
        defer { try? FileManager.default.removeItem(at: storage.root) }
        #expect(!storage.isInstalled("ende"))
        try FileManager.default.createDirectory(at: storage.directory(for: "ende"), withIntermediateDirectories: true)
        for file in [BergamotModelCatalog.File.model, .lex] {
            try Data("x".utf8).write(to: storage.fileURL(pair: "ende", file: file))
        }
        #expect(!storage.isInstalled("ende"), "vocab is required")
        try Data("xyz".utf8).write(to: storage.fileURL(pair: "ende", file: .vocab))
        #expect(storage.isInstalled("ende"))
        #expect(storage.installedPairs() == ["ende"])
        #expect(storage.size(of: "ende") == 5)
        storage.remove("ende")
        #expect(!storage.isInstalled("ende"))
        #expect(storage.installedPairs().isEmpty)
    }

    @Test func streamingHashMatchesOneShotHash() async throws {
        let url = temporaryRoot().appendingPathExtension("bin")
        defer { try? FileManager.default.removeItem(at: url) }
        // Spans several 1 MB chunks with a ragged tail.
        let data = Data((0..<(3 * 1_048_576 + 12_345)).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try data.write(to: url)
        let expected = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #expect(try await LanguagePackManager.sha256Hex(of: url) == expected)
    }
}

// MARK: - Downloads against a stubbed CDN

/// Serves canned responses for any request on a session configured with it, and counts them.
final class StubCDN: URLProtocol {
    struct Reply { var status: Int; var body: Data; var delay: TimeInterval = 0 }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var replies: [String: Reply] = [:]
    nonisolated(unsafe) private static var counts: [String: Int] = [:]

    static func install(_ table: [String: Reply]) {
        lock.withLock { replies = table; counts = [:] }
    }
    static func count(_ url: String) -> Int { lock.withLock { counts[url, default: 0] } }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubCDN.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let key = request.url?.absoluteString ?? ""
        let reply = Self.lock.withLock { () -> Reply? in
            Self.counts[key, default: 0] += 1
            return Self.replies[key]
        } ?? Reply(status: 404, body: Data())
        let deliver = { [weak self] in
            guard let self, !self.stopped else { return }
            if let url = self.request.url,
               let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: nil) {
                self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            }
            self.client?.urlProtocol(self, didLoad: reply.body)
            self.client?.urlProtocolDidFinishLoading(self)
        }
        if reply.delay > 0 { DispatchQueue.global().asyncAfter(deadline: .now() + reply.delay, execute: deliver) } else { deliver() }
    }

    private var stopped = false
    override func stopLoading() { stopped = true }
}

/// A fake `enzz` pair: three files, and a records list that points at them.
struct FakePair {
    let files: [String: Data] = [
        "model": Data(repeating: 1, count: 70_000),
        "lex": Data(repeating: 2, count: 3_000),
        "vocab": Data(repeating: 3, count: 500)
    ]
    let base = BergamotModelCatalog.attachmentsBaseURL

    func url(_ type: String) -> String { base + "main/translations/enzz-\(type).bin" }

    func table(corrupt: String? = nil, extraOldModel: Bool = true) -> [String: StubCDN.Reply] {
        var records: [[String: Any]] = files.keys.sorted().map { type in
            ["fromLang": "en", "toLang": "zz", "fileType": type, "last_modified": 200,
             "attachment": ["hash": hex(files[type] ?? Data()), "location": "main/translations/enzz-\(type).bin"]]
        }
        if extraOldModel {   // an older model record must lose to the newest one
            records.append(["fromLang": "en", "toLang": "zz", "fileType": "model", "last_modified": 100,
                            "attachment": ["hash": "00", "location": "main/translations/old.bin"]])
        }
        let recordsBody = (try? JSONSerialization.data(withJSONObject: ["data": records])) ?? Data()
        var table: [String: StubCDN.Reply] = [BergamotModelCatalog.recordsURL.absoluteString: .init(status: 200, body: recordsBody)]
        for (type, data) in files {
            table[url(type)] = .init(status: 200, body: type == corrupt ? Data("tampered".utf8) : data)
        }
        return table
    }

    private func hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}

@Suite(.serialized) @MainActor struct PackManagerTests {
    let pair = FakePair()

    @Test func downloadsVerifiesAndInstalls() async throws {
        StubCDN.install(pair.table())
        let manager = LanguagePackManager(storage: LanguagePackStorage(root: temporaryRoot()), session: StubCDN.session())
        defer { try? FileManager.default.removeItem(at: manager.storage.root) }

        try await manager.ensureInstalled("enzz")

        #expect(manager.states["enzz"] == .installed)
        #expect(manager.storage.isInstalled("enzz"))
        #expect(try Data(contentsOf: manager.storage.fileURL(pair: "enzz", file: .model)) == pair.files["model"])
        #expect(StubCDN.count(pair.base + "main/translations/old.bin") == 0, "picked an older record")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: manager.storage.root.path)
        #expect(leftovers == ["enzz"], "temporary folder left behind: \(leftovers)")
        let excluded = try manager.storage.directory(for: "enzz").resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(excluded.isExcludedFromBackup == true)
    }

    @Test func aTamperedFileIsRejectedAndNothingIsInstalled() async throws {
        StubCDN.install(pair.table(corrupt: "lex"))
        let manager = LanguagePackManager(storage: LanguagePackStorage(root: temporaryRoot()), session: StubCDN.session())
        defer { try? FileManager.default.removeItem(at: manager.storage.root) }

        await #expect(throws: BergamotError.checksumMismatch("lex.bin")) {
            try await manager.ensureInstalled("enzz")
        }
        #expect(manager.states["enzz"] == .failed)
        #expect(!manager.storage.isInstalled("enzz"))
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: manager.storage.root.path)) ?? []
        #expect(leftovers.isEmpty, "partial download left behind: \(leftovers)")
    }

    @Test func aPairFirefoxDoesNotShipIsUnsupported() async throws {
        StubCDN.install(pair.table())
        let manager = LanguagePackManager(storage: LanguagePackStorage(root: temporaryRoot()), session: StubCDN.session())
        defer { try? FileManager.default.removeItem(at: manager.storage.root) }
        await #expect(throws: BergamotError.unsupportedPairing) {
            try await manager.ensureInstalled("enqq")
        }
    }

    @Test func concurrentRequestsShareOneDownloadAndOneCatalogueFetch() async throws {
        StubCDN.install(pair.table())
        let manager = LanguagePackManager(storage: LanguagePackStorage(root: temporaryRoot()), session: StubCDN.session())
        defer { try? FileManager.default.removeItem(at: manager.storage.root) }

        async let a: Void = manager.ensureInstalled("enzz")
        async let b: Void = manager.ensureInstalled("enzz")
        _ = try await (a, b)

        #expect(StubCDN.count(pair.url("model")) == 1)
        #expect(StubCDN.count(BergamotModelCatalog.recordsURL.absoluteString) == 1)
        manager.remove("enzz")
        #expect(manager.states["enzz"] == nil)
        #expect(!manager.storage.isInstalled("enzz"))
    }

    @Test func cancellingTheOnlyCallerStopsTheDownload() async throws {
        var table = pair.table()
        table[pair.url("model")]?.delay = 5   // still downloading when the caller gives up
        StubCDN.install(table)
        let manager = LanguagePackManager(storage: LanguagePackStorage(root: temporaryRoot()), session: StubCDN.session())
        defer { try? FileManager.default.removeItem(at: manager.storage.root) }

        let caller = Task { try await manager.ensureInstalled("enzz") }
        try await Task.sleep(nanoseconds: 300_000_000)
        caller.cancel()
        let started = Date()
        let result = await caller.result
        #expect(Date().timeIntervalSince(started) < 2, "cancel waited for the download")
        #expect(throws: (any Error).self) { try result.get() }
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(manager.states["enzz"] == nil, "a cancelled download is not a failure")
        #expect(!manager.storage.isInstalled("enzz"))
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: manager.storage.root.path)) ?? []
        #expect(leftovers.isEmpty, "partial download left behind: \(leftovers)")
    }

    @Test func aFailureRefetchesTheCatalogueNextTime() async throws {
        StubCDN.install(pair.table(corrupt: "model"))   // as if Mozilla republished the model
        let manager = LanguagePackManager(storage: LanguagePackStorage(root: temporaryRoot()), session: StubCDN.session())
        defer { try? FileManager.default.removeItem(at: manager.storage.root) }
        await #expect(throws: BergamotError.checksumMismatch("model.bin")) { try await manager.ensureInstalled("enzz") }

        let records = BergamotModelCatalog.recordsURL.absoluteString
        let fetchedBefore = StubCDN.count(records)
        var fixed = pair.table()
        fixed[records] = pair.table()[records]
        StubCDN.install(fixed)
        try await manager.ensureInstalled("enzz")
        #expect(StubCDN.count(records) == 1, "the catalogue was not fetched again (before: \(fetchedBefore))")
        #expect(manager.states["enzz"] == .installed)
    }

    @Test func anHTTPErrorFailsTheDownload() async throws {
        var table = pair.table()
        table[pair.url("vocab")] = .init(status: 503, body: Data())
        StubCDN.install(table)
        let manager = LanguagePackManager(storage: LanguagePackStorage(root: temporaryRoot()), session: StubCDN.session())
        defer { try? FileManager.default.removeItem(at: manager.storage.root) }
        await #expect(throws: BergamotError.downloadFailed("vocab.spm HTTP 503")) {
            try await manager.ensureInstalled("enzz")
        }
    }
}

func temporaryRoot() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("bergamotkit-\(UUID().uuidString)", isDirectory: true)
}

@Suite struct LanguagesTests {
    @Test func normalizesWhatDetectionReports() {
        #expect(BergamotLanguages.normalize("no") == "nb")
        #expect(BergamotLanguages.normalize("iw") == "he")
        #expect(BergamotLanguages.normalize("pt_BR") == "pt")
        #expect(BergamotLanguages.normalize("en-GB") == "en")
        #expect(BergamotLanguages.normalize("zh-Hant-TW") == "zh-Hant")
        #expect(BergamotLanguages.normalize("zh") == "zh-Hans")
        #expect(BergamotLanguages.normalize(" ") == nil)
        #expect(BergamotLanguages.normalize(nil) == nil)
    }

    @Test func legsRespectTheLists() {
        #expect(BergamotLanguages.legs(from: "ja", to: "en") == ["jaen"])
        #expect(BergamotLanguages.legs(from: "en", to: "ja") == nil, "Japanese is a source only")
        #expect(BergamotLanguages.legs(from: "zh-Hans", to: "en") == nil, "no 4-character key for zh-Hans yet")
        #expect(BergamotLanguages.legs(from: "da", to: "es") == ["daen", "enes"])
        #expect(BergamotLanguages.legs(from: "xx", to: "en") == nil)
    }

    @Test func listsAreClean() {
        #expect(Set(BergamotLanguages.targets).count == BergamotLanguages.targets.count)
        #expect(Set(BergamotLanguages.sources).count == BergamotLanguages.sources.count)
        #expect(BergamotLanguages.targets.allSatisfy { $0.count == 2 })
        #expect(BergamotLanguages.name(of: "da", in: Locale(identifier: "en")) == "Danish")
    }
}

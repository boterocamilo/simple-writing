import Foundation

/// Static facts about the Bergamot models: where to fetch them, which pairs can be chained,
/// and the canonical on-disk layout.
///
/// Models come from Mozilla's Firefox Remote Settings collection `translations-models`
/// (MPL-2.0). Only the ~5 MB WASM engine ships in an app; each pair (~20–37 MB) is downloaded
/// on first use.
public enum BergamotModelCatalog {

    /// The authoritative, current Firefox model set. Each record describes one file of a pair;
    /// the files are attachments on the Remote Settings CDN.
    public static let recordsURL: URL = constantURL(
        "https://firefox.settings.services.mozilla.com/v1/buckets/main/collections/translations-models/records"
    )
    public static let attachmentsBaseURL = "https://firefox-settings-attachments.cdn.mozilla.net/"

    /// Canonical on-disk filenames the engine expects, whatever the upstream filenames are.
    public enum File: String, CaseIterable, Sendable {
        case model = "model.bin"
        case lex = "lex.bin"
        case vocab = "vocab.spm"
        case quality = "quality.bin"
    }

    /// The ordered pair keys to chain for `from` → `to` (2-letter codes), or `nil`.
    ///
    /// Optimistic: any 2-letter pairing is attempted. The live records are the real gate:
    /// `LanguagePackManager` throws `unsupportedPairing` for pairs Firefox doesn't ship.
    /// Codes like `zh-Hans` don't fit the 4-character key scheme yet.
    public static func legs(from: String, to: String) -> [String]? {
        guard from != to, from.count == 2, to.count == 2 else { return nil }
        if from == "en" { return ["en" + to] }
        if to == "en" { return [from + "en"] }
        return [from + "en", "en" + to]   // pivot through English
    }

    private static func constantURL(_ string: String) -> URL {
        guard let url = URL(string: string) else { preconditionFailure("invalid constant URL \(string)") }
        return url
    }
}

/// One record from the `translations-models` collection. Every field is optional and decodes
/// on its own, so one malformed record can't break decoding of the whole list.
public struct RemoteSettingsModelRecord: Decodable, Sendable {
    public struct Attachment: Decodable, Sendable {
        public let hash: String       // sha256, hex
        public let location: String   // path on the attachments CDN
        public let size: Int?
    }
    public let fromLang: String?
    public let toLang: String?
    public let fileType: String?      // "model" | "lex" | "vocab" | "srcvocab" | "trgvocab" | "qualityModel"
    public let lastModified: Int?
    public let attachment: Attachment?

    enum CodingKeys: String, CodingKey {
        case fromLang, toLang, fileType, attachment
        case lastModified = "last_modified"
    }

    /// Each field decodes on its own: a record with a malformed attachment keeps its other
    /// fields and is simply unusable, instead of failing the whole list.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fromLang = try? c.decodeIfPresent(String.self, forKey: .fromLang)
        toLang = try? c.decodeIfPresent(String.self, forKey: .toLang)
        fileType = try? c.decodeIfPresent(String.self, forKey: .fileType)
        lastModified = try? c.decodeIfPresent(Int.self, forKey: .lastModified)
        attachment = try? c.decodeIfPresent(Attachment.self, forKey: .attachment)
    }
}

public struct RemoteSettingsModelResponse: Decodable, Sendable {
    public let data: [RemoteSettingsModelRecord]
}

/// Where downloaded pairs live: `<root>/<pair>/{model.bin,lex.bin,vocab.spm,quality.bin}`.
///
/// The root is configurable so the app and its extensions can share one copy through an
/// App Group (`LanguagePackStorage.appGroup(_:)`).
public struct LanguagePackStorage: Sendable {

    public let root: URL

    /// `root`, or `Application Support/BergamotModels` when `nil`.
    public init(root: URL? = nil) {
        if let root {
            self.root = root
        } else {
            let base = (try? FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true
            )) ?? FileManager.default.temporaryDirectory
            self.root = base.appendingPathComponent("BergamotModels", isDirectory: true)
        }
    }

    /// Storage inside an App Group container, or `nil` when the process lacks the entitlement.
    public static func appGroup(_ identifier: String) -> LanguagePackStorage? {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: identifier
        ) else { return nil }
        let root = container
            .appendingPathComponent("Library/Application Support", isDirectory: true)
            .appendingPathComponent("BergamotModels", isDirectory: true)
        return LanguagePackStorage(root: root)
    }

    public func directory(for pair: String) -> URL {
        root.appendingPathComponent(pair, isDirectory: true)
    }

    public func fileURL(pair: String, file: BergamotModelCatalog.File) -> URL {
        directory(for: pair).appendingPathComponent(file.rawValue)
    }

    /// A pair is installed when its three required files exist (the quality model is optional).
    public func isInstalled(_ pair: String) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: fileURL(pair: pair, file: .model).path)
            && fm.fileExists(atPath: fileURL(pair: pair, file: .lex).path)
            && fm.fileExists(atPath: fileURL(pair: pair, file: .vocab).path)
    }

    /// Every installed pair key, sorted.
    public func installedPairs() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.filter { $0.count == 4 && isInstalled($0) }.sorted()
    }

    /// Bytes on disk for a pair, or 0 when it isn't there.
    public func size(of pair: String) -> Int64 {
        BergamotModelCatalog.File.allCases.reduce(into: Int64(0)) { total, file in
            let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL(pair: pair, file: file).path)
            total += (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        }
    }

    /// Deletes a pair's files to reclaim space.
    public func remove(_ pair: String) {
        try? FileManager.default.removeItem(at: directory(for: pair))
    }
}

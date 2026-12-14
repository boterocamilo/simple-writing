import Foundation
import os

/// One component an app must credit for linking BergamotKit.
public struct BergamotLicenseEntry: Sendable, Equatable {
    public let name: String
    public let license: String
    public let purpose: String
    public let url: String
}

/// What an app shows on its licences screen for BergamotKit: the inventory as data, to merge
/// into its own list, and the full notice text that must travel with the binary.
public enum BergamotLicenses {

    public static let entries: [BergamotLicenseEntry] = [
        BergamotLicenseEntry(
            name: "Bergamot Translator",
            license: "MPL-2.0",
            purpose: "Offline on-device translation engine (WASM).",
            url: "https://github.com/browsermt/bergamot-translator"
        ),
        BergamotLicenseEntry(
            name: "Marian-NMT",
            license: "MIT",
            purpose: "Neural machine-translation runtime compiled into the Bergamot engine.",
            url: "https://github.com/marian-nmt/marian"
        ),
        BergamotLicenseEntry(
            name: "intgemm / gemmology",
            license: "MIT",
            purpose: "Integer matrix-multiply kernels inside the Bergamot engine.",
            url: "https://github.com/kpu/intgemm"
        ),
        BergamotLicenseEntry(
            name: "SentencePiece",
            license: "Apache-2.0 (© Google)",
            purpose: "Text tokenizer inside the Bergamot engine.",
            url: "https://github.com/google/sentencepiece"
        ),
        BergamotLicenseEntry(
            name: "yaml-cpp",
            license: "MIT",
            purpose: "YAML parser compiled into Marian.",
            url: "https://github.com/jbeder/yaml-cpp"
        ),
        BergamotLicenseEntry(
            name: "spdlog",
            license: "MIT",
            purpose: "Logging library compiled into Marian.",
            url: "https://github.com/gabime/spdlog"
        ),
        BergamotLicenseEntry(
            name: "fmt (bundled in spdlog)",
            license: "BSD-2-Clause",
            purpose: "String formatting inside spdlog.",
            url: "https://github.com/fmtlib/fmt"
        ),
        BergamotLicenseEntry(
            name: "phf",
            license: "MIT",
            purpose: "Perfect hash functions compiled into Marian.",
            url: "https://github.com/wahern/phf"
        ),
        BergamotLicenseEntry(
            name: "cnpy",
            license: "MIT",
            purpose: "NumPy file reader compiled into Marian.",
            url: "https://github.com/rogersce/cnpy"
        ),
        BergamotLicenseEntry(
            name: "CLI11",
            license: "BSD-3-Clause",
            purpose: "Option parser compiled into Marian.",
            url: "https://github.com/CLIUtils/CLI11"
        ),
        BergamotLicenseEntry(
            name: "Pathie",
            license: "BSD-2-Clause",
            purpose: "Path handling compiled into Marian.",
            url: "https://github.com/Quintus/pathie-cpp"
        ),
        BergamotLicenseEntry(
            name: "half_float (umHalf)",
            license: "BSD-3-Clause",
            purpose: "Half-precision floats compiled into Marian.",
            url: "https://github.com/marian-nmt/marian-dev"
        ),
        BergamotLicenseEntry(
            name: "ONNX.js",
            license: "MIT (© Microsoft)",
            purpose: "Source of the Eigen headers compiled into Marian.",
            url: "https://github.com/microsoft/onnxjs"
        ),
        BergamotLicenseEntry(
            name: "Eigen",
            license: "MPL-2.0",
            purpose: "Linear-algebra headers compiled into Marian.",
            url: "https://gitlab.com/libeigen/eigen"
        ),
        BergamotLicenseEntry(
            name: "ssplit-cpp",
            license: "Apache-2.0",
            purpose: "Sentence splitter inside the Bergamot engine.",
            url: "https://github.com/browsermt/ssplit-cpp"
        ),
        BergamotLicenseEntry(
            name: "PCRE2",
            license: "BSD-3-Clause with the PCRE2 exception",
            purpose: "Regular expressions used by ssplit-cpp.",
            url: "https://github.com/PCRE2Project/pcre2"
        ),
        BergamotLicenseEntry(
            name: "Protocol Buffers",
            license: "BSD-3-Clause (© Google)",
            purpose: "Model-format reader inside SentencePiece.",
            url: "https://github.com/protocolbuffers/protobuf"
        ),
        BergamotLicenseEntry(
            name: "Darts-clone",
            license: "BSD-2-Clause",
            purpose: "Double-array trie inside SentencePiece.",
            url: "https://github.com/s-yata/darts-clone"
        ),
        BergamotLicenseEntry(
            name: "Abseil",
            license: "Apache-2.0",
            purpose: "String utilities inside SentencePiece.",
            url: "https://github.com/abseil/abseil-cpp"
        ),
        BergamotLicenseEntry(
            name: "Firefox Translations models",
            license: "MPL-2.0 (© Mozilla)",
            purpose: "Language-pair models, downloaded on demand.",
            url: "https://github.com/mozilla/firefox-translations-models"
        )
    ]

    /// The bundled notices, or a short pointer to the sources if the file can't be read.
    /// Never crashes: a missing file degrades to an explanation, not a blank legal screen.
    public static var notices: String {
        if let url = noticesURL, let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty {
            return text
        }
        return fallback
    }

    /// Whether NOTICES.txt is really in the bundle (tests assert this, so the fallback never ships).
    public static var isBundled: Bool {
        guard let url = noticesURL else { return false }
        return (try? String(contentsOf: url, encoding: .utf8))?.isEmpty == false
    }

    private static var noticesURL: URL? {
        resourceBundle?.url(forResource: "NOTICES", withExtension: "txt")
    }

    private static let fallback = """
    The bundled licence notices could not be loaded.

    This app includes the Bergamot translation engine (MPL-2.0) with Marian-NMT (MIT), \
    intgemm (MIT) and SentencePiece (Apache-2.0), and downloads Mozilla's Firefox \
    Translations models (MPL-2.0). Their licences and copyright notices are available \
    from each project's page.
    """
}

/// Finds this target's resource bundle where SwiftPM and Xcode put it, without `Bundle.module`,
/// which stops the process when the bundle is missing (a hand-assembled app, an extension that
/// links the product but doesn't embed the bundle). Missing resources degrade instead.
private final class BundleFinder {}

let resourceBundle: Bundle? = {
    let name = "BergamotKit_BergamotLicenses.bundle"
    var candidates: [URL?] = [
        Bundle.main.resourceURL,
        Bundle(for: BundleFinder.self).resourceURL,
        Bundle.main.bundleURL,
        Bundle(for: BundleFinder.self).bundleURL.deletingLastPathComponent()
    ]
    if let override = ProcessInfo.processInfo.environment["PACKAGE_RESOURCE_BUNDLE_PATH"] {
        candidates.insert(URL(fileURLWithPath: override), at: 0)
    }
    for case let directory? in candidates {
        if let bundle = Bundle(url: directory.appendingPathComponent(name)) { return bundle }
    }
    BergamotResourceLog.missing(name)
    return nil
}()

private enum BergamotResourceLog {
    static func missing(_ name: String) {
        os_log("BergamotKit resource bundle %{public}@ not found", type: .error, name)
    }
}

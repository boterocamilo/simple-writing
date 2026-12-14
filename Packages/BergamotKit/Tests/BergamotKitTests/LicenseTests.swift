import Foundation
import CryptoKit
import Testing
import BergamotLicenses
import BergamotResources

/// Ported from The Browser's LicenseNoticesTests. MIT, Apache-2.0 and MPL-2.0 all require the
/// licence text and copyright notice to travel with the binary; a link is not enough.
@Suite struct LicenseTests {

    @Test func noticesAreBundled() {
        #expect(BergamotLicenses.isBundled, "NOTICES.txt is missing from the bundle; apps would ship no notice")
    }

    /// Add a component to the inventory and forget its notice, and this fails.
    @Test func everyComponentAppearsInTheNotices() {
        let notices = BergamotLicenses.notices
        for entry in BergamotLicenses.entries {
            #expect(notices.contains(entry.name), "\(entry.name) (\(entry.license)) has no entry in NOTICES.txt")
        }
    }

    @Test func noticesContainTheLicenceBodies() {
        let notices = BergamotLicenses.notices
        #expect(notices.contains("Permission is hereby granted, free of charge"), "MIT body missing")
        #expect(notices.contains("Apache License") && notices.contains("Version 2.0, January 2004"), "Apache-2.0 body missing")
        #expect(notices.contains("Mozilla Public License Version 2.0"), "MPL-2.0 body missing")
    }

    /// MPL-2.0 §3.2: say where the source is.
    @Test func mplSourceAvailabilityIsStated() {
        let notices = BergamotLicenses.notices
        #expect(notices.contains("github.com/browsermt/bergamot-translator"))
        #expect(notices.contains("firefox-translations-models"))
    }

    @Test func copyrightHoldersAreNamed() {
        let notices = BergamotLicenses.notices
        for holder in ["Marcin Junczys-Dowmunt", "University of Edinburgh", "Mozilla", "Google", "Jesse Beder", "Gabi Melman", "Victor Zverovich", "William Ahern", "Carl Rogers", "University of Cincinnati", "Marvin Gülker", "Microsoft", "Philip Hazel", "Susumu Yata"] {
            #expect(notices.contains(holder), "\(holder) is not credited")
        }
    }

    /// Nothing from The Browser's other components leaked in.
    @Test func onlyBergamotComponentsAreClaimed() {
        let notices = BergamotLicenses.notices
        for other in ["llama.cpp", "ZIPFoundation", "Majestic", "Consent-O-Matic"] {
            #expect(!notices.contains(other), "\(other) does not ship in BergamotKit")
        }
    }

    /// The MPL folder carries its own licence and attribution.
    @Test func mplFolderCarriesItsOwnLicence() throws {
        let licence = try #require(BergamotResources.url(for: "LICENSE-MPL-2.0.txt"))
        #expect(try String(contentsOf: licence, encoding: .utf8).hasPrefix("Mozilla Public License Version 2.0"))
        let attribution = try #require(BergamotResources.url(for: "ATTRIBUTION.txt"))
        let text = try String(contentsOf: attribution, encoding: .utf8)
        #expect(text.contains("v0.4.9") && text.contains("unmodified"))
    }

    /// The notices say the engine is bundled unmodified. Hold them to it: these are the
    /// SHA-256s of the files in The Browser at b86a0cd. Updating the engine means updating
    /// these, ATTRIBUTION.txt and NOTICES.txt together.
    @Test(arguments: [
        ("engine.html", "48c5a2ca6e913609be8860ef2b2b13decd072d0dd51e6ff28ea3d3d6c9e0ff23"),
        ("translator-worker.js", "90257af9ee0758983501bdce77ca7ec168cd7360d4689298c20a81b0251d6b62"),
        ("bergamot-translator-worker.js", "748b2418418a2ffc6e70721aeb10098d8e6fb589ea156b91f4ae8bc3490d8f7a"),
        ("bergamot-translator-worker.wasm", "95a2b58dd6773bf1b3f345d71f9149928b9f75f4ec9c9064c0b3e42c298671b2")
    ])
    func engineFilesAreUnmodified(name: String, sha256: String) throws {
        let url = try #require(BergamotResources.url(for: name), "\(name) is not bundled")
        let digest = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
        #expect(digest == sha256, "\(name) changed")
    }
}

/// Catches the gap the 2026-12-14 review found: libraries compiled into the WASM with no notice.
/// Every third-party source folder and library marker in the binary must map to a notice.
@Suite struct WasmComponentTests {
    /// Marker in the binary → the notice heading that covers it.
    static let known: [String: String] = [
        "3rd_party/marian-dev": "Marian-NMT", "3rd_party/intgemm": "intgemm", "3rd_party/sentencepiece": "SentencePiece",
        "3rd_party/yaml-cpp": "yaml-cpp", "3rd_party/spdlog": "spdlog", "3rd_party/phf": "phf", "3rd_party/cnpy": "cnpy",
        "3rd_party/onnxjs": "ONNX.js", "third_party/protobuf-lite": "Protocol Buffers", "third_party/darts_clone": "Darts-clone",
        "third_party/absl": "Abseil", "CLI11": "CLI11", "Pathie": "Pathie", "PCRE2": "PCRE2", "ssplit": "ssplit-cpp",
        "HalfFloat": "half_float", "N3fmt": "fmt", "Eigen/src": "Eigen"
    ]

    @Test func everyLibraryInTheWasmHasANotice() throws {
        let url = try #require(BergamotResources.url(for: "bergamot-translator-worker.wasm"))
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        let notices = BergamotLicenses.notices

        // Every third-party folder named in the binary must be known…
        let pattern = try NSRegularExpression(pattern: "(?:3rd_party|third_party)/[A-Za-z0-9_+.-]+")
        let range = NSRange(text.startIndex..., in: text)
        let folders = Set(pattern.matches(in: text, range: range).compactMap { Range($0.range, in: text).map { String(text[$0]) } })
        let unknown = folders.filter { Self.known[$0] == nil }
        #expect(unknown.isEmpty, "libraries in the WASM with no notice mapping: \(unknown.sorted())")

        // …and every known marker that is present must have its notice.
        for (marker, heading) in Self.known where text.contains(marker) {
            #expect(notices.contains(heading), "\(marker) is in the WASM but \(heading) has no notice")
            #expect(BergamotLicenses.entries.contains { $0.name.hasPrefix(heading) || $0.name.contains(heading) },
                    "\(heading) is missing from BergamotLicenses.entries")
        }
    }
}

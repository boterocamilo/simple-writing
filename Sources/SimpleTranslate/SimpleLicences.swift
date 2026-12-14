import Foundation
import BergamotLicenses

/// The notices Simple's apps must show: Simple itself, Harper, and everything BergamotKit ships.
/// MIT, Apache-2.0 and MPL-2.0 all ask for the full text to travel with the app.
public enum SimpleLicences {

    public static let header = """
    OPEN-SOURCE LICENCES

    Simple is MIT-licensed.
    Copyright (c) 2026 Gaurabh Chakraborty (Nogrammerly)
    Copyright (c) 2026 Simple contributors
    https://github.com/gaurabh-pei/nogrammerly
    The MIT licence text is reproduced below.

    Harper (harper-core 3.4.0), the grammar and spelling checker, runs inside Simple.
    Copyright Automattic and the Harper contributors. Apache License 2.0, reproduced below.
    https://github.com/Automattic/harper

    The Rust libraries Harper is built from carry their own licences, reproduced at the end.


    """

    public static var text: String { header + BergamotLicenses.notices + "\n\n" + rustNotices }

    /// Every Rust crate compiled into Harper, with its licence files (scripts/rust-notices.sh).
    public static var rustNotices: String {
        guard let url = resourceBundle?.url(forResource: "RustNotices", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "The Rust libraries' notices could not be loaded; THIRD_PARTY_NOTICES.md in Simple's source lists them."
        }
        return text
    }

    /// Whether the Rust notices are really bundled (a test checks this).
    public static var hasRustNotices: Bool {
        resourceBundle?.url(forResource: "RustNotices", withExtension: "txt") != nil
    }
}

/// This target's resource bundle, found without `Bundle.module` (which stops the process when the
/// bundle is missing, as in a hand-assembled app).
private final class BundleFinder {}

private let resourceBundle: Bundle? = {
    let name = "Simple_SimpleTranslate.bundle"
    let candidates: [URL?] = [
        Bundle.main.resourceURL,
        Bundle(for: BundleFinder.self).resourceURL,
        Bundle.main.bundleURL,
        Bundle(for: BundleFinder.self).bundleURL.deletingLastPathComponent()
    ]
    for case let directory? in candidates {
        if let bundle = Bundle(url: directory.appendingPathComponent(name)) { return bundle }
    }
    return nil
}()

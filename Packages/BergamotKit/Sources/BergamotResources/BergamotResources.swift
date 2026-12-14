import Foundation
import os

/// The engine's bundled files: `engine.html`, `translator-worker.js`,
/// `bergamot-translator-worker.{js,wasm}`, their attribution and the MPL-2.0 text.
///
/// This target holds MPL-2.0 material only (see `engine/ATTRIBUTION.txt`), so the copyleft
/// files stay in one folder with their own licence. Seam 2: replaces The Browser's
/// `Bundle.module` lookups under `Extensions/bergamot`.
public enum BergamotResources {

    /// The files the engine page loads by name.
    public static let engineFiles = [
        "engine.html", "translator-worker.js",
        "bergamot-translator-worker.js", "bergamot-translator-worker.wasm"
    ]

    /// The bundled URL for a file in the `engine` folder, or `nil` if it isn't there.
    public static func url(for name: String) -> URL? {
        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension
        return resourceBundle?.url(forResource: base, withExtension: ext, subdirectory: "engine")
            ?? resourceBundle?.url(forResource: base, withExtension: ext)
    }
}

/// Finds this target's resource bundle where SwiftPM and Xcode put it, without `Bundle.module`,
/// which stops the process when the bundle is missing (a hand-assembled app, an extension that
/// links the product but doesn't embed the bundle). Missing resources degrade instead.
private final class BundleFinder {}

let resourceBundle: Bundle? = {
    let name = "BergamotKit_BergamotResources.bundle"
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

import Foundation
import BergamotResources
#if canImport(WebKit)
import WebKit

/// Serves the engine's files under one custom origin, `bergamot-asset://engine/…`, so the
/// engine page can `fetch()`, start its worker and `instantiateStreaming()` the WASM
/// same-origin with the right MIME types (no CORS, no `file://` sandbox):
///
///   /engine.html, /translator-worker.js, /bergamot-translator-worker.{js,wasm} → BergamotResources
///   /models/<pair>/{model.bin,lex.bin,vocab.spm,quality.bin}                  → LanguagePackStorage
///
/// From The Browser; only the bundle lookup changed, and pair keys are now validated.
final class BergamotAssetSchemeHandler: NSObject, WKURLSchemeHandler {

    static let scheme = "bergamot-asset"

    private let storage: LanguagePackStorage
    /// Tasks still live. Touched only on the main thread: WebKit calls the handler there and
    /// results are delivered there, so a stopped task is never messaged.
    private var active = Set<ObjectIdentifier>()

    init(storage: LanguagePackStorage) {
        self.storage = storage
        super.init()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let id = ObjectIdentifier(urlSchemeTask)
        active.insert(id)

        guard let url = urlSchemeTask.request.url else {
            deliverNotFound(urlSchemeTask, id: id)
            return
        }
        let (fileURL, mime) = resolve(url)
        guard let fileURL else {
            deliverNotFound(urlSchemeTask, id: id)
            return
        }

        // Read (possibly large model) files off the main thread; deliver on main.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe)
            DispatchQueue.main.async {
                guard let self, self.active.contains(id) else { return }
                guard let data else { self.deliverNotFound(urlSchemeTask, id: id); return }
                let headers = [
                    "Content-Type": mime,
                    "Content-Length": String(data.count),
                    "Cache-Control": "no-store"
                ]
                guard let response = HTTPURLResponse(
                    url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers
                ) else { self.deliverNotFound(urlSchemeTask, id: id); return }
                urlSchemeTask.didReceive(response)
                urlSchemeTask.didReceive(data)
                urlSchemeTask.didFinish()
                self.active.remove(id)
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        active.remove(ObjectIdentifier(urlSchemeTask))
    }

    // MARK: - Routing

    func resolve(_ url: URL) -> (URL?, String) {
        let comps = url.path.split(separator: "/").map(String.init)

        // /models/<pair>/<canonical file>
        if comps.first == "models", comps.count == 3 {
            let pair = comps[1]
            guard Self.isPairKey(pair), let file = BergamotModelCatalog.File(rawValue: comps[2]) else {
                return (nil, "application/octet-stream")
            }
            return (storage.fileURL(pair: pair, file: file), "application/octet-stream")
        }

        // A bundled engine file, by name only.
        let name = comps.last ?? "engine.html"
        guard BergamotResources.engineFiles.contains(name) else { return (nil, "application/octet-stream") }
        return (BergamotResources.url(for: name), Self.mime(forExtension: (name as NSString).pathExtension))
    }

    /// Four lowercase ASCII letters, such as `enes`. Keeps `..` and friends out of file paths.
    static func isPairKey(_ pair: String) -> Bool {
        pair.count == 4 && pair.unicodeScalars.allSatisfy { ("a"..."z").contains($0) }
    }

    private static func mime(forExtension ext: String) -> String {
        switch ext.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js": return "text/javascript; charset=utf-8"
        case "wasm": return "application/wasm"
        case "json": return "application/json"
        default: return "application/octet-stream"
        }
    }

    private func deliverNotFound(_ task: WKURLSchemeTask, id: ObjectIdentifier) {
        guard active.contains(id) else { return }
        if let url = task.request.url,
           let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil) {
            task.didReceive(response)
        }
        task.didFinish()
        active.remove(id)
    }
}
#endif

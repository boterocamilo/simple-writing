import Foundation
#if canImport(WebKit)
import WebKit

/// Owns one hidden `WKWebView` that hosts the engine (`engine.html` and its worker) under
/// `bergamot-asset://`, and bridges Swift to JS with `callAsyncJavaScript`. Boots lazily on
/// first use.
///
/// From The Browser, with these changes:
/// - The view is placed by an injected `BergamotHostView` (no `UIApplication.shared`).
/// - The page gets a content rule list that blocks all network loads (on by default).
/// - Idle teardown: after `idleTimeout` seconds with no request, the web view is destroyed,
///   which returns its WebContent process (~350 MB with one model) to the system. Re-boot
///   takes ~0.4–0.5 s (spike S4).
/// - If the WebContent process dies (jetsam, crash), the host tears down and the next
///   request boots a fresh engine.
@MainActor
final class BergamotEngineHost: NSObject {

    private let storage: LanguagePackStorage
    private let hostView: BergamotHostView
    private let blockNetwork: Bool
    let idleTimeout: TimeInterval?

    private(set) var webView: WKWebView?
    private var schemeHandler: BergamotAssetSchemeHandler?
    private var bootTask: Task<Void, Error>?
    private var navContinuation: CheckedContinuation<Void, Error>?
    private var idleTask: Task<Void, Never>?
    private var inflight = 0
    /// Bumped by every teardown. A boot that sees it change gives up instead of bringing back an
    /// engine that was shut down meanwhile, and never tears down a newer boot.
    private var generation = 0
    /// When the running engine finished booting; see `recycleIfOlder(than:)`.
    private var bootedAt: DispatchTime?
    /// Requests waiting on the engine. A teardown (shutdown, memory warning, crash) fails them at
    /// once with `engineUnavailable`, instead of leaving them to time out.
    private var waiting: [UUID: () -> Void] = [:]

    /// Longest wait for the engine to start, and for one round trip of up to 24 lines. A worker that
    /// hangs silently would otherwise keep callers waiting forever and block the idle teardown.
    static let bootTimeout: TimeInterval = 30
    static let translateTimeout: TimeInterval = 120

    /// Called with each line the engine page logs (boot, model loads, JS errors). Debug aid.
    var logSink: ((String) -> Void)?

    init(storage: LanguagePackStorage, hostView: BergamotHostView, blockNetwork: Bool, idleTimeout: TimeInterval?) {
        self.storage = storage
        self.hostView = hostView
        self.blockNetwork = blockNetwork
        self.idleTimeout = idleTimeout
        super.init()
    }

    var isRunning: Bool { webView != nil }

    /// Translates `texts` through `pairs` (one entry is direct; two pivot through English). The
    /// models must already be on disk; the page fetches them through the scheme handler.
    func translate(pairs: [(from: String, to: String)], texts: [String]) async throws -> [String] {
        idleTask?.cancel()
        idleTask = nil
        inflight += 1
        defer {
            inflight -= 1
            scheduleIdleTeardown()
        }
        try Task.checkCancellation()
        try await boot()
        guard let webView else { throw BergamotError.engineUnavailable }
        let pairsArg: [[String: String]] = pairs.map { ["from": $0.from, "to": $0.to] }
        return try await withTimeout(Self.translateTimeout) {
            let result = try await webView.callAsyncJavaScript(
                "return await window.__bergamot.translate(pairs, texts);",
                arguments: ["pairs": pairsArg, "texts": texts],
                contentWorld: .page
            )
            guard let array = result as? [Any] else { throw BergamotError.badResponse }
            return array.map { ($0 as? String) ?? "" }
        }
    }

    /// Runs JS in the engine page after booting it. For tests and diagnostics.
    func evaluate(_ js: String, arguments: [String: Any] = [:]) async throws -> Any? {
        try await boot()
        guard let webView else { throw BergamotError.engineUnavailable }
        return try await webView.callAsyncJavaScript(js, arguments: arguments, contentWorld: .page)
    }

    /// Boots the engine and starts the idle clock, so an unused prewarm still gets torn down.
    func prewarm() async throws {
        try await boot()
        scheduleIdleTeardown()
    }

    /// Destroys the web view now (memory warning, extension leaving the screen).
    func shutdown() {
        idleTask?.cancel()
        idleTask = nil
        teardown()
    }

    // MARK: - Boot

    func boot() async throws {
        if let bootTask {
            try await bootTask.value
            return
        }
        let mine = generation
        let task = Task { try await performBoot(generation: mine) }
        bootTask = task
        do {
            try await task.value
        } catch {
            // Clears bootTask so the next call re-boots, unless a teardown already did and a newer
            // boot may be running.
            if generation == mine { teardown() }
            throw error
        }
    }

    private func performBoot(generation mine: Int) async throws {
        func stillWanted() throws {
            guard generation == mine else { throw BergamotError.engineUnavailable }
        }
        let started = DispatchTime.now().uptimeNanoseconds
        let handler = BergamotAssetSchemeHandler(storage: storage)
        schemeHandler = handler

        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(handler, forURLScheme: BergamotAssetSchemeHandler.scheme)
        // The page forwards its console, boot and worker errors here, so engine failures on a
        // device are readable in the unified log without Web Inspector.
        config.userContentController.add(self, name: "bergamotLog")
        if blockNetwork {
            config.userContentController.add(try await BergamotNetworkBlock.ruleList())
        }
        try stillWanted()

        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
        webView.navigationDelegate = self
        self.webView = webView
        hostView.attach(webView)

        guard let start = URL(string: "\(BergamotAssetSchemeHandler.scheme)://engine/engine.html") else {
            throw BergamotError.engineUnavailable
        }
        try await withTimeout(Self.bootTimeout) {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                self.navContinuation = continuation
                webView.load(URLRequest(url: start))
            }
            try stillWanted()
            // Starts the worker and instantiates the WASM; throws if the engine can't come up.
            _ = try await webView.callAsyncJavaScript(
                "return await window.__bergamot.ping();", arguments: [:], contentWorld: .page
            )
        }
        try stillWanted()
        bootedAt = DispatchTime.now()
        let ms = Double(DispatchTime.now().uptimeNanoseconds - started) / 1e6
        BergamotLog.engine.notice("Bergamot engine booted in \(ms, format: .fixed(precision: 0), privacy: .public) ms")
    }

    /// Replaces an engine that has run longer than `seconds` with a fresh one at the next request. A web view
    /// that is not in a window gets its WebContent process demoted after about 30 seconds, which makes a long
    /// translation crawl or stall; a new process starts at full priority. Only between requests, never mid-call.
    /// Returns whether it recycled.
    @discardableResult
    func recycleIfOlder(than seconds: TimeInterval) -> Bool {
        guard inflight == 0, webView != nil, let bootedAt,
              Double(DispatchTime.now().uptimeNanoseconds - bootedAt.uptimeNanoseconds) / 1e9 > seconds else { return false }
        BergamotLog.engine.notice("Recycling the Bergamot engine before the system demotes it")
        teardown()
        return true
    }

    private func teardown() {
        generation += 1
        bootedAt = nil
        let stranded = waiting.values
        waiting.removeAll()
        stranded.forEach { $0() }
        navContinuation?.resume(throwing: BergamotError.engineUnavailable)
        navContinuation = nil
        if let webView {
            webView.navigationDelegate = nil
            webView.configuration.userContentController.removeScriptMessageHandler(forName: "bergamotLog")
            hostView.detach(webView)
        }
        webView = nil
        schemeHandler = nil
        bootTask = nil
    }

    /// Runs `operation`, or tears the engine down and throws `timedOut` after `seconds`. The
    /// operation is raced, not awaited to the end, because a hung JS call never returns.
    private func withTimeout<T>(_ seconds: TimeInterval, _ operation: @escaping @MainActor () async throws -> T) async throws -> T {
        let once = TimeoutOnce()
        let id = UUID()
        defer { waiting[id] = nil }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            waiting[id] = {
                guard !once.done else { return }
                once.done = true
                continuation.resume(throwing: BergamotError.engineUnavailable)
            }
            let work = Task { @MainActor in
                do {
                    let value = try await operation()
                    if !once.done { once.done = true; continuation.resume(returning: value) }
                } catch {
                    if !once.done { once.done = true; continuation.resume(throwing: error) }
                }
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                guard !once.done else { return }
                once.done = true
                work.cancel()
                BergamotLog.engine.error("Bergamot engine did not answer in \(seconds, privacy: .public) s; tearing it down")
                self?.teardown()
                continuation.resume(throwing: BergamotError.timedOut)
            }
        }
    }

    private func scheduleIdleTeardown() {
        guard let idleTimeout, inflight == 0, webView != nil else { return }
        idleTask?.cancel()
        idleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(idleTimeout * 1_000_000_000))
            guard !Task.isCancelled, let self, self.inflight == 0 else { return }
            BergamotLog.engine.notice("Bergamot idle teardown")
            self.teardown()
        }
    }
}

/// Whether a timed race has finished. Only touched on the main actor.
private final class TimeoutOnce {
    var done = false
}

extension BergamotEngineHost: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let line = String(describing: message.body)
        BergamotLog.engine.notice("[BergamotJS] \(line, privacy: .public)")
        logSink?(line)
    }
}

extension BergamotEngineHost: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        navContinuation?.resume()
        navContinuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        navContinuation?.resume(throwing: error)
        navContinuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        navContinuation?.resume(throwing: error)
        navContinuation = nil
    }

    /// The WebContent process died (memory pressure, crash). Drop it; the next request boots anew.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        BergamotLog.engine.error("Bergamot WebContent process terminated; will re-boot on next request")
        idleTask?.cancel()
        idleTask = nil
        teardown()
    }
}
#endif

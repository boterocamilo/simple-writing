import Foundation
@_exported import BergamotModels
#if canImport(WebKit)
import WebKit
#if canImport(UIKit)
import UIKit
#endif

/// Where the engine's web view lives (seam 3).
///
/// The Browser attached it to `UIApplication.shared`'s key window, because iOS throttles the
/// JavaScript of a detached `WKWebView` and long batches stalled. `UIApplication.shared` is
/// unavailable in app extensions, so the host now hands in a view instead.
@MainActor
public protocol BergamotHostView {
    func attach(_ webView: WKWebView)
    func detach(_ webView: WKWebView)
}

/// Leaves the web view outside any view hierarchy. Right for macOS and tests. On macOS a
/// detached engine is demoted about 5× after ~35 s (spike S4), so pair it with a short idle
/// teardown (`BergamotTranslationService(idleTimeout:)`).
public struct DetachedHostView: BergamotHostView {
    public init() {}
    public func attach(_ webView: WKWebView) {}
    public func detach(_ webView: WKWebView) {}
}

#if canImport(UIKit)
/// Puts the web view, 1×1 and nearly transparent, behind everything in a view the host
/// supplies. Extension-safe.
///
/// - App: `SuperviewHostView { view.window }` from any on-screen view controller.
/// - Share extension: `SuperviewHostView { [weak self] in self?.view }`.
public struct SuperviewHostView: BergamotHostView {
    private let superview: @MainActor () -> UIView?

    public init(_ superview: @escaping @MainActor () -> UIView?) {
        self.superview = superview
    }

    public func attach(_ webView: WKWebView) {
        guard let host = superview() else {
            BergamotLog.engine.notice("No host view; the engine runs detached and may be throttled")
            return
        }
        webView.alpha = 0.01
        webView.isUserInteractionEnabled = false
        webView.isAccessibilityElement = false
        webView.accessibilityElementsHidden = true
        host.addSubview(webView)
        host.sendSubviewToBack(webView)
    }

    public func detach(_ webView: WKWebView) {
        webView.removeFromSuperview()
    }
}
#endif
#endif

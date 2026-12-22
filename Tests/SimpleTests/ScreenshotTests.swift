import AppKit
import SwiftUI
import Testing
import SimpleCore
@testable import Simple

/// Draws the Mac window and Settings off-screen to PNGs in build/screenshots, light and dark, so the
/// design can be reviewed without launching the app (which needs the Accessibility grant).
/// Runs only with SIMPLE_SCREENSHOTS=1.
/// A window the screen's height doesn't clamp (the off-screen render can be taller than the display).
private final class TallWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SIMPLE_SCREENSHOTS"] == "1"))
@MainActor struct ScreenshotTests {
    static let out = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("build/screenshots")

    func render(_ view: some View, size: NSSize, name: String, dark: Bool) async throws {
        let bitmap = try await capture(view, size: size, dark: dark)
        try FileManager.default.createDirectory(at: Self.out, withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: Self.out.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    /// Draws the window off-screen and returns its bitmap (title bar included, square corners, no shadow).
    func capture(_ view: some View, size: NSSize, dark: Bool) async throws -> NSBitmapImageRep {
        let window = TallWindow(contentViewController: NSHostingController(rootView: view))
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.title = "Simple"
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.setContentSize(size)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        // An active app's key window draws the sidebar selection normally (inactive, it comes out black).
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        for _ in 0..<30 {   // let SwiftUI lay out and the async checks land
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let frameView = try #require(window.contentView?.superview)
        let bitmap = try #require(frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds))
        frameView.cacheDisplay(in: frameView.bounds, to: bitmap)
        return bitmap
    }

    /// README output folder (kept out of Assets so a test run never rewrites tracked files by itself).
    static let readmeOut = out.appendingPathComponent("readme")

    func writeReadme(_ data: Data, _ name: String) throws {
        try FileManager.default.createDirectory(at: Self.readmeOut, withIntermediateDirectories: true)
        try data.write(to: Self.readmeOut.appendingPathComponent(name))
    }

    /// Frames a capture like a macOS window screenshot: rounded corners (10 pt), a soft drop shadow and even
    /// transparent margins, scaled so the whole image is `width` pixels wide.
    static func framed(_ rep: NSBitmapImageRep, width: Int, cornerPoints: CGFloat = 10, hairline: Bool = true) throws -> Data {
        let image = try #require(rep.cgImage)
        let outW = CGFloat(width)
        let margin = (outW * 0.04).rounded()
        let inner = outW - 2 * margin
        let scale = inner / CGFloat(image.width)
        let innerH = (CGFloat(image.height) * scale).rounded()
        let outH = innerH + 2 * margin
        let pixelsPerPoint = CGFloat(image.width) / rep.size.width
        let radius = cornerPoints * pixelsPerPoint * scale
        let ctx = try #require(CGContext(data: nil, width: Int(outW), height: Int(outH), bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.interpolationQuality = .high
        let rect = CGRect(x: margin, y: margin, width: inner, height: innerH)
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        // Shadow first, cast by an opaque shape, then the image on top of it, clipped to the same shape.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -outW * 0.006), blur: outW * 0.016, color: CGColor(gray: 0, alpha: 0.30))
        ctx.addPath(path); ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(path); ctx.clip()
        ctx.draw(image, in: rect)
        ctx.restoreGState()
        if hairline {
            ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.18)); ctx.setLineWidth(1); ctx.strokePath()
        }
        let out = NSBitmapImageRep(cgImage: try #require(ctx.makeImage()))
        return try #require(out.representation(using: .png, properties: [:]))
    }

    @Test(arguments: [false, true])
    func mainWindow(dark: Bool) async throws {
        UserDefaults.standard.removeObject(forKey: "macDocument")
        let model = MacEditorModel()
        model.refresh()
        try await render(MainView(model: model, status: AppStatus()), size: NSSize(width: 1180, height: 760), name: "mac-write", dark: dark)
    }

    @Test(arguments: [false, true])
    func translatePage(dark: Bool) async throws {
        try await render(MainView(model: MacEditorModel(), status: AppStatus(), initial: .translate),
                         size: NSSize(width: 1180, height: 760), name: "mac-translate", dark: dark)
    }

    @Test(arguments: [false, true])
    func settings(dark: Bool) async throws {
        let model = SettingsModel(assistant: SystemWritingAssistant(), translator: .shared)
        try await render(SettingsView(model: model), size: NSSize(width: 560, height: 760), name: "mac-settings", dark: dark)
    }

    /// The suggestion card that opens on a click in another app, as the panel draws it: a white card on a
    /// transparent background, then framed with its own shadow.
    @Test(arguments: ["spelling", "style"])
    func suggestionCard(kind: String) async throws {
        let suggestion = kind == "spelling"
            ? WritingSuggestion(kind: .correctness, title: "Possible misspelling", explanation: "“recieve” may be misspelled. Did you mean “receive”?",
                                original: "recieve", replacement: "receive", range: NSRange(location: 0, length: 7), isSpelling: true)
            : WritingSuggestion(kind: .clarity, title: "Wordy phrase", explanation: "Replace “in order to” with “to”.",
                                original: "in order to", replacement: "to", range: NSRange(location: 0, length: 11))
        let first = kind == "spelling"
        let actions = SuggestionCardActions(apply: {}, ignore: {}, learn: {}, rewrite: { _ in }, close: {},
                                            previous: first ? nil : {}, next: {}, more: {})
        let position = SuggestionCardPosition(jobs: [.spelling, .grammar, .style, .style], index: first ? 0 : 2)
        let host = NSHostingView(rootView: SuggestionCardView(suggestion: suggestion, actions: actions, position: position))
        host.appearance = NSAppearance(named: .aqua)
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        for _ in 0..<10 { try await Task.sleep(nanoseconds: 100_000_000) }
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        // The card's corners are rounded by its own background shape (radius 12), so clip at 12 pt.
        try writeReadme(Self.framed(bitmap, width: 688, cornerPoints: 12, hairline: false), "simple-mac-card-\(kind).png")
    }

    /// The Rewrite and Translate cards over other apps, for a look beside the suggestion card, and the button.
    @Test func floatingCards() async throws {
        let rewrite = RewriteModel(original: "we need this asap", phase: .result("We would appreciate having this as soon as possible.", .professional))
        try await renderCard(RewriteCardView(model: rewrite, accept: {}, copy: {}, close: {}), name: "mac-card-rewrite")
        try await renderCard(FieldButtonView(issues: 3) {}, name: "mac-button-count")
        try await renderCard(FieldButtonView(issues: 0) {}, name: "mac-button-clear")
        let model = MacEditorModel()
        model.refresh()
        model.perform(.accept)
        model.perform(.next)
        try await renderCard(MainView(model: model, status: AppStatus(), sidebarHidden: true).frame(width: 1000, height: 640), name: "mac-write-keyboard")
        let failed = WritingSuggestion(kind: .correctness, title: "Its Contraction (Harper)", explanation: "Replace “its” with “it's”.",
                                       original: "its", replacement: "it's", range: NSRange(location: 0, length: 3))
        try await renderCard(SuggestionCardView(suggestion: failed, actions: SuggestionCardActions(apply: {}, ignore: {}, learn: {}, rewrite: { _ in }, close: {}, more: {}),
                                                state: .failed("This app did not take the change. Copy it and paste it over the words instead.")), name: "mac-card-failed")
    }

    private func renderCard(_ view: some View, name: String) async throws {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: .aqua)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: host.frame.size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = host
        window.orderFront(nil)
        defer { window.close() }
        for _ in 0..<5 { try await Task.sleep(nanoseconds: 100_000_000) }
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try FileManager.default.createDirectory(at: Self.out, withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: Self.out.appendingPathComponent("\(name).png"))
    }

    /// The Mac App Store listing: the store edition's layout (no Everywhere) at 1280×800 points, 2560×1600 pixels (an accepted Mac App Store size).
    @Test(arguments: ["write", "translate"])
    func appStore(page: String) async throws {
        AppEdition.storeLayout = true
        defer { AppEdition.storeLayout = false }
        UserDefaults.standard.removeObject(forKey: "macDocument")
        let model = MacEditorModel()
        model.refresh()
        try await render(MainView(model: model, status: AppStatus(), initial: page == "write" ? .write : .translate, sidebarHidden: true),
                         size: NSSize(width: 1280, height: 800), name: "appstore-mac-\(page)", dark: false)
    }

    /// README images: the window with its sidebar hidden (an off-screen render can't draw the sidebar list),
    /// sized so nothing is cut mid-card, then framed like a window capture.
    @Test(arguments: [("write", false), ("write", true), ("translate", false), ("translate", true)])
    func readme(page: String, dark: Bool) async throws {
        UserDefaults.standard.removeObject(forKey: "macDocument")
        let model = MacEditorModel()
        model.refresh()
        let write = page == "write"
        let bitmap = try await capture(MainView(model: model, status: AppStatus(), initial: write ? .write : .translate, sidebarHidden: true),
                                       size: NSSize(width: 1180, height: write ? 732 : 640), dark: dark)
        try writeReadme(Self.framed(bitmap, width: write ? 1640 : 800), "simple-mac-\(page)-\(dark ? "dark" : "light").png")
    }

    /// Settings tall enough to show every section whole.
    @Test(arguments: [false, true])
    func readmeSettings(dark: Bool) async throws {
        let model = SettingsModel(assistant: SystemWritingAssistant(), translator: .shared)
        let bitmap = try await capture(SettingsView(model: model), size: NSSize(width: 560, height: 932), dark: dark)
        try writeReadme(Self.framed(bitmap, width: 600), "simple-mac-settings-\(dark ? "dark" : "light").png")
    }

    /// iPhone screens (set SIMPLE_IPHONE_SHOTS to the folder holding the simulator PNGs): the device's rounded
    /// screen corners (about 55 pt at 3x) on a transparent background, with a hairline edge.
    @Test(arguments: [("write", "F9FB181E-F6DA-497E-8DFF-3AD161B7C89E"), ("translate", "A5D60AD4-4FD3-4B30-B457-E0BB96AC3B7C"), ("settings", "3D774B36-8D58-4166-8DB5-F405D4313FC7")])
    func readmePhone(page: String, file: String) throws {
        let dir = try #require(ProcessInfo.processInfo.environment["SIMPLE_IPHONE_SHOTS"])
        let source = try #require(NSImage(contentsOf: URL(fileURLWithPath: dir).appendingPathComponent("\(file).png")))
        let rep = try #require(source.representations.first as? NSBitmapImageRep)
        let src = try #require(rep.cgImage)
        let outW = 500
        let scale = CGFloat(outW) / CGFloat(src.width)
        let outH = Int((CGFloat(src.height) * scale).rounded())
        let ctx = try #require(CGContext(data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.interpolationQuality = .high
        let radius = 55 * 3 * scale
        let rect = CGRect(x: 0, y: 0, width: outW, height: outH)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)); ctx.clip()
        ctx.draw(src, in: rect)
        ctx.restoreGState()
        ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.18)); ctx.setLineWidth(1); ctx.strokePath()
        let out = NSBitmapImageRep(cgImage: try #require(ctx.makeImage()))
        try writeReadme(try #require(out.representation(using: .png, properties: [:])), "simple-ios-\(page).png")
    }
}

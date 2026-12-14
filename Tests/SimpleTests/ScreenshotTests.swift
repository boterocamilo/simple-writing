import AppKit
import SwiftUI
import Testing
import SimpleCore
@testable import Simple

/// Draws the Mac window and Settings off-screen to PNGs in build/screenshots, light and dark, so the
/// design can be reviewed without launching the app (which needs the Accessibility grant).
/// Runs only with SIMPLE_SCREENSHOTS=1.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SIMPLE_SCREENSHOTS"] == "1"))
@MainActor struct ScreenshotTests {
    static let out = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("build/screenshots")

    func render(_ view: some View, size: NSSize, name: String, dark: Bool) async throws {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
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
        try FileManager.default.createDirectory(at: Self.out, withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: Self.out.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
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

    /// The suggestion card that opens on a click in another app, on a grey "page" so its edges show.
    @Test(arguments: ["spelling", "style"])
    func suggestionCard(kind: String) async throws {
        let suggestion = kind == "spelling"
            ? WritingSuggestion(kind: .correctness, title: "Possible misspelling", explanation: "“recieve” may be misspelled. Did you mean “receive”?",
                                original: "recieve", replacement: "receive", range: NSRange(location: 0, length: 7), isSpelling: true)
            : WritingSuggestion(kind: .clarity, title: "Wordy phrase", explanation: "Replace “in order to” with “to”.",
                                original: "in order to", replacement: "to", range: NSRange(location: 0, length: 11))
        let actions = SuggestionCardActions(apply: {}, ignore: {}, learn: {}, rewrite: { _ in }, close: {})
        let view = ZStack {
            Color(white: 0.85)
            SuggestionCardView(suggestion: suggestion, actions: actions).padding(24)
        }
        try await render(view, size: NSSize(width: 360, height: 340), name: "mac-card-\(kind)", dark: true)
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

    /// README images: the window with its sidebar hidden (an off-screen render can't draw the sidebar list).
    @Test(arguments: [("write", false), ("write", true), ("translate", false), ("translate", true)])
    func readme(page: String, dark: Bool) async throws {
        UserDefaults.standard.removeObject(forKey: "macDocument")
        let model = MacEditorModel()
        model.refresh()
        try await render(MainView(model: model, status: AppStatus(), initial: page == "write" ? .write : .translate, sidebarHidden: true),
                         size: NSSize(width: 1180, height: 740), name: "readme-mac-\(page)", dark: dark)
    }
}

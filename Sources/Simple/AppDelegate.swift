import AppKit
import SwiftUI
import SimpleCore
import SimpleTranslate
import ApplicationServices

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var window: NSWindow!
    private let model = MacEditorModel()
    private let status = AppStatus()
    private var licences: LicencesWindowController?
    private let systemAssistant = SystemWritingAssistant()
    private lazy var setup = SetupWindowController(assistant: systemAssistant)
    private var settings: SettingsWindowController?
    private var appliedAppearance: AppAppearance?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(AppPreferences().activationPolicy(windowOpen: true))
        // Simple lives in the menu bar: the Dock icon comes and goes with its windows.
        for name in [NSWindow.willCloseNotification, NSWindow.didBecomeKeyNotification, NSWindow.didMiniaturizeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // After the close finishes, so the closing window no longer counts as open.
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.updateDockPresence() } }
            }
        }
        NotificationCenter.default.addObserver(forName: AppPreferences.dockPresenceDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateDockPresence() }
        }
        applyAppearance()
        // Settings changes the look through the same defaults key.
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyAppearance() }
        }
        NSApp.mainMenu = makeMainMenu()
        AIWriter.prewarm()
        if let harper = Harper.shared { DispatchQueue.global(qos: .userInitiated).async { harper.start(timeout: 5) } }
        NotificationCenter.default.addObserver(forName: HarperEngine.statusDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.checkerStatus = HarperEngine.status }
        }
        // Whatever was checked with the Apple fallback while Harper started gets checked again by Harper.
        NotificationCenter.default.addObserver(forName: HarperEngine.didBecomeReady, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.refresh(); self?.systemAssistant.refreshAnalysis() }
        }
        // A slow pass finished in the background: re-check only the field still showing that text.
        NotificationCenter.default.addObserver(forName: HarperEngine.didCatchUp, object: nil, queue: .main) { [weak self] note in
            guard let text = note.userInfo?[HarperEngine.caughtUpTextKey] as? String else { return }
            MainActor.assumeIsolated {
                self?.model.refresh(ifShowing: text)
                self?.systemAssistant.refreshAnalysis(ifShowing: text)
            }
        }

        status.toggleEverywhere = { [weak self] in self?.systemAssistant.toggleEverywhereMode() }
        status.openSettings = { [weak self] in self?.showSettings() }
        window = makeWindow()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        systemAssistant.onStateChange = { [weak self] message in
            guard let self else { return }
            self.status.everywhereMessage = message
            self.status.everywhereOn = self.systemAssistant.isRunning || self.systemAssistant.isWaitingForAccessibility
            self.settings?.refresh()
        }
        systemAssistant.onOpenApp = { [weak self] in self?.showWindow() }
        systemAssistant.onOpenSetup = { [weak self] in self?.showSetup() }
        systemAssistant.onOpenSettings = { [weak self] in self?.showSettings() }
        if AXIsProcessTrusted() {
            systemAssistant.start()
        } else {
            DispatchQueue.main.async { [weak self] in self?.showSetup() }
        }
        status.everywhereOn = systemAssistant.isRunning || systemAssistant.isWaitingForAccessibility
        // Right after login the spell server may not be up yet; NSSpellChecker then raises an Objective-C
        // exception that AppKit swallows, skipping the rest of this method. Analyse the document last,
        // on a later run-loop pass, so it can never stop everywhere mode from starting.
        DispatchQueue.main.async { [weak self] in self?.model.refresh() }
    }

    /// The window: a SwiftUI sidebar, document and inspector under a unified toolbar.
    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: MainView(model: model, status: status)))
        window.title = "Simple"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 1180, height: 760))
        window.center()
        window.setFrameAutosaveName("SimpleMainWindow")
        return window
    }

    /// Automatic follows macOS; Light and Dark override it for every Simple window. Runs on every
    /// defaults change, so it returns at once unless the choice itself changed.
    private func applyAppearance() {
        let choice = AppAppearance.saved()
        guard choice != appliedAppearance else { return }
        appliedAppearance = choice
        let appearance: NSAppearance? = switch choice {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
        if NSApp.appearance?.name != appearance?.name { NSApp.appearance = appearance }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.saveNow()
        systemAssistant.releaseEnhancedUserInterface()
        SimpleTranslator.shared.shutdown()
        Harper.shared?.stop(timeout: 1)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    /// Closing the last window leaves Simple running in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func showWindow() {
        bringForward(window)
    }

    /// Puts Simple back in the Dock (unless the user chose never to) and brings `window` to the front.
    func bringForward(_ window: NSWindow?) {
        NSApp.setActivationPolicy(AppPreferences().activationPolicy(windowOpen: true))
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// In the Dock while a Simple window is open, menu bar only otherwise. Panels (underlines, the field
    /// button, Rewrite and Translate cards) and the status item do not count: they float over other apps.
    private func updateDockPresence() {
        let windowOpen = NSApp.windows.contains { window in
            window.isVisible && !(window is NSPanel) && window.styleMask.contains(.titled)
        } || NSApp.windows.contains { $0.isMiniaturized }
        let policy = AppPreferences().activationPolicy(windowOpen: windowOpen)
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        // A window opened from the menu bar (Settings, Setup) keeps focus once the Dock icon appears.
        if policy == .regular { NSApp.activate(ignoringOtherApps: true) }
    }

    @objc private func newDocument() { model.newDocument() }

    @objc private func showSetup() { setup.present() }

    @objc private func showSettings() {
        let controller = settings ?? SettingsWindowController(assistant: systemAssistant)
        controller.onOpenLicences = { [weak self] in self?.showLicences() }
        settings = controller
        controller.present()
    }

    @objc private func toggleLaunchAtLogin() { if let message = LaunchAtLogin.toggle() { model.notice = message } }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleLaunchAtLogin) { menuItem.state = LaunchAtLogin.isEnabled ? .on : .off }
        return true
    }

    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = menu
            main.addItem(item)
        }
        func item(_ title: String, _ action: Selector?, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = target
            return item
        }
        submenu("Simple", [
            item("About Simple", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            item("Settings…", #selector(showSettings), ",", target: self),
            item("Setup Guide…", #selector(showSetup), target: self),
            item("Launch at Login", #selector(toggleLaunchAtLogin), target: self),
            item("Open-Source Licences", #selector(showLicences), target: self),
            .separator(),
            item("Hide Simple", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            .separator(),
            item("Quit Simple", #selector(NSApplication.terminate(_:)), "q")
        ])
        submenu("File", [
            item("New Document", #selector(newDocument), "n", target: self)
        ])
        submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a")
        ])
        submenu("View", [
            item("Toggle Sidebar", #selector(NSSplitViewController.toggleSidebar(_:)), "s", [.command, .control])
        ])
        submenu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
            item("Show Simple", #selector(showMainWindow), "0", target: self)
        ])
        submenu("Help", [item("Simple Setup Guide", #selector(showSetup), "?", target: self)])
        return main
    }

    @objc private func showMainWindow() { showWindow() }

    @objc private func showLicences() {
        let controller = licences ?? LicencesWindowController()
        licences = controller
        controller.present()
    }
}

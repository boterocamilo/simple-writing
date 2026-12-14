import AppKit
import ApplicationServices
import Observation
import SwiftUI
import SimpleCore
import SimpleTranslate

/// Simple > Settings: a standard Mac settings window drawn in SwiftUI, in grouped sections with
/// coloured icon tiles: Appearance, General, Everywhere, Apple Intelligence, Translation, About.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let model: SettingsModel
    var onOpenLicences: (() -> Void)? {
        get { model.openLicences }
        set { model.openLicences = newValue }
    }

    init(assistant: SystemWritingAssistant, translator: SimpleTranslator? = nil) {
        model = SettingsModel(assistant: assistant, translator: translator ?? .shared)
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
        window.title = "Simple Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        window.center()
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        refresh()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidBecomeKey(_ notification: Notification) { refresh() }

    func refresh() { model.refresh() }
}

/// What Settings shows and changes.
@MainActor @Observable
final class SettingsModel {
    var launchAtLogin = LaunchAtLogin.isEnabled
    var hideFromDock = AppPreferences().hideFromDock
    var everywhereOn = false
    var waitingForAccessibility = false
    var accessibilityAllowed = AXIsProcessTrusted()
    var installed: [(pair: String, bytes: Int64)] = []
    var message: String?
    @ObservationIgnored var openLicences: (() -> Void)?

    @ObservationIgnored private let assistant: SystemWritingAssistant
    @ObservationIgnored let translator: SimpleTranslator

    init(assistant: SystemWritingAssistant, translator: SimpleTranslator) {
        self.assistant = assistant
        self.translator = translator
        refresh()
    }

    func refresh() {
        launchAtLogin = LaunchAtLogin.isEnabled
        hideFromDock = AppPreferences().hideFromDock
        everywhereOn = assistant.isRunning || assistant.isWaitingForAccessibility
        waitingForAccessibility = assistant.isWaitingForAccessibility
        accessibilityAllowed = AXIsProcessTrusted()
        installed = translator.installed()
    }

    func toggleLaunchAtLogin() {
        message = LaunchAtLogin.toggle()
        refresh()
    }

    func toggleEverywhere() {
        assistant.toggleEverywhereMode()
        refresh()
    }

    func remove(_ pair: String) {
        translator.remove(pair)
        message = "Removed \(SimpleTranslator.describe(pair: pair))."
        refresh()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
    }

    func openAppleIntelligenceSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension") { NSWorkspace.shared.open(url) }
    }

    /// Takes effect at once: the app delegate keeps the Dock icon in step with this choice.
    func setHideFromDock(_ hide: Bool) {
        AppPreferences().hideFromDock = hide
        hideFromDock = hide
        NotificationCenter.default.post(name: AppPreferences.dockPresenceDidChange, object: nil)
    }
}

struct SettingsView: View {
    @Bindable var model: SettingsModel
    @AppStorage(AppAppearance.defaultsKey) private var appearance: AppAppearance = .system
    @AppStorage(SimpleTranslator.targetKey) private var translateInto = ""

    var body: some View {
        Form {
            Section("Appearance") {
                Picker(selection: $appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
                } label: {
                    SettingsRowLabel("Look", symbol: "circle.lefthalf.filled", color: .simpleAccent)
                }
                .pickerStyle(.segmented)
            }

            Section("General") {
                Toggle(isOn: Binding(get: { model.launchAtLogin }, set: { _ in model.toggleLaunchAtLogin() })) {
                    SettingsRowLabel("Open at Login", symbol: "power", color: .systemGray)
                }
                Toggle(isOn: Binding(get: { model.hideFromDock }, set: { model.setHideFromDock($0) })) {
                    SettingsRowLabel("Never Show in the Dock", symbol: "dock.rectangle", color: .systemGray)
                    Text("Simple leaves the Dock when you close its windows and stays in the menu bar. Turn this on to keep it out of the Dock even while a window is open.")
                }
            }

            Section("Everywhere") {
                Toggle(isOn: Binding(get: { model.everywhereOn }, set: { _ in model.toggleEverywhere() })) {
                    SettingsRowLabel("Check in Other Apps", symbol: "rectangle.on.rectangle", color: .systemBlue)
                    Text("Checks your writing in Mail, Notes, Slack and other apps through Accessibility.")
                }
                LabeledContent {
                    if model.accessibilityAllowed {
                        Text("Allowed")
                    } else {
                        Button("Open Accessibility Settings") { model.openAccessibilitySettings() }
                    }
                } label: {
                    SettingsRowLabel("Accessibility", symbol: "accessibility", color: .systemBlue)
                    if !model.accessibilityAllowed {
                        Text(model.waitingForAccessibility ? "Waiting for permission…" : "Permission required")
                    }
                }
            }

            Section("Apple Intelligence") {
                LabeledContent {
                    if AIWriter.isAvailable {
                        Text("On")
                    } else {
                        Button("Open Settings") { model.openAppleIntelligenceSettings() }
                    }
                } label: {
                    SettingsRowLabel("Grammar and Tone", symbol: "sparkles", color: .systemBlue)
                    Text(AIWriter.isAvailable ? "Uses Apple's on-device model." : "Turn on Apple Intelligence for grammar and tone checks.")
                }
            }

            Section("Translation") {
                Picker(selection: $translateInto) {
                    Text("Automatic").tag("")
                    ForEach(TranslationFlow.sortedTargetChoices, id: \.self) { Text(TranslationFlow.name($0)).tag($0) }
                } label: {
                    SettingsRowLabel("Translate Into", symbol: "character.bubble", color: .systemYellow)
                }
                if model.installed.isEmpty {
                    Text("No languages downloaded yet. Each language pair downloads once from Mozilla, when you first need it.")
                        .font(.callout)
                } else {
                    ForEach(model.installed, id: \.pair) { item in
                        LabeledContent(SimpleTranslator.describe(pair: item.pair)) {
                            HStack(spacing: 8) {
                                Text(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file))
                                Button("Remove") { model.remove(item.pair) }
                            }
                        }
                    }
                }
            }

            Section("About") {
                LabeledContent {
                    Text("Everything runs on this Mac. Only language downloads use the network, and Simple asks first.")
                        .multilineTextAlignment(.trailing)
                } label: {
                    SettingsRowLabel("Privacy", symbol: "lock.shield", color: .systemTeal)
                }
                LabeledContent {
                    Button("Show") { model.openLicences?() }
                } label: {
                    SettingsRowLabel("Open-Source Licences", symbol: "doc.text", color: .systemGray)
                }
                if let message = model.message {
                    Text(message).font(.callout)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .frame(minHeight: 620)
    }
}

/// A settings label with a coloured icon tile, as in System Settings.
struct SettingsRowLabel: View {
    let title: String
    let symbol: String
    let color: NSColor

    init(_ title: String, symbol: String, color: NSColor) {
        self.title = title; self.symbol = symbol; self.color = color
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color(nsColor: NSColor(white: 1, alpha: 1)))   // white glyph on a coloured tile
                .frame(width: 24, height: 24)
                .background(Color(nsColor: color), in: .rect(cornerRadius: SimpleRadius.control))
                .accessibilityHidden(true)
        }
    }
}

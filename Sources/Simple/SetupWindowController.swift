#if !SIMPLE_APP_STORE
import AppKit
import ApplicationServices
import Observation
import SwiftUI
import SimpleCore

/// What the setup guide shows: each step with its live status, so the user can see exactly what is left to do.
@MainActor @Observable
final class SetupModel {
    struct Step: Identifiable {
        let id: Int
        let title: String
        let detail: String
        let symbol: String
        let color: NSColor
        let optional: Bool
        let isDone: () -> Bool
        let actionTitle: String?
        let action: (() -> Void)?
        var secondaryTitle: String?
        var secondaryAction: (() -> Void)?
    }

    private(set) var steps: [Step] = []
    private(set) var done: [Bool] = []
    var error: String?
    @ObservationIgnored private let assistant: SystemWritingAssistant
    @ObservationIgnored var close: () -> Void = {}

    init(assistant: SystemWritingAssistant) {
        self.assistant = assistant
        steps = makeSteps()
        refresh()
    }

    var isSetupComplete: Bool { steps.filter { !$0.optional }.allSatisfy { $0.isDone() } }

    var summary: String {
        isSetupComplete ? "You're all set. Start typing in any app." : "A few steps and Simple will check your writing in every app."
    }

    func refresh() { done = steps.map { $0.isDone() } }

    func isDone(_ step: Step) -> Bool { done.indices.contains(step.id) ? done[step.id] : false }

    private func makeSteps() -> [Step] {
        let bundlePath = Bundle.main.bundlePath
        return [
            Step(id: 0, title: "Install in Applications",
                 detail: bundlePath.hasPrefix("/Volumes/")
                    ? "You are running Simple from the installer disk. Drag it into Applications, eject the disk and open it from there."
                    : "Simple is installed at \(bundlePath).",
                 symbol: "square.and.arrow.down", color: .systemGray, optional: false,
                 isDone: { !bundlePath.hasPrefix("/Volumes/") }, actionTitle: nil, action: nil),
            Step(id: 1, title: "Allow Accessibility access",
                 detail: "Lets Simple read and correct the text field you are typing in. System Settings › Privacy & Security › Accessibility › turn on Simple.\nIf Simple is already switched on but this step stays unfinished, macOS is holding an approval for an older build: click Reset & Ask Again, then switch it on once more.",
                 symbol: "accessibility", color: .systemBlue, optional: false,
                 isDone: { AXIsProcessTrusted() },
                 actionTitle: "Open Accessibility Settings", action: { [weak self] in self?.requestAccessibility() },
                 secondaryTitle: "Reset & Ask Again", secondaryAction: { [weak self] in self?.resetAccessibility() }),
            Step(id: 2, title: "Turn on checking in other apps",
                 detail: "Checks your writing in Slack, Notes, Mail, Zoom, Sublime Text and most other apps. Starts automatically once access is allowed.",
                 symbol: "rectangle.on.rectangle", color: .systemBlue, optional: false,
                 isDone: { [weak self] in self?.assistant.isRunning ?? false },
                 actionTitle: "Turn On", action: { [weak self] in self?.assistant.start() }),
            Step(id: 3, title: "Turn on Apple Intelligence (optional)",
                 detail: "Adds AI grammar, clarity and tone checks plus sentence rewrites, all on this Mac. Without it you still get spelling, grammar and style checks.",
                 symbol: "sparkles", color: .systemBlue, optional: true,
                 isDone: { AIWriter.isAvailable },
                 actionTitle: "Open Apple Intelligence Settings",
                 action: { if let url = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension") { NSWorkspace.shared.open(url) } }),
            Step(id: 4, title: "Try it",
                 detail: "Open TextEdit or Notes and type:  I recieve alot of messages.\nThe mistakes get underlined. Click an underline to see the fix, or right-click it for a menu.",
                 symbol: "text.cursor", color: .simpleAccent, optional: true,
                 isDone: { false },
                 actionTitle: "Open TextEdit", action: { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/TextEdit.app")) })
        ]
    }

    func requestAccessibility() {
        assistant.start()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
    }

    /// macOS ties the Accessibility approval to the exact signed build. When an approval exists for a different build the
    /// switch looks on but access is denied; clearing Simple's own entry lets macOS ask again for this build.
    func resetAccessibility() {
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "Accessibility", Bundle.main.bundleIdentifier ?? "app.simplewrite.mac"]
        do {
            try reset.run()
            reset.waitUntilExit()
        } catch {
            self.error = "Could not reset the permission: \(error.localizedDescription)"
            return
        }
        error = nil
        requestAccessibility()
    }
}

/// First-run and on-demand setup guide.
@MainActor
final class SetupWindowController: NSWindowController {
    private let model: SetupModel
    private var refreshTimer: Timer?

    var isSetupComplete: Bool { model.isSetupComplete }

    init(assistant: SystemWritingAssistant) {
        model = SetupModel(assistant: assistant)
        let window = NSWindow(contentViewController: NSHostingController(rootView: SetupView(model: model)))
        window.title = "Simple Setup"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        super.init(window: window)
        model.close = { [weak self] in self?.close() }
        window.center()
        NotificationCenter.default.addObserver(self, selector: #selector(windowWillClose), name: NSWindow.willCloseNotification, object: window)
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        model.refresh()
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.model.refresh() } }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func windowWillClose() { refreshTimer?.invalidate(); refreshTimer = nil }
}

struct SetupView: View {
    let model: SetupModel

    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    KindShapes(side: 20)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Set up Simple").font(.title3.weight(.semibold))
                        Text(model.summary).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                if let error = model.error {
                    Text(error).font(.callout)
                }
            }

            Section("Steps") {
                ForEach(model.steps) { step in
                    SetupStepRow(step: step, done: model.isDone(step), isLast: step.id == model.steps.count - 1)
                }
            }

            Section("How it works") {
                HowItWorksRow(text: "Underlines show what to fix: red for spelling, blue for grammar, green for style.") {
                    KindShapes(side: 12)
                }
                HowItWorksRow(text: "Click an underline to see the fix and why. Accept or Ignore it and the card goes on to the next one.") {
                    KindMark(job: .grammar, side: 12)
                }
                if let accept = AppPreferences().shortcutModifiers.label(.accept) {
                    HowItWorksRow(text: "Or use the keyboard: \(accept) opens the first suggestion, then accepts it. With ↓ you ignore it, with ← and → you move. Change the keys in Settings.") {
                        Image(systemName: "keyboard").foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                }
                HowItWorksRow(text: "The round button by the text opens the first suggestion. Drag it if it covers your words: Simple remembers its place in each app. Right-click it for language, rewrite and translate.") {
                    AppMarkView(side: 5)
                }
                HowItWorksRow(text: "Select text in any app to rewrite it as Professional, Friendly, Confident or Concise, or to translate it.") {
                    KindMark(job: .style, side: 12)
                }
                HowItWorksRow(text: "Simple lives in the menu bar when its windows are closed. The menu shows how many issues the current field has and can pause checking or leave an app alone.") {
                    KindMark(job: .spelling, side: 12)
                }
                HowItWorksRow(text: "Everything runs on this Mac. Your text is never sent anywhere.") {
                    PrivacyMark()
                }
            }

            Section {
                HStack {
                    Spacer()
                    Button("Done", action: model.close)
                        .sheetPrimary()
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 720)
    }
}

private struct SetupStepRow: View {
    let step: SetupModel.Step
    let done: Bool
    let isLast: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            SettingsRowLabel("", symbol: step.symbol, color: step.color)
                .labelStyle(.iconOnly)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(step.title).font(.headline)
                Text(step.detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                // "Try it" stays available; other actions go away once their step is done.
                if let actionTitle = step.actionTitle, !done || isLast {
                    HStack(spacing: 8) {
                        Button(actionTitle) { step.action?() }
                        if let secondary = step.secondaryTitle, !done {
                            Button(secondary) { step.secondaryAction?() }
                        }
                    }
                }
            }
            Spacer(minLength: 8)
            status
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var status: some View {
        if done {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color(nsColor: .systemGreen))
                .accessibilityLabel("Done")
        } else if step.optional {
            Image(systemName: "circle")
                .foregroundStyle(.tertiary)
                .accessibilityLabel("Optional")
        } else {
            Label("Required", systemImage: "exclamationmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(Color(nsColor: .systemOrange))
        }
    }
}

private struct HowItWorksRow<Mark: View>: View {
    let text: String
    @ViewBuilder let mark: Mark

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            mark.frame(minWidth: 16)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
#endif

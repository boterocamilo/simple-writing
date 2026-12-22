import SwiftUI
import UIKit
import SimpleCore

struct KeyboardSetupScreen: View {
    @State private var tryText = ""
    /// The step numbers' circle grows with the text size, so the number never gets clipped.
    @ScaledMetric(relativeTo: .headline) private var stepCircle: CGFloat = 26

    var body: some View {
        List {
            Section {
                Label("Check your writing in Messages, Mail, Slack, Notes and any other app, right from the keyboard.", systemImage: "keyboard.badge.ellipsis")
            }
            Section("Turn on the keyboard") {
                step(1, "Tap **Open Settings** below.")
                step(2, "Tap **Keyboards**, then turn on **Simple**.")
                step(3, "In any app, hold the 🌐 key and choose **Simple**.")
                Button("Open Settings", systemImage: "gear") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
            Section("How it works") {
                Label("The top fix appears above the keys. Tap it to accept it, or press and hold to ignore it.", systemImage: "text.badge.checkmark")
                Label("Tap the number of issues to go through them one card at a time: swipe between cards, then Accept, Ignore or Accept All.", systemImage: "rectangle.stack")
                Label("Tap ✦ to rewrite what you've typed in a different tone.", systemImage: "sparkles")
                Label(AIWriter.isAvailable ? "Grammar, clarity and tone checks use Apple's on-device model." : "Turn on Apple Intelligence in Settings for deeper clarity and tone checks and better rewrites. Spelling, grammar and style checks work without it.",
                      systemImage: AIWriter.isAvailable ? "apple.intelligence" : "exclamationmark.triangle")
            }
            Section {
                Label {
                    Text("Simple does not ask for Full Access, so the system blocks the keyboard from the network. What you type stays on \(UIDevice.thisDevice).")
                } icon: { PrivacyMark() }
            } header: {
                Text("Privacy")
            }
            Section("Try it") {
                TextField("Type here with the Simple keyboard", text: $tryText, axis: .vertical)
                    .accessibilityIdentifier("tryField")
                    .lineLimit(3...6)
            }
        }
        // Prominent headers are full contrast; the default grey failed the audit.
        .headerProminence(.increased)
        .navigationTitle("Keyboard")
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").font(.headline).foregroundStyle(Color(uiColor: .systemBackground))
                .frame(minWidth: stepCircle, minHeight: stepCircle)
                .background(Color(uiColor: .simpleAccentText), in: .circle)
                .accessibilityHidden(true)
            Text(text)
        }
    }
}

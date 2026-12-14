import SwiftUI
import UIKit
import SimpleCore
import SimpleTranslate

/// From [Spanish ⌄]  ⇄  [English ⌄], as Apple's Translate shows it: two language buttons with a
/// round swap button between them. Each button opens a menu with the recent languages first.
struct LanguageBar: View {
    /// nil means "Detect Language".
    let from: String?
    let to: String
    var fromChoices: [String]
    var toChoices: [String]
    /// Offer "Detect Language" in the From menu.
    var allowsDetect = false
    var recent: [String] = []
    let onFrom: (String?) -> Void
    let onTo: (String) -> Void
    let onSwap: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            languageMenu(title: from.map(TranslationFlow.name) ?? "Detect Language", label: "Translate from") {
                if allowsDetect {
                    Button { onFrom(nil) } label: { check("Detect Language", from == nil) }
                    Divider()
                }
                section(fromChoices, current: from) { onFrom($0) }
            }
            Button(action: onSwap) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(Color(uiColor: .tertiarySystemFill), in: .circle)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color(uiColor: .simpleAccentText))
            .disabled(from == nil)
            .accessibilityLabel("Swap languages")
            languageMenu(title: TranslationFlow.name(to), label: "Translate into") {
                section(toChoices, current: to) { onTo($0) }
            }
        }
        .padding(8)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: SimpleRadius.sheet))
    }

    @ViewBuilder
    private func languageMenu(title: String, label: String, @ViewBuilder content: () -> some View) -> some View {
        if typeSize.isAccessibilitySize {
            // At accessibility sizes the name is ordinary text, free to wrap (iOS holds a menu's label to a
            // fixed height, which clipped "Detect Language"), with a Change menu below it. VoiceOver hears the
            // language as the menu's value, so the text itself is not read twice.
            VStack(spacing: 4) {
                Text(title).font(.headline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
                Menu(content: content) {
                    HStack(spacing: 4) {
                        Text("Change").font(.headline)
                        Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
                }
                .accessibilityLabel(label)
                .accessibilityValue(title)
            }
        } else {
            Menu(content: content) {
                HStack(spacing: 4) {
                    Text(title).font(.headline).lineLimit(1)
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).accessibilityHidden(true)
                }
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
            }
            .accessibilityLabel(label)
            .accessibilityValue(title)
        }
    }

    /// Recent languages first, then every language by name.
    @ViewBuilder
    private func section(_ choices: [String], current: String?, choose: @escaping (String) -> Void) -> some View {
        let recentHere = recent.filter { choices.contains($0) }
        if !recentHere.isEmpty {
            Section("Recent") {
                ForEach(recentHere, id: \.self) { code in
                    Button { choose(code) } label: { check(TranslationFlow.name(code), code == current) }
                }
            }
        }
        Section("All Languages") {
            ForEach(choices, id: \.self) { code in
                Button { choose(code) } label: { check(TranslationFlow.name(code), code == current) }
            }
        }
    }

    @ViewBuilder
    private func check(_ title: String, _ on: Bool) -> some View {
        if on { Label(title, systemImage: "checkmark") } else { Text(title) }
    }
}

/// What a translation is doing, drawn from its step: the question before a download, progress, the
/// text arriving, the result, or why it failed. Shared by the sheet and the Translate tab.
struct TranslationStepView: View {
    let flow: TranslationFlow
    /// Shows the original under a "choose a language" note.
    var showsOriginal = true

    var body: some View {
        switch flow.step {
        case .idle:
            EmptyView()
        case .chooseLanguage(let note):
            Text(note).font(.callout)
            if showsOriginal {
                Text(flow.original).font(.body).foregroundStyle(.secondary).lineLimit(6)
                    .accessibilityLabel("Original text")
                    .accessibilityValue(flow.original)
            }
        case .consent(let pairs):
            TranslationHeader(title: TranslationFlow.consentTitle(pairs))
            Text(flow.consentText(pairs)).font(.callout)
        case .downloading(let progress):
            TranslationHeader(title: "Downloading \(flow.direction)…")
            ProgressView(value: progress)
                .tint(Color(uiColor: .simpleAccent))
                .accessibilityLabel("Download progress")
                .accessibilityValue("\(Int(progress * 100)) percent")
        case .translating(let partial):
            HStack(spacing: 8) {
                ProgressView()
                Text("Translating into \(TranslationFlow.name(flow.target))…").font(.headline)
            }
            .accessibilityElement(children: .combine)
            Text(partial).font(.body).foregroundStyle(.secondary)
                .accessibilityLabel("Translation so far")
                .accessibilityValue(partial)
        case .result(let translated):
            TranslationHeader(title: TranslationFlow.name(flow.target))
            Text(translated).font(.title3).textSelection(.enabled)
                .accessibilityLabel("Translation")
                .accessibilityValue(translated)
        case .failed(let message):
            TranslationHeader(title: "Translation")
            Text(message).font(.callout)
        }
    }
}

/// The translation mark and a title.
struct TranslationHeader: View {
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            TranslationMark()
            Text(title).font(.headline)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// What VoiceOver hears as a translation moves on: the download question, the download starting,
/// the translation ready, a failure. Shared by the sheet and the Translate tab.
@MainActor
enum TranslationAnnouncer {
    static func announce(_ step: TranslationFlow.Step, after old: TranslationFlow.Step, flow: TranslationFlow) {
        let message: String? = switch step {
        case .downloading where !isDownloading(old): "Downloading \(flow.direction)"
        case .result: "Translation ready"
        case .failed(let reason): reason
        case .consent(let pairs): TranslationFlow.consentTitle(pairs)
        default: nil
        }
        if let message { UIAccessibility.post(notification: .announcement, argument: message) }
    }

    private static func isDownloading(_ step: TranslationFlow.Step) -> Bool {
        if case .downloading = step { true } else { false }
    }
}

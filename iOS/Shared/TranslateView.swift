import SwiftUI
import UIKit
import SimpleTranslate

/// The translate screen, shared by the app's sheet and the share extension. It only draws
/// `TranslationFlow`'s steps; the flow decides when to ask, download and translate.
struct TranslateView: View {
    let flow: TranslationFlow
    let translator: SimpleTranslator
    /// Puts the translation back into the document; `nil` where that isn't possible (sharing).
    var onReplace: ((String) -> Void)?
    var onDone: () -> Void

    @State private var showsLanguages = false
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    languagePickers
                    stepContent
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .navigationTitle("Translate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                BarButton(title: isFinished ? "Done" : "Cancel", placement: .cancellationAction) { flow.cancel(); onDone() }
                ToolbarItem(placement: .primaryAction) {
                    Button("Languages", systemImage: "arrow.down.circle") { showsLanguages = true }
                        .accessibilityLabel("Downloaded languages")
                        // A pair can't be removed while it is downloading or translating.
                        .disabled(flow.isWorking)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { actions }
            .sheet(isPresented: $showsLanguages) {
                NavigationStack { LanguagesView(translator: translator) }
            }
        }
        .task { if flow.step == .idle { flow.start() } }
        .onChange(of: flow.step) { old, new in
            copied = false
            TranslationAnnouncer.announce(new, after: old, flow: flow)
        }
    }

    private var isFinished: Bool {
        if case .result = flow.step { true } else { false }
    }

    // MARK: Languages

    private var languagePickers: some View {
        LanguageBar(
            from: flow.source, to: flow.target,
            fromChoices: flow.sourceChoices, toChoices: flow.targetChoices,
            recent: translator.recentPairs.flatMap { [$0.from, $0.to] },
            onFrom: { if let code = $0 { flow.setSource(code) } },
            onTo: { flow.setTarget($0) },
            onSwap: { flow.swapLanguages() }
        )
        .disabled(flow.isWorking)
    }

    // MARK: Steps

    @ViewBuilder private var stepContent: some View {
        if flow.step == .idle { ProgressView().frame(maxWidth: .infinity) }
        TranslationStepView(flow: flow)
    }

    // MARK: Actions

    @ViewBuilder private var actions: some View {
        let buttons = actionButtons
        if !buttons.isEmpty {
            VStack(spacing: 0) {
                Divider()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { ForEach(buttons) { $0.view } }
                    VStack(spacing: 8) { ForEach(buttons) { $0.view } }
                }
                .padding(16)
            }
            .background(.bar)
        }
    }

    private struct ActionButton: Identifiable {
        let id: String
        let view: AnyView
    }

    private var actionButtons: [ActionButton] {
        func make(_ title: String, prominent: Bool = false, action: @escaping () -> Void) -> ActionButton {
            let button = Button(action: action) { Text(title).frame(maxWidth: .infinity, minHeight: 44) }
            return ActionButton(id: title, view: prominent
                ? AnyView(button.buttonStyle(.borderedProminent).tint(Color(uiColor: .simpleAccent)))
                : AnyView(button.buttonStyle(.bordered)))
        }
        switch flow.step {
        case .consent:
            return [make("Download", prominent: true) { flow.download() }]
        case .downloading, .translating:
            return [make("Cancel") { flow.cancel(); onDone() }]
        case .result(let translated):
            var list: [ActionButton] = []
            if let onReplace {
                list.append(make("Replace", prominent: true) { onReplace(translated); onDone() })
            }
            list.append(make(copied ? "Copied" : "Copy", prominent: onReplace == nil) {
                UIPasteboard.general.string = translated
                copied = true
            })
            return list
        case .failed:
            return [make("Try Again", prominent: true) { flow.start() }]
        case .idle, .chooseLanguage:
            return []
        }
    }
}

/// Translation's mark: two overlapping yellow circles, flat. Decorative; the title next to it
/// says what the screen does.
struct TranslationMark: View {
    var side: CGFloat = 16

    var body: some View {
        ZStack(alignment: .leading) {
            Circle().fill(Color.yellow.opacity(0.65)).frame(width: side, height: side)
            Circle().fill(Color.yellow).frame(width: side, height: side).offset(x: side / 2)
        }
        .frame(width: side * 1.5, height: side, alignment: .leading)
        .accessibilityHidden(true)
    }
}

/// Downloaded language pairs, their size, and removing them; plus the licence notices.
struct LanguagesView: View {
    let translator: SimpleTranslator
    @State private var installed: [(pair: String, bytes: Int64)] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                if installed.isEmpty {
                    Text("No languages downloaded yet.")
                }
                ForEach(installed, id: \.pair) { item in
                    LabeledContent(SimpleTranslator.describe(pair: item.pair),
                                   value: ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file))
                }
                .onDelete { offsets in
                    for index in offsets { translator.remove(installed[index].pair) }
                    reload()
                }
                // A row, not a footer: iOS draws footers grey, which failed the contrast audit.
                Text("Translation runs on this device. A language pair downloads from Mozilla the first time you need it here. Swipe to remove one.")
                    .font(.footnote)
            }
            Section {
                NavigationLink("Open-Source Licences") { LicencesView() }
            }
        }
        .navigationTitle("Languages")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { BarButton(title: "Done") { dismiss() } }
        .onAppear(perform: reload)
    }

    private func reload() { installed = translator.installed() }
}

/// The full licence notices that must travel with the app, one block per paragraph: a single
/// Text of ~1,000 lines is slow for VoiceOver, which reads it as one element.
struct LicencesView: View {
    /// Hard line breaks inside a paragraph are joined, so the text reflows at any text size; lines
    /// that start a list item or are indented keep their break.
    private static let paragraphs: [String] = SimpleLicences.text
        .components(separatedBy: "\n\n")
        .map { $0.trimmingCharacters(in: .newlines) }
        .filter { !$0.isEmpty }
        .map(reflowed)

    nonisolated static func reflowed(_ paragraph: String) -> String {
        var result = ""
        var breakNext = false
        for line in paragraph.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            // "=====" and "-----" rulers frame headings; drop them and keep the heading on its own line.
            if trimmed.count >= 3, Set(trimmed).isSubset(of: ["=", "-"]) { breakNext = true; continue }
            let startsItem = line.hasPrefix(" ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("- ")
                || trimmed.range(of: #"^(\d+\.)+\s"#, options: .regularExpression) != nil
            if result.isEmpty { result = trimmed }
            else if breakNext || startsItem || trimmed.isEmpty { result += "\n" + trimmed }
            else { result += " " + trimmed }
            breakNext = false
        }
        return result
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(Array(Self.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph)
                        .font(.footnote)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
        }
        .navigationTitle("Licences")
        .navigationBarTitleDisplayMode(.inline)
    }
}

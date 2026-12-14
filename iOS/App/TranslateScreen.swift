import SwiftUI
import UIKit
import SimpleCore
import SimpleTranslate

/// The Translate tab, in the manner of Apple's Translate: a language bar with a swap button, the
/// recent directions one tap away (Spanish → English, English → Spanish), a text card and a result
/// card. Translation runs on this iPhone; a missing language asks before it downloads.
struct TranslateScreen: View {
    private let translator = SimpleTranslator.app
    /// "" means Detect Language.
    @AppStorage("translateFrom", store: SimpleTranslator.sharedDefaults()) private var fromCode = ""
    @AppStorage(SimpleTranslator.targetKey, store: SimpleTranslator.sharedDefaults()) private var toCode = ""
    @State private var text = ""
    @State private var flow: TranslationFlow?
    @State private var showsLanguages = false
    @State private var copied = false
    @FocusState private var editing: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    private var from: String? { fromCode.isEmpty ? nil : fromCode }
    private var to: String { toCode.isEmpty ? translator.defaultTarget(for: from) : toCode }
    /// The running translation's languages when there is one (the flow may have moved the target
    /// off the detected source), else the chosen ones.
    private var shownFrom: String? { flow?.source ?? from }
    private var shownTo: String { flow?.target ?? to }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    LanguageBar(
                        from: shownFrom, to: shownTo,
                        fromChoices: TranslationFlow.sortedSourceChoices, toChoices: TranslationFlow.sortedTargetChoices,
                        allowsDetect: true,
                        recent: translator.recentPairs.flatMap { [$0.from, $0.to] },
                        onFrom: { fromCode = $0 ?? ""; if fromCode == to { toCode = translator.defaultTarget(for: $0) }; retranslate() },
                        onTo: { toCode = $0; retranslate() },
                        onSwap: swap
                    )
                    .disabled(flow?.isWorking == true)
                    recentPairs
                    inputCard
                    if let flow, flow.step != .idle { resultCard(flow) }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Translate")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Languages", systemImage: "arrow.down.circle") { showsLanguages = true }
                        .accessibilityLabel("Downloaded languages")
                        .disabled(flow?.isWorking == true)
                }
            }
            .sheet(isPresented: $showsLanguages) {
                NavigationStack { LanguagesView(translator: translator) }
            }
            .onChange(of: flow?.step) { old, step in
                copied = false
                if let flow, let step { TranslationAnnouncer.announce(step, after: old ?? .idle, flow: flow) }
            }
        }
    }

    // MARK: Recent directions

    @ViewBuilder private var recentPairs: some View {
        let pairs = translator.recentPairs.filter { !($0.from == shownFrom && $0.to == shownTo) }
        if !pairs.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(pairs) { pair in
                        Button {
                            fromCode = pair.from; toCode = pair.to
                            retranslate()
                        } label: {
                            Text("\(TranslationFlow.name(pair.from)) → \(TranslationFlow.name(pair.to))")
                                .font(.callout)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .background(Color(uiColor: .secondarySystemGroupedBackground), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Translates in this direction")
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    // MARK: Text

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The language bar just above already names it; at accessibility sizes the space goes to the text.
            if !typeSize.isAccessibilitySize {
                Text(shownFrom.map(TranslationFlow.name) ?? "Detect Language")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Color(uiColor: .simpleAccentText))
            }
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Enter text").font(.title3).foregroundStyle(.secondary)
                        .padding(.top, 8).padding(.leading, 4)
                        .accessibilityHidden(true)
                }
                TextEditor(text: $text)
                    .font(.title3)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: typeSize.isAccessibilitySize ? 200 : 120)
                    .focused($editing)
                    .accessibilityLabel("Text to translate")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { inputButtons }
                VStack(alignment: .leading, spacing: 8) { inputButtons }
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: SimpleRadius.sheet))
    }

    @ViewBuilder private var inputButtons: some View {
        Button("Paste", systemImage: "doc.on.clipboard") {
            if let pasted = UIPasteboard.general.string { text = pasted; translate() }
        }
        .buttonStyle(.bordered).tint(.primary)
        if !text.isEmpty {
            Button("Clear", systemImage: "xmark") { text = ""; flow?.cancel(); flow = nil }
                .buttonStyle(.bordered).tint(.primary)
        }
        Spacer(minLength: 0)
        // Shown only when it can act: a disabled filled button is too faint to read (and the audit says so).
        if flow?.isWorking == true {
            ProgressView().accessibilityLabel("Translating")
        } else if text.contains(where: \.isLetter) {
            Button("Translate") { translate() }
                .buttonStyle(.borderedProminent)
                .tint(Color(uiColor: .simpleAccent))
        }
    }

    // MARK: Result

    private func resultCard(_ flow: TranslationFlow) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TranslationStepView(flow: flow, showsOriginal: false)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { resultButtons(flow) }
                VStack(alignment: .leading, spacing: 8) { resultButtons(flow) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: SimpleRadius.sheet))
    }

    @ViewBuilder private func resultButtons(_ flow: TranslationFlow) -> some View {
        switch flow.step {
        case .consent:
            Button("Download") { flow.download() }
                .buttonStyle(.borderedProminent).tint(Color(uiColor: .simpleAccent))
            Button("Not Now") { flow.cancel(); self.flow = nil }
                .buttonStyle(.bordered).tint(.primary)
        case .downloading, .translating:
            Button("Stop") { flow.cancel() }
                .buttonStyle(.bordered).tint(.primary)
        case .result(let translated):
            Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                UIPasteboard.general.string = translated
                copied = true
            }
            .buttonStyle(.bordered).tint(.primary)
            ShareLink(item: translated) { Label("Share", systemImage: "square.and.arrow.up") }
                .buttonStyle(.bordered).tint(.primary)
            Button("Translate Back", systemImage: "arrow.left.arrow.right", action: swap)
                .buttonStyle(.bordered).tint(.primary)
        case .failed:
            Button("Try Again") { flow.start() }
                .buttonStyle(.borderedProminent).tint(Color(uiColor: .simpleAccent))
        case .idle, .chooseLanguage:
            EmptyView()
        }
    }

    // MARK: Actions

    private func translate() {
        guard text.contains(where: \.isLetter) else { return }
        editing = false
        flow?.cancel()
        let next = TranslationFlow(original: text, translator: translator, device: "this iPhone", from: from, to: to)
        flow = next
        // The flow moves the target off the source ("Spanish → Spanish"); keep the choice in step.
        if next.target != to { toCode = next.target }
        next.start()
    }

    /// After a language change, translate again if there is something on screen.
    private func retranslate() {
        if flow != nil { translate() }
    }

    /// Trades the languages. With a translation on screen it becomes the text, so the swap
    /// translates it back, as Apple's Translate does.
    private func swap() {
        guard let source = shownFrom else { return }
        let target = shownTo
        if case .result(let translated)? = flow?.step { text = translated }
        toCode = source
        fromCode = target
        retranslate()
    }
}

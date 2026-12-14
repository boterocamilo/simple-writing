import AppKit
import SwiftUI
import SimpleCore
import SimpleTranslate

/// Translate, in the manner of Apple's Translate on the Mac: the language bar with a swap button on
/// top, the text on the left and its translation on the right, recent directions one click away.
/// Runs on this Mac; a missing language asks before it downloads.
struct MacTranslateView: View {
    private let translator = SimpleTranslator.shared
    /// "" means Detect Language.
    @AppStorage("translateFrom") private var fromCode = ""
    @AppStorage(SimpleTranslator.targetKey) private var toCode = ""
    @State private var text = ""
    @State private var flow: TranslationFlow?
    @State private var copied = false

    private var from: String? { fromCode.isEmpty ? nil : fromCode }
    private var to: String { toCode.isEmpty ? translator.defaultTarget(for: from) : toCode }
    /// What the screen shows: the running translation's languages when there is one (the flow may
    /// have moved the target off the detected source), else the chosen ones.
    private var shownFrom: String? { flow?.source ?? from }
    private var shownTo: String { flow?.target ?? to }

    var body: some View {
        VStack(spacing: 16) {
            MacLanguageBar(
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
            HStack(alignment: .top, spacing: 16) {
                sourcePane
                resultPane
            }
        }
        .padding(24)
        .navigationTitle("Translate")
        .onChange(of: flow?.step) { copied = false }
    }

    // MARK: Panes

    private var sourcePane: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(shownFrom.map(TranslationFlow.name) ?? "Detect Language")
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color(nsColor: .simpleAccentText))
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Enter text").font(.title3).foregroundStyle(.secondary)
                        .padding(.top, 4).padding(.leading, 8)
                        .accessibilityHidden(true)
                }
                TextEditor(text: $text)
                    .font(.title3)
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel("Text to translate")
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: 8) {
                Button("Paste", systemImage: "doc.on.clipboard") {
                    if let pasted = NSPasteboard.general.string(forType: .string) { text = pasted; translate() }
                }
                if !text.isEmpty {
                    Button("Clear", systemImage: "xmark") { text = ""; flow?.cancel(); flow = nil }
                }
                Spacer()
                Button("Translate") { translate() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .tint(Color(nsColor: .simpleAccent))
                    .disabled(!text.contains(where: \.isLetter) || flow?.isWorking == true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.fill.quaternary, in: .rect(cornerRadius: SimpleRadius.card))
    }

    private var resultPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(TranslationFlow.name(shownTo))
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color(nsColor: .simpleAccentText))
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let flow {
                        MacTranslationSteps(flow: flow)
                    } else {
                        Text("Translation").font(.title3).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: 8) {
                if let flow { resultButtons(flow) }
                Spacer()
            }
            .frame(minHeight: 28)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.fill.quaternary, in: .rect(cornerRadius: SimpleRadius.card))
    }

    @ViewBuilder private func resultButtons(_ flow: TranslationFlow) -> some View {
        switch flow.step {
        case .consent:
            Button("Download") { flow.download() }
                .buttonStyle(.borderedProminent).tint(Color(nsColor: .simpleAccent))
            Button("Not Now") { flow.cancel(); self.flow = nil }
        case .downloading, .translating:
            Button("Stop") { flow.cancel() }
        case .result(let translated):
            Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(translated, forType: .string)
                copied = true
            }
            Button("Translate Back", systemImage: "arrow.left.arrow.right", action: swap)
        case .failed:
            Button("Try Again") { flow.start() }
                .buttonStyle(.borderedProminent).tint(Color(nsColor: .simpleAccent))
        case .idle, .chooseLanguage:
            EmptyView()
        }
    }

    // MARK: Recent directions

    @ViewBuilder private var recentPairs: some View {
        let pairs = translator.recentPairs.filter { !($0.from == shownFrom && $0.to == shownTo) }
        if !pairs.isEmpty {
            HStack(spacing: 8) {
                ForEach(pairs) { pair in
                    Button("\(TranslationFlow.name(pair.from)) → \(TranslationFlow.name(pair.to))") {
                        fromCode = pair.from; toCode = pair.to
                        retranslate()
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                }
            }
        }
    }

    // MARK: Actions

    private func translate() {
        guard text.contains(where: \.isLetter) else { return }
        flow?.cancel()
        let next = TranslationFlow(original: text, translator: translator, device: "this Mac", from: from, to: to)
        flow = next
        // The flow moves the target off the source ("Spanish → Spanish"); keep the choice in step.
        if next.target != to { toCode = next.target }
        next.start()
    }

    private func retranslate() {
        if flow != nil { translate() }
    }

    /// Trades the languages; a translation on screen becomes the text, so it is translated back.
    private func swap() {
        guard let source = shownFrom else { return }
        let target = shownTo
        if case .result(let translated)? = flow?.step { text = translated }
        toCode = source
        fromCode = target
        retranslate()
    }
}

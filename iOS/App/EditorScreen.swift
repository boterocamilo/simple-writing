import SwiftUI
import UIKit
import SimpleCore
import SimpleTranslate

struct EditorScreen: View {
    @Bindable var model: EditorModel
    @State private var showsAllSuggestions = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HighlightingTextView(text: $model.text, selection: $model.selection, suggestions: model.suggestions)
            .ignoresSafeArea(.container, edges: .bottom)
            .safeAreaInset(edge: .bottom, spacing: 0) { suggestionStrip }
            .navigationTitle("Document")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Score \(model.analysis.readability)", systemImage: "list.bullet.rectangle") { showsAllSuggestions = true }
                        .labelStyle(.titleAndIcon)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Picker("Tone", selection: $model.tone) {
                            ForEach(WritingTone.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    } label: {
                        Label(model.tone.rawValue, systemImage: "theatermasks")
                    }
                    Button { model.startTranslation() } label: {
                        Label("Translate", systemImage: "character.bubble")
                    }
                    .accessibilityHint(model.selection.length > 0 ? "Translates the selected text" : "Translates the whole document")
                    Button { model.startRewrite() } label: {
                        if model.isRewriting { ProgressView() } else { Label("Rewrite", systemImage: "sparkles") }
                    }
                    .disabled(model.isRewriting)
                    Menu {
                        Button("Copy All", systemImage: "doc.on.doc") { UIPasteboard.general.string = model.text }
                        ShareLink(item: model.text)
                        Button("New Document", systemImage: "trash", role: .destructive) { model.clear() }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
            }
            .sheet(item: $model.rewrite) { rewrite in
                RewriteSheet(rewrite: rewrite, accept: { model.accept(rewrite) }, retry: { model.rewrite = nil; model.startRewrite() })
            }
            .sheet(item: $model.translation) { flow in
                TranslateView(flow: flow, translator: .app,
                              onReplace: { model.acceptTranslation($0, of: flow.original) },
                              onDone: { model.translation = nil })
                    .interactiveDismissDisabled(flow.isWorking)
            }
            .sheet(isPresented: $showsAllSuggestions) {
                SuggestionListSheet(model: model)
            }
            .alert("Simple", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
                Button("OK") { model.message = nil }
            } message: {
                Text(model.message ?? "")
            }
    }

    private var suggestionStrip: some View {
        VStack(spacing: 0) {
            Divider()
            if model.suggestions.isEmpty {
                Label(model.text.contains(where: \.isLetter) ? "Looks good. No suggestions." : "Start writing to get suggestions.", systemImage: "checkmark.seal")
                    .font(.callout)
                    .frame(maxWidth: .infinity, minHeight: 64)
            } else if typeSize.isAccessibilitySize {
                // At the largest text sizes a card would cover the document: offer the list instead.
                Button { showsAllSuggestions = true } label: {
                    Text(SuggestionListSheet.count(model.suggestions.count))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.primary)
                .padding(16)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(model.suggestions, id: \.id) { suggestion in
                            SuggestionCard(suggestion: suggestion, apply: { model.apply(suggestion) }, ignore: { model.ignore(suggestion) })
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
                .scrollIndicators(.hidden)
                // The iOS 26+ edge blur would cover the cards in this short strip.
                .scrollEdgeEffectHidden(true, for: .all)
            }
        }
        .background(.bar)
    }
}

struct SuggestionCard: View {
    let suggestion: WritingSuggestion
    let apply: () -> Void
    let ignore: () -> Void
    /// Grows with the text size; at accessibility sizes the card takes the strip's whole width.
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 260
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // The job colour lives in the bar; text stays full contrast (the audit failed red caption text).
            Capsule().fill(Color(suggestion.job.color)).frame(width: 4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(suggestion.job.rawValue).font(.footnote.weight(.semibold))
                if let replacement = suggestion.replacement {
                    (Text(suggestion.original).strikethrough() + Text("  →  ") + Text(replacement).bold())
                        .font(.callout).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                } else {
                    Text(suggestion.title).font(.callout.weight(.semibold)).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                }
                Text(suggestion.explanation).font(.footnote).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { buttons }
                    VStack(alignment: .leading, spacing: 8) { buttons }
                }
            }
        }
        .padding(12)
        // The colour bar would otherwise grow to fill all the height it is offered.
        .fixedSize(horizontal: false, vertical: true)
        .containerRelativeFrame(.horizontal) { available, _ in
            typeSize.isAccessibilitySize ? available - 32 : min(width, available - 32)
        }
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: SimpleRadius.card))
    }

    @ViewBuilder private var buttons: some View {
        if suggestion.replacement != nil {
            Button("Accept", action: apply)
                .buttonStyle(.borderedProminent)
                .tint(Color(uiColor: .simpleAccent))   // the fill shade: white text on it is 5.3:1
        }
        Button("Ignore", action: ignore)
            .buttonStyle(.bordered)
            .tint(.primary)
    }
}

struct SuggestionListSheet: View {
    let model: EditorModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Writing score", value: "\(model.analysis.readability)")
                    LabeledContent("Words", value: "\(model.analysis.words)")
                    LabeledContent("Tone", value: model.analysis.tone)
                }
                Section {
                    ForEach(model.suggestions, id: \.id) { suggestion in
                        SuggestionCard(suggestion: suggestion, apply: { model.apply(suggestion) }, ignore: { model.ignore(suggestion) })
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    }
                } header: {
                    Text(Self.count(model.suggestions.count))
                }
                // Prominent headers are full contrast; the default grey failed the audit.
                .headerProminence(.increased)
            }
            .navigationTitle("Suggestions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { BarButton(title: "Done") { dismiss() } }
        }
        // Full height: at half height the last card is cut off at the sheet's edge.
        .presentationDetents([.large])
    }

    /// "1 suggestion", "3 suggestions".
    static func count(_ n: Int) -> String { n == 1 ? "1 suggestion" : "\(n) suggestions" }
}


struct RewriteSheet: View {
    let rewrite: EditorModel.Rewrite
    let accept: () -> Void
    let retry: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("\(rewrite.tone.rawValue) rewrite").font(.headline)
                    Text(rewrite.rewritten).textSelection(.enabled)
                    Divider()
                    Text("Original").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                    Text(rewrite.original).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle("Rewrite")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Reject") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Accept", action: accept) }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = rewrite.rewritten }
                    Spacer()
                    Button("Try Again", systemImage: "arrow.clockwise", action: retry)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// UITextView with coloured underlines under each suggestion. SwiftUI's TextEditor can't underline ranges.
struct HighlightingTextView: UIViewRepresentable {
    @Binding var text: String
    /// The selection, so Translate can take just the selected words.
    @Binding var selection: NSRange
    let suggestions: [WritingSuggestion]

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textColor = .label
        view.backgroundColor = .systemBackground
        view.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        view.alwaysBounceVertical = true
        view.keyboardDismissMode = .interactive
        // Simple does its own checking; the system's red dots would double up.
        view.spellCheckingType = .no
        view.autocorrectionType = .no
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if view.text != text {
            let selection = view.selectedRange
            view.text = text
            let length = (text as NSString).length
            view.selectedRange = NSRange(location: min(selection.location, length), length: 0)
        }
        // Changing attributes while the user is composing (e.g. Japanese input) would cancel the composition.
        guard view.markedTextRange == nil else { return }
        let storage = view.textStorage
        let all = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.removeAttribute(.underlineStyle, range: all)
        storage.removeAttribute(.underlineColor, range: all)
        storage.addAttribute(.foregroundColor, value: UIColor.label, range: all)
        for suggestion in suggestions where NSMaxRange(suggestion.range) <= all.length {
            storage.addAttributes([.underlineStyle: NSUnderlineStyle.thick.rawValue, .underlineColor: suggestion.job.color], range: suggestion.range)
        }
        storage.endEditing()
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: HighlightingTextView
        init(parent: HighlightingTextView) { self.parent = parent }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            parent.selection = textView.selectedRange
        }
    }
}

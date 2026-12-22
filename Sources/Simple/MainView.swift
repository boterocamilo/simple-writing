import AppKit
import Observation
import SwiftUI
import SimpleCore
import SimpleTranslate

/// What the window shows about the rest of the app: Everywhere mode and how to switch it.
@MainActor @Observable
final class AppStatus {
    var everywhereOn = false
    var everywhereMessage = ""
    @ObservationIgnored var toggleEverywhere: () -> Void = {}
    @ObservationIgnored var openSettings: () -> Void = {}
}

enum SidebarItem: String, Hashable, CaseIterable {
    case write, translate
}

/// Simple's window in the manner of Apple's own Mac apps: a sidebar (Write, Translate), the
/// document in the middle, and the suggestions in an inspector on the right.
struct MainView: View {
    @Bindable var model: MacEditorModel
    let status: AppStatus
    @State private var selection: SidebarItem?

    @State private var columns: NavigationSplitViewVisibility

    /// `sidebarHidden` starts with the sidebar closed, as View › Toggle Sidebar leaves it (the screenshot test
    /// uses it: an off-screen render can't draw the sidebar list).
    init(model: MacEditorModel, status: AppStatus, initial: SidebarItem = .write, sidebarHidden: Bool = false) {
        _columns = State(initialValue: sidebarHidden ? .detailOnly : .automatic)
        self.model = model
        self.status = status
        _selection = State(initialValue: initial)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar(selection: $selection, model: model, status: status)
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            switch selection ?? .write {
            case .write: WriteView(model: model)
            case .translate: MacTranslateView()
            }
        }
        .frame(minWidth: 860, minHeight: 560)
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @Binding var selection: SidebarItem?
    let model: MacEditorModel
    let status: AppStatus

    var body: some View {
        List(selection: $selection) {
            Section {
                Label { Text("Write") } icon: {
                    Image(systemName: "square.and.pencil").foregroundStyle(Color(nsColor: .simpleAccentText)).accessibilityHidden(true)
                }
                .tag(SidebarItem.write)
                Label { Text("Translate") } icon: {
                    Image(systemName: "character.bubble").foregroundStyle(Color(nsColor: .systemYellow)).accessibilityHidden(true)
                }
                .tag(SidebarItem.translate)
            }
            #if !SIMPLE_APP_STORE
            if !AppEdition.storeLayout {
            Section("Everywhere") {
                Toggle(isOn: Binding(get: { status.everywhereOn }, set: { _ in status.toggleEverywhere() })) {
                    Label { Text("Other Apps") } icon: {
                        Image(systemName: "rectangle.on.rectangle").foregroundStyle(Color(nsColor: .systemBlue)).accessibilityHidden(true)
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                if !status.everywhereMessage.isEmpty {
                    Text(status.everywhereMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            }
            #endif
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Label { Text(model.checkerStatus).fixedSize(horizontal: false, vertical: true) } icon: {
                    PrivacyMark()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                Button("Settings…", systemImage: "gearshape") { status.openSettings() }
                    .buttonStyle(.borderless)
                    .font(.callout)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
    }
}

// MARK: - Write

private struct WriteView: View {
    @Bindable var model: MacEditorModel
    @State private var showsInspector = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if let notice = model.notice {
                NoticeBar(text: notice) { model.notice = nil }
            } else if let languageNotice = model.languageNotice {
                NoticeBar(text: languageNotice, close: nil)
            }
            EditorTextView(text: $model.text, selection: $model.selection, suggestions: model.suggestions, current: model.current, steps: model.steps)
        }
        .onAppear { model.isShown = true }
        .onDisappear { model.isShown = false }
        .onChange(of: model.steps) { if model.current != nil { showsInspector = true } }
        .navigationTitle("Document")
        .navigationSubtitle("\(model.analysis.words) words")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                languageMenu
                Button { model.startTranslation() } label: {
                    Label("Translate", systemImage: "character.bubble")
                }
                .help("Translate the selection, or the whole document, on this Mac")
                Menu {
                    ForEach(WritingTone.allCases, id: \.self) { tone in
                        Button(tone.rawValue) { model.startRewrite(tone) }
                    }
                } label: {
                    if model.rewritingTone != nil {
                        if reduceMotion { Text("Rewriting…") } else { ProgressView().controlSize(.small).accessibilityLabel("Rewriting") }
                    } else {
                        Label("Rewrite", systemImage: "sparkles")
                    }
                }
                .help("Rewrite the selection, or the whole document, in another tone")
                Button { showsInspector.toggle() } label: {
                    Label("Suggestions", systemImage: "sidebar.trailing")
                }
                .help(showsInspector ? "Hide suggestions" : "Show suggestions")
            }
            ToolbarItem(placement: .navigation) {
                Button { model.newDocument() } label: { Label("New Document", systemImage: "square.and.pencil") }
                    .help("Start an empty document")
            }
        }
        .inspector(isPresented: $showsInspector) {
            SuggestionsInspector(model: model)
                .inspectorColumnWidth(min: 280, ideal: 320, max: 420)
        }
        .sheet(item: $model.rewrite) { rewrite in
            RewriteSheet(rewrite: rewrite, accept: { model.accept(rewrite) }, retry: { model.retry(rewrite) }, dismiss: { model.rewrite = nil })
        }
        .sheet(item: $model.translation) { translation in
            TranslateSheet(translation: translation,
                           replace: { model.acceptTranslation($0, for: translation) },
                           dismiss: { translation.flow.cancel(); model.translation = nil })
        }
    }

    /// Language ▾: the document's language, the others it can be checked in, Detect Automatically.
    private var languageMenu: some View {
        let _ = model.languageRevision
        let language = model.language
        return Menu {
            ForEach(language.choices, id: \.self) { code in
                Button { model.chooseLanguage(code) } label: {
                    if code == language.current {
                        Label(LanguageHysteresis.displayName(of: code) ?? code, systemImage: "checkmark")
                    } else {
                        Text(LanguageHysteresis.displayName(of: code) ?? code)
                    }
                }
            }
            if language.isPinned {
                Divider()
                Button("Detect Automatically") { model.chooseLanguage(nil) }
            }
        } label: {
            Label(language.label, systemImage: "globe")
                .labelStyle(.titleAndIcon)
        }
        .help("The language Simple checks this document in")
    }
}

/// A slim yellow-tinted bar for one message, with a close button.
private struct NoticeBar: View {
    let text: String
    /// nil: the bar stays until its cause goes away (a language this Mac can't check).
    let close: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle").accessibilityHidden(true)
            Text(text).font(.callout)
            Spacer()
            if let close {
                CloseButton(label: "Dismiss", action: close)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(nsColor: .systemYellow).opacity(0.18))
    }
}

// MARK: - Suggestions inspector

private struct SuggestionsInspector: View {
    let model: MacEditorModel

    var body: some View {
        ScrollViewReader { proxy in
            list.onChange(of: model.steps) {
                if let id = model.current?.id { proxy.scrollTo(id) }
            }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScoreCard(analysis: model.analysis, count: model.suggestions.count,
                          language: { _ = model.languageRevision; return model.language.label }(),
                          fixable: model.suggestions.filter { $0.replacement != nil }.count,
                          acceptAll: model.applyAll)
                if model.suggestions.isEmpty {
                    VStack(spacing: 8) {
                        KindShapes()
                        Text(model.text.contains(where: \.isLetter) ? "Looks good" : "Start writing").font(.headline)
                        Text(model.text.contains(where: \.isLetter) ? "No suggestions for this document." : "Suggestions appear here as you type.")
                            .font(.callout)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 24)
                } else {
                    ForEach(model.suggestions, id: \.id) { suggestion in
                        MacSuggestionCard(suggestion: suggestion, isCurrent: suggestion.id == model.current?.id,
                                          apply: { model.apply(suggestion) },
                                          ignore: { model.ignore(suggestion) },
                                          learn: { model.learn(suggestion) })
                    }
                }
            }
            .padding(16)
        }
    }
}

private struct ScoreCard: View {
    let analysis: WritingAnalysis
    let count: Int
    let language: String
    /// How many suggestions have a fix "Accept All" can put in.
    let fixable: Int
    let acceptAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            summary
            if fixable > 1 {
                Button("Accept All \(fixable)", action: acceptAll)
                    .buttonStyle(FilledButtonStyle(color: .simpleAccent))
                    .help("Put every suggested fix into your text")
                    .accessibilityLabel("Accept all \(fixable) fixes")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: SimpleRadius.card))
    }

    private var summary: some View {
        HStack(spacing: 16) {
            Gauge(value: Double(analysis.readability), in: 0...100) {
                Text("Score")
            } currentValueLabel: {
                Text("\(analysis.readability)").font(.title3.weight(.semibold))
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(scoreColor)
            .accessibilityLabel("Writing score \(analysis.readability) out of 100")
            VStack(alignment: .leading, spacing: 4) {
                Text("Writing score").font(.headline)
                Text("\(count == 1 ? "1 suggestion" : "\(count) suggestions") · \(analysis.tone)").font(.callout)
                Text(language).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var scoreColor: Color {
        analysis.readability >= 80 ? Color(nsColor: .systemGreen) : analysis.readability >= 60 ? Color(nsColor: .systemOrange) : Color(nsColor: .systemRed)
    }
}

/// One suggestion, laid out like the card over other apps: its job as a chip, what it is, the change as before → after,
/// why, then Ignore, Add to Dictionary and Accept on a button in the job's colour.
private struct MacSuggestionCard: View {
    let suggestion: WritingSuggestion
    /// The keyboard is on it.
    let isCurrent: Bool
    let apply: () -> Void
    let ignore: () -> Void
    let learn: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            JobChip(job: suggestion.job)
            Text(suggestion.displayTitle).font(.headline)
            SwapLine(suggestion: suggestion, font: .body)
            if let explanation = suggestion.displayExplanation {
                Text(explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                Button("Ignore", action: ignore)
                if suggestion.isSpelling {
                    Button("Add to Dictionary", action: learn).fixedSize()
                }
                Spacer(minLength: 0)
                AcceptButton(suggestion: suggestion, action: apply)
            }
            .buttonStyle(.borderless)
            .font(.callout)
            .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: SimpleRadius.card))
        .overlay {
            if isCurrent { RoundedRectangle(cornerRadius: SimpleRadius.card).strokeBorder(Color(nsColor: suggestion.job.color), lineWidth: 2) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

typealias Job = WritingSuggestion.Job

extension WritingSuggestion.Job {
    init(_ suggestion: WritingSuggestion) { self = suggestion.job }
    var title: String { rawValue }
    var swiftUIColor: Color { Color(nsColor: color) }
}

/// Red circle, blue square or green triangle.
struct KindMark: View {
    let job: Job
    var side: CGFloat = 12

    var body: some View {
        Group {
            switch job {
            case .spelling: Circle().fill(job.swiftUIColor)
            case .grammar: Rectangle().fill(job.swiftUIColor)
            case .style: TriangleShape().fill(job.swiftUIColor)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

/// The three shapes side by side: Simple's mark.
struct KindShapes: View {
    var side: CGFloat = 16

    var body: some View {
        HStack(spacing: 8) {
            KindMark(job: .spelling, side: side)
            KindMark(job: .grammar, side: side)
            KindMark(job: .style, side: side)
        }
        .accessibilityHidden(true)
    }
}

struct TriangleShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Privacy's teal half-disc.
struct PrivacyMark: View {
    var side: CGFloat = 10

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.5)
            .fill(Color(nsColor: .systemTeal))
            .rotationEffect(.degrees(180))
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}

/// Translation's two overlapping yellow circles.
struct TranslationMarkView: View {
    var side: CGFloat = 14

    var body: some View {
        ZStack(alignment: .leading) {
            Circle().fill(Color(nsColor: .systemYellow).opacity(0.65)).frame(width: side, height: side)
            Circle().fill(Color(nsColor: .systemYellow)).frame(width: side, height: side).offset(x: side / 2)
        }
        .frame(width: side * 1.5, height: side, alignment: .leading)
        .accessibilityHidden(true)
    }
}

// MARK: - Editor

/// Draws each suggestion's underline below its words, the same wave, line or dots as over other apps.
final class MarkingLayoutManager: NSLayoutManager {
    private var marks: [(range: NSRange, job: Job)] = []
    /// The words the keyboard is on, tinted.
    private var current: (range: NSRange, job: Job)?

    func show(_ marks: [(range: NSRange, job: Job)], current: (range: NSRange, job: Job)? = nil) {
        guard !marks.elementsEqual(self.marks, by: { $0.range == $1.range && $0.job == $1.job })
                || current?.range != self.current?.range || current?.job != self.current?.job else { return }
        self.marks = marks
        self.current = current
        invalidateDisplay(forCharacterRange: NSRange(location: 0, length: textStorage?.length ?? 0))
    }

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let current, let container = textContainers.first, let length = textStorage?.length, NSMaxRange(current.range) <= length else { return }
        let glyphs = glyphRange(forCharacterRange: current.range, actualCharacterRange: nil)
        guard NSIntersectionRange(glyphs, glyphsToShow).length > 0 else { return }
        current.job.color.withAlphaComponent(Job.tintOpacity(dark: true)).setFill()
        enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
            rect.offsetBy(dx: origin.x, dy: origin.y).fill(using: .sourceOver)
        }
    }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let container = textContainers.first, let length = textStorage?.length else { return }
        for mark in marks where NSMaxRange(mark.range) <= length {
            let glyphs = glyphRange(forCharacterRange: mark.range, actualCharacterRange: nil)
            guard NSIntersectionRange(glyphs, glyphsToShow).length > 0 else { continue }
            enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                JobUnderline.draw(mark.job, from: rect.minX + origin.x, to: rect.maxX + origin.x, y: rect.maxY + origin.y - 2)
            }
        }
    }
}

/// The document editor: an NSTextView with each suggestion underlined in its job's colour and pattern.
struct EditorTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var selection: NSRange
    let suggestions: [WritingSuggestion]
    /// The suggestion the keyboard is on: tinted, and scrolled to when `steps` changes.
    var current: WritingSuggestion?
    var steps = 0

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.textContainer?.replaceLayoutManager(MarkingLayoutManager())
        view.delegate = context.coordinator
        view.font = .preferredFont(forTextStyle: .title3)
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isContinuousSpellCheckingEnabled = false   // Simple checks; the system's dots would double up
        view.isAutomaticSpellingCorrectionEnabled = false
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 24, height: 24)
        view.setAccessibilityLabel("Document")
        view.string = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.string != text {
            Self.replaceChanged(in: view, with: text)
        }
        guard let layout = view.layoutManager as? MarkingLayoutManager, !view.hasMarkedText() else { return }
        layout.show(suggestions.map { ($0.range, $0.job) }, current: current.map { ($0.range, $0.job) })
        if steps != context.coordinator.shownSteps {
            context.coordinator.shownSteps = steps
            if let range = current?.range, NSMaxRange(range) <= (view.string as NSString).length { view.scrollRangeToVisible(range) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    /// Applies a change made outside the view (Accept, Replace, New Document) as an edit of just the
    /// part that differs, through the text view's own editing: it can be undone, and the caret
    /// stays where it was (moved along if the edit was before it). Setting `string` would lose both.
    static func replaceChanged(in view: NSTextView, with new: String) {
        let old = view.string as NSString, updated = new as NSString
        var prefix = 0
        let shortest = min(old.length, updated.length)
        while prefix < shortest, old.character(at: prefix) == updated.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < shortest - prefix,
              old.character(at: old.length - 1 - suffix) == updated.character(at: updated.length - 1 - suffix) { suffix += 1 }
        let range = NSRange(location: prefix, length: old.length - prefix - suffix)
        let replacement = updated.substring(with: NSRange(location: prefix, length: updated.length - prefix - suffix))
        guard view.shouldChangeText(in: range, replacementString: replacement) else {
            view.string = new
            return
        }
        view.replaceCharacters(in: range, with: replacement)
        view.didChangeText()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: EditorTextView
        var shownSteps = 0
        init(parent: EditorTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.selection = view.selectedRange()
        }
    }
}

// MARK: - Sheets

extension View {
    /// A window's one prominent action: the accent capsule the floating cards use, on Return.
    func sheetPrimary() -> some View {
        buttonStyle(FilledButtonStyle(color: .simpleAccent)).keyboardShortcut(.defaultAction)
    }
}

/// Copies `text` and says so.
struct CopyButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
        }
        .onChange(of: text) { copied = false }
    }
}

private struct RewriteSheet: View {
    let rewrite: MacEditorModel.Rewrite
    let accept: () -> Void
    let retry: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                KindMark(job: .style, side: 12)
                Text("\(rewrite.tone.rawValue) rewrite").font(.headline)
            }
            ScrollView {
                Text(rewrite.rewritten).font(.body).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 120, maxHeight: 320)
            HStack {
                CopyButton(text: rewrite.rewritten)
                Button("Try Again", action: retry)
                Spacer()
                Button("Cancel", role: .cancel, action: dismiss).keyboardShortcut(.cancelAction)
                Button("Replace", action: accept).sheetPrimary()
            }
        }
        .padding(24)
        .frame(width: 520)
    }
}

/// The document's translation, with the language bar and Replace.
private struct TranslateSheet: View {
    let translation: MacEditorModel.Translation
    let replace: (String) -> Void
    let dismiss: () -> Void

    private var flow: TranslationFlow { translation.flow }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            MacLanguageBar(from: flow.source, to: flow.target,
                           fromChoices: flow.sourceChoices, toChoices: flow.targetChoices,
                           recent: SimpleTranslator.shared.recentPairs.flatMap { [$0.from, $0.to] },
                           onFrom: { if let code = $0 { flow.setSource(code) } },
                           onTo: { flow.setTarget($0) },
                           onSwap: { flow.swapLanguages() })
                .disabled(flow.isWorking)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    MacTranslationSteps(flow: flow)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 140, maxHeight: 360)
            HStack {
                if case .result(let text) = flow.step {
                    CopyButton(text: text)
                }
                Spacer()
                Button("Cancel", role: .cancel, action: dismiss).keyboardShortcut(.cancelAction)
                primaryButton
            }
        }
        .padding(24)
        .frame(width: 560)
        .task { if flow.step == .idle { flow.start() } }
    }

    @ViewBuilder private var primaryButton: some View {
        switch flow.step {
        case .consent:
            Button("Download") { flow.download() }.sheetPrimary()
        case .result(let text):
            Button("Replace") { replace(text) }.sheetPrimary()
        case .failed:
            Button("Try Again") { flow.start() }.sheetPrimary()
        default:
            EmptyView()
        }
    }
}

// MARK: - Translation pieces

/// From [Spanish ⌄]  ⇄  [English ⌄], with the recent languages first in each menu.
struct MacLanguageBar: View {
    let from: String?
    let to: String
    var fromChoices: [String]
    var toChoices: [String]
    var allowsDetect = false
    var recent: [String] = []
    let onFrom: (String?) -> Void
    let onTo: (String) -> Void
    let onSwap: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            menu(title: from.map(TranslationFlow.name) ?? "Detect Language", label: "Translate from") {
                if allowsDetect {
                    Button("Detect Language") { onFrom(nil) }
                    Divider()
                }
                items(fromChoices, current: from) { onFrom($0) }
            }
            Button(action: onSwap) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.body.weight(.semibold))
                    .frame(width: 32, height: 32)
                    .background(Color(nsColor: .quaternaryLabelColor).opacity(0.5), in: .circle)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color(nsColor: .simpleAccentText))
            .disabled(from == nil)
            .accessibilityLabel("Swap languages")
            .help("Swap languages")
            menu(title: TranslationFlow.name(to), label: "Translate into") {
                items(toChoices, current: to) { onTo($0) }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func menu(title: String, label: String, @ViewBuilder content: () -> some View) -> some View {
        Menu(content: content) {
            Text(title).font(.headline)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel(label)
        .accessibilityValue(title)
    }

    @ViewBuilder
    private func items(_ choices: [String], current: String?, choose: @escaping (String) -> Void) -> some View {
        let recentHere = recent.filter { choices.contains($0) }
        if !recentHere.isEmpty {
            Section("Recent") {
                ForEach(recentHere, id: \.self) { code in item(code, current: current, choose: choose) }
            }
        }
        Section("All Languages") {
            ForEach(choices, id: \.self) { code in item(code, current: current, choose: choose) }
        }
    }

    private func item(_ code: String, current: String?, choose: @escaping (String) -> Void) -> some View {
        Button { choose(code) } label: {
            if code == current { Label(TranslationFlow.name(code), systemImage: "checkmark") } else { Text(TranslationFlow.name(code)) }
        }
    }
}

/// A translation's step: the question before a download, progress, text arriving, the result, a failure.
struct MacTranslationSteps: View {
    let flow: TranslationFlow

    var body: some View {
        switch flow.step {
        case .idle:
            ProgressView().frame(maxWidth: .infinity)
        case .chooseLanguage(let note):
            Text(note).font(.callout)
        case .consent(let pairs):
            header(TranslationFlow.consentTitle(pairs))
            Text(flow.consentText(pairs)).font(.callout)
        case .downloading(let progress):
            header("Downloading \(flow.direction)…")
            ProgressView(value: progress)
                .tint(Color(nsColor: .simpleAccent))
                .accessibilityLabel("Download progress")
        case .translating(let partial):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Translating into \(TranslationFlow.name(flow.target))…").font(.headline)
            }
            Text(partial).font(.title3).foregroundStyle(.secondary)
                .accessibilityLabel("Translation so far")
                .accessibilityValue(partial)
        case .result(let translated):
            Text(translated).font(.title3).textSelection(.enabled)
                .accessibilityLabel("Translation")
                .accessibilityValue(translated)
        case .failed(let message):
            header("Translation")
            Text(message).font(.callout)
        }
    }

    private func header(_ title: String) -> some View {
        HStack(spacing: 8) {
            TranslationMarkView()
            Text(title).font(.headline)
        }
    }
}

/// Which edition's layout to draw. The Mac App Store edition (built with SIMPLE_APP_STORE) has no
/// everywhere mode; the screenshot test sets `storeLayout` to draw that layout from the full build.
enum AppEdition {
    #if SIMPLE_APP_STORE
    static let storeLayout = true
    #else
    nonisolated(unsafe) static var storeLayout = false
    #endif
}

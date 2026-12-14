import AppKit
import SwiftUI
import SimpleTranslate
import SimpleCore

/// The translate card's content, drawn from the flow's current step. SwiftUI observes the flow directly.
struct TranslateCardView: View {
    let flow: TranslationFlow
    /// Nil when there is no text field to replace in: the card then offers Copy only.
    let replace: (() -> Void)?
    let copy: () -> Void
    let close: () -> Void
    let tryAgain: () -> Void

    private var accent: Color { Color(nsColor: .simpleAccent) }

    var body: some View {
        FloatingCard(title: title, width: TranslatePanel.width, onClose: close) {
            TranslationMarkView(side: 12)
        } content: {
            content
        } footer: {
            footer
        }
    }

    private var title: String {
        switch flow.step {
        case .idle, .chooseLanguage: "Translate"
        case .consent(let pairs): TranslationFlow.consentTitle(pairs)
        case .downloading: "Downloading \(flow.direction)…"
        case .translating: "Translating into \(TranslationFlow.name(flow.target))…"
        case .result: flow.direction
        case .failed: "Translation"
        }
    }

    @ViewBuilder private var content: some View {
        switch flow.step {
        case .idle:
            EmptyView()
        case .chooseLanguage(let note):
            Text(note).font(.callout).foregroundStyle(.secondary)
            CardLanguageRow(flow: flow)
            CardQuote(text: flow.original)
        case .consent(let pairs):
            CardLanguageRow(flow: flow)
            Text(flow.consentText(pairs)).font(.callout).foregroundStyle(.secondary)
        case .downloading(let progress):
            ProgressView(value: progress)
                .tint(accent)
                .accessibilityLabel("Download progress")
        case .translating(let partial):
            CardBusyLabel(text: "Translating…")
            CardText(text: partial, secondary: true, label: "Translation so far")
        case .result(let translated):
            CardLanguageRow(flow: flow)
            CardText(text: translated, label: "Translation")
        case .failed(let message):
            Text(message).font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var footer: some View {
        switch flow.step {
        case .idle:
            EmptyView()
        case .chooseLanguage, .downloading, .translating:
            Button("Cancel", action: close)
        case .consent:
            Button("Cancel", action: close)
            Button("Download") { flow.download() }.cardPrimary(accent)
        case .result:
            Button("Close", action: close)
            if let replace {
                Button("Copy", action: copy)
                Button("Replace", action: replace).cardPrimary(accent)
            } else {
                Button("Copy", action: copy).cardPrimary(accent)
            }
        case .failed:
            Button("Close", action: close)
            Button("Try Again", action: tryAgain).cardPrimary(accent)
        }
    }
}

/// From [language ⌄] into [language ⌄]. A code the catalogue can't translate from (Chinese) is shown but
/// disabled, so the menu never claims another language.
struct CardLanguageRow: View {
    let flow: TranslationFlow

    var body: some View {
        HStack(spacing: 8) {
            menu(title: flow.source.map(TranslationFlow.name) ?? "Choose…", label: "Translate from",
                 choices: flow.sourceChoices, current: flow.source) { flow.setSource($0) }
            Image(systemName: "arrow.right")
                .font(.body)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            menu(title: TranslationFlow.name(flow.target), label: "Translate into",
                 choices: flow.targetChoices, current: flow.target) { flow.setTarget($0) }
            Spacer(minLength: 0)
        }
    }

    private func menu(title: String, label: String, choices: [String], current: String?, choose: @escaping (String) -> Void) -> some View {
        Menu {
            ForEach(choices, id: \.self) { code in
                Button { choose(code) } label: {
                    if code == current { Label(TranslationFlow.name(code), systemImage: "checkmark") } else { Text(TranslationFlow.name(code)) }
                }
                .disabled(code.count != 2)
            }
        } label: {
            Text(title).font(.body)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel(label)
        .accessibilityValue(title)
    }
}

/// The translate card, shown next to the text like the rewrite card. It never takes focus, so the
/// other app keeps its cursor and selection; clicking elsewhere or pressing Escape closes it.
///
/// Flow: detect the language, then if a model is missing ask before downloading it (the only network
/// use in Simple), then translate on this Mac showing lines as they arrive, then Replace, Copy or Close.
@MainActor
final class TranslatePanel: FloatingCardPanel {
    static let width: CGFloat = FloatingCardMetrics.width

    private let translator: SimpleTranslator
    private var onAccept: ((String) -> Void)?
    /// The translation on screen; the card only draws its steps.
    private(set) var flow: TranslationFlow?

    enum Step: Equatable {
        case idle, chooseLanguage, consent([String]), downloading, translating, result, failed(String)
    }

    /// The flow's step, coarsened for tests.
    var step: Step {
        switch flow?.step ?? .idle {
        case .idle: .idle
        case .chooseLanguage: .chooseLanguage
        case .consent(let pairs): .consent(pairs)
        case .downloading: .downloading
        case .translating: .translating
        case .result: .result
        case .failed(let message): .failed(message)
        }
    }

    init(translator: SimpleTranslator? = nil) {
        self.translator = translator ?? .shared
        super.init(width: Self.width)
        setAccessibilityLabel("Translate")
    }

    /// `anchor` is the text's on-screen rect in AppKit coordinates. `onAccept` receives the
    /// translation when the user chooses Replace; without it the card offers Copy only.
    func present(original: String, near anchor: NSRect, onAccept: ((String) -> Void)?) {
        close()
        self.anchor = anchor; self.onAccept = onAccept
        let flow = TranslationFlow(original: original, translator: translator, device: "this Mac")
        self.flow = flow
        install(TranslateCardView(flow: flow, replace: onAccept == nil ? nil : { [weak self] in self?.accept() },
                                  copy: { [weak self] in self?.copyResult() }, close: { [weak self] in self?.close() },
                                  tryAgain: { [weak flow] in flow?.start() }))
        flow.start()
        appear()
    }

    override func close() {
        flow?.cancel()
        flow = nil
        onAccept = nil
        super.close()
    }

    private var result: String? {
        if case .result(let text)? = flow?.step { text } else { nil }
    }

    /// Replace: hands the translation to the caller and closes.
    func accept() {
        guard let result else { return }
        let onAccept = onAccept
        close()
        onAccept?(result)
    }

    func copyResult() {
        guard let result else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(result, forType: .string)
        close()
    }
}

/// Translation's mark: two overlapping yellow circles, drawn flat. Decorative; the title next
/// to it says what the card does.
final class TranslationMark: NSView {
    init(side: CGFloat = 16) {
        super.init(frame: NSRect(x: 0, y: 0, width: side * 1.5, height: side))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: side * 1.5).isActive = true
        heightAnchor.constraint(equalToConstant: side).isActive = true
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let side = bounds.height
        NSColor.systemYellow.withAlphaComponent(0.65).setFill()
        NSBezierPath(ovalIn: NSRect(x: 0, y: 0, width: side, height: side)).fill()
        NSColor.systemYellow.setFill()
        NSBezierPath(ovalIn: NSRect(x: side / 2, y: 0, width: side, height: side)).fill()
    }

    /// The mark as a menu-item image.
    static func image(side: CGFloat = 12) -> NSImage {
        NSImage(size: NSSize(width: side * 1.5, height: side), flipped: false) { _ in
            NSColor.systemYellow.withAlphaComponent(0.65).setFill()
            NSBezierPath(ovalIn: NSRect(x: 0, y: 0, width: side, height: side)).fill()
            NSColor.systemYellow.setFill()
            NSBezierPath(ovalIn: NSRect(x: side / 2, y: 0, width: side, height: side)).fill()
            return true
        }
    }
}

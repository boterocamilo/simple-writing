import AppKit
import Observation
import SwiftUI
import SimpleCore

/// What the rewrite card shows and does.
@MainActor @Observable
final class RewriteModel {
    enum Phase: Equatable {
        case askingForStyle
        case rewriting(WritingTone)
        case result(String, WritingTone)
    }

    let original: String
    var phase: Phase
    @ObservationIgnored var choose: (WritingTone) -> Void = { _ in }

    init(original: String, phase: Phase = .askingForStyle) {
        self.original = original
        self.phase = phase
    }

    var tone: WritingTone? {
        switch phase {
        case .askingForStyle: nil
        case .rewriting(let tone), .result(_, let tone): tone
        }
    }
}

/// The rewrite card: pick a style (segmented), see the rewrite, then Accept (the one prominent button), Copy or Retry.
struct RewriteCardView: View {
    let model: RewriteModel
    let accept: () -> Void
    let copy: () -> Void
    let close: () -> Void

    var body: some View {
        FloatingCard(title: title, onClose: close) {
            KindMark(job: .style, side: 12)
        } content: {
            Picker("Style", selection: Binding(get: { model.tone }, set: { if let tone = $0 { model.choose(tone) } })) {
                ForEach(WritingTone.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Style")
            switch model.phase {
            case .askingForStyle:
                CardQuote(text: model.original)
            case .rewriting(let tone):
                CardQuote(text: model.original)
                CardBusyLabel(text: "Rewriting as \(tone.rawValue)…")
            case .result(let text, _):
                CardText(text: text, label: "Rewrite")
            }
        } footer: {
            switch model.phase {
            case .askingForStyle, .rewriting:
                Button("Cancel", action: close)
            case .result(_, let tone):
                Button("Retry") { model.choose(tone) }
                Button("Copy", action: copy)
                Button("Accept", action: accept).cardPrimary(Job.style.swiftUIColor)
            }
        }
    }

    private var title: String {
        switch model.phase {
        case .askingForStyle: "Rewrite in which style?"
        case .rewriting: "Rewriting…"
        case .result(_, let tone): "\(tone.rawValue) rewrite"
        }
    }
}

/// Rewrite card shown next to the text being rewritten: ask for a writing style, show the rewrite, then
/// Accept / Copy / Retry. It never takes focus, so the other app keeps its cursor and selection; clicking
/// elsewhere or pressing Escape closes it.
@MainActor
final class RewritePanel: FloatingCardPanel {
    private var original = ""
    private var result = ""
    private var onAccept: ((String) -> Void)?
    private var rewriteTask: Task<Void, Never>?
    private var model: RewriteModel?

    init() {
        super.init(width: 400)
        setAccessibilityLabel("Rewrite")
    }

    /// `anchor` is the text's on-screen rect in AppKit coordinates. With a `tone` the style question is skipped.
    func present(original: String, near anchor: NSRect, tone: WritingTone? = nil, onAccept: @escaping (String) -> Void) {
        close()
        self.original = original; self.anchor = anchor; self.onAccept = onAccept
        let model = RewriteModel(original: original)
        model.choose = { [weak self] tone in self?.generate(tone) }
        self.model = model
        install(RewriteCardView(model: model, accept: { [weak self] in self?.accept() },
                                copy: { [weak self] in self?.copyResult() }, close: { [weak self] in self?.close() }))
        if let tone { generate(tone) }
        appear()
    }

    override func close() {
        rewriteTask?.cancel(); rewriteTask = nil
        onAccept = nil
        model = nil
        super.close()
    }

    private func generate(_ tone: WritingTone) {
        rewriteTask?.cancel()
        model?.phase = .rewriting(tone)
        rewriteTask = Task { [weak self, original] in
            let rewritten = await AIWriter.rewrite(original, tone: tone) ?? WritingEngine.rewrite(original, tone: tone)
            guard let self, !Task.isCancelled else { return }
            self.result = rewritten
            self.model?.phase = .result(rewritten, tone)
        }
    }

    private func accept() {
        let onAccept = onAccept, result = result
        close()
        onAccept?(result)
    }

    private func copyResult() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(result, forType: .string)
        close()
    }
}

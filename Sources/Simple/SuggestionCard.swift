import AppKit
import SwiftUI
import SimpleCore

/// What the suggestion card can do; the assistant supplies each action for the clicked suggestion.
struct SuggestionCardActions {
    var apply: () -> Void
    var ignore: () -> Void
    var learn: () -> Void
    var rewrite: (WritingTone) -> Void
    var close: () -> Void
}

/// The card that opens when you click an underlined word in another app: the fix in the job's colour,
/// why, and Rewrite, Ignore and Add to Dictionary. Right-click still opens the same choices as a menu.
struct SuggestionCardView: View {
    let suggestion: WritingSuggestion
    let actions: SuggestionCardActions

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                KindMark(job: suggestion.job, side: 10)
                Text(suggestion.job.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: actions.close) {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Close")
            }
            Text(suggestion.title).font(.headline)
            if let replacement = suggestion.replacement {
                Button(action: actions.apply) {
                    HStack(spacing: 8) {
                        Text(suggestion.original).strikethrough().opacity(0.75)
                        Image(systemName: "arrow.right").accessibilityHidden(true)
                        Text(replacement.isEmpty ? "Remove" : replacement).fontWeight(.semibold)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderedProminent)
                .tint(suggestion.job.swiftUIColor)
                .controlSize(.large)
                .accessibilityLabel(replacement.isEmpty ? "Remove “\(suggestion.original)”" : "Replace “\(suggestion.original)” with “\(replacement)”")
            }
            Text(suggestion.explanation)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack(spacing: 12) {
                Menu("Rewrite Sentence") {
                    ForEach(WritingTone.allCases, id: \.self) { tone in
                        Button(tone.rawValue) { actions.rewrite(tone) }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Spacer()
                if suggestion.isSpelling {
                    Button("Add to Dictionary", action: actions.learn).buttonStyle(.borderless)
                }
                Button("Ignore", action: actions.ignore).buttonStyle(.borderless)
            }
            .font(.callout)
        }
        .padding(12)
        .frame(width: 300)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: SimpleRadius.card))
    }
}

/// Clicks reach the card's buttons even though the card never becomes key (the other app keeps focus).
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A floating panel that shows `SuggestionCardView` under (or above) the clicked word.
/// It never takes focus, so the other app keeps its cursor while the card is open.
@MainActor
final class SuggestionCardPanel: NSPanel {
    /// Which finding the card shows, by place and text (ids change whenever the field is checked again).
    private(set) var suggestionKey: String?

    static func key(for suggestion: WritingSuggestion) -> String {
        "\(suggestion.range.location):\(suggestion.range.length):\(suggestion.title):\(suggestion.original)"
    }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 300, height: 120), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// `word` is in AppKit screen coordinates.
    func show(_ suggestion: WritingSuggestion, near word: NSRect, actions: SuggestionCardActions) {
        suggestionKey = Self.key(for: suggestion)
        let host = FirstMouseHostingView(rootView: SuggestionCardView(suggestion: suggestion, actions: actions))
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        contentView = host
        setContentSize(size)
        let visible = NSScreen.screens.first(where: { $0.frame.intersects(word) })?.visibleFrame ?? word
        var origin = NSPoint(x: word.minX - 12, y: word.minY - size.height - 8)
        if origin.y < visible.minY { origin.y = word.maxY + 8 }
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        setFrameOrigin(origin)
        orderFrontRegardless()
        NSAccessibility.post(element: host, notification: .layoutChanged)
    }

    func dismiss() {
        suggestionKey = nil
        orderOut(nil)
    }
}

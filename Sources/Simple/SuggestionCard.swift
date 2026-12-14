import AppKit
import SwiftUI
import SimpleCore

/// What the suggestion card can do; the assistant supplies each action for the clicked suggestion.
/// `previous` and `next` open the card on the neighbouring suggestion on screen; nil when there is none.
struct SuggestionCardActions {
    var apply: () -> Void
    var ignore: () -> Void
    var learn: () -> Void
    var rewrite: (WritingTone) -> Void
    var close: () -> Void
    var previous: (() -> Void)? = nil
    var next: (() -> Void)? = nil
}

/// Where the card's suggestion sits among the suggestions on screen, in reading order.
struct SuggestionCardPosition {
    let jobs: [Job]
    let index: Int
}

/// The card that opens when you click an underlined word in another app: the job as a chip, the change as
/// before → after, why, then Ignore, Add to Dictionary and the fix on a button in the job's colour. The footer
/// says the check ran on this Mac and holds Rewrite and the way to the previous and next suggestion.
/// Right-click still opens the same choices as a menu. Always drawn light (a white card), whatever the
/// system appearance.
struct SuggestionCardView: View {
    let suggestion: WritingSuggestion
    let actions: SuggestionCardActions
    var position: SuggestionCardPosition? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            VStack(alignment: .leading, spacing: 8) {
                Text(suggestion.title).font(.headline)
                SwapLine(suggestion: suggestion)
                Text(suggestion.explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            actionRow
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 360)
        // Always a white card with dark text, in Light and Dark mode alike (the panel is drawn in the
        // light appearance, so every semantic colour inside keeps its contrast on white).
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: SimpleRadius.card))
        .environment(\.colorScheme, .light)
    }

    private var header: some View {
        HStack(spacing: 8) {
            JobChip(job: suggestion.job)
            Spacer(minLength: 8)
            if let position, position.jobs.count > 1 {
                SuggestionDots(jobs: position.jobs, index: position.index)
            }
            Button(action: actions.close) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(.fill.tertiary, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
    }

    private var actionRow: some View {
        HStack(spacing: 16) {
            Button("Ignore", action: actions.ignore)
            if suggestion.isSpelling {
                Button("Add to Dictionary", action: actions.learn)
            }
            Spacer(minLength: 8)
            if let replacement = suggestion.replacement {
                Button(replacement.isEmpty ? "Remove" : "Replace", action: actions.apply)
                    .buttonStyle(FilledButtonStyle(color: suggestion.job.color))
                    .help("Put this into your text")
                    .accessibilityLabel(replacement.isEmpty ? "Remove “\(suggestion.original)”" : "Replace “\(suggestion.original)” with “\(replacement)”")
            }
        }
        .buttonStyle(.borderless)
        .font(.callout)
        .lineLimit(1)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            OnDeviceLine()
            Spacer(minLength: 8)
            Menu {
                ForEach(WritingTone.allCases, id: \.self) { tone in
                    Button(tone.rawValue) { actions.rewrite(tone) }
                }
            } label: {
                Text("Rewrite").font(.caption)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Rewrite the sentence")
            if position.map({ $0.jobs.count > 1 }) == true {
                HStack(spacing: 4) {
                    step("chevron.left", label: "Previous suggestion", action: actions.previous)
                    step("chevron.right", label: "Next suggestion", action: actions.next)
                }
            }
        }
        .foregroundStyle(.secondary)
    }

    private func step(_ symbol: String, label: String, action: (() -> Void)?) -> some View {
        Button { action?() } label: {
            Image(systemName: symbol)
                .font(.caption.weight(.bold))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
        .opacity(action == nil ? 0.35 : 1)
        .accessibilityLabel(label)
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
        appearance = NSAppearance(named: .aqua)   // always the white card, also in Dark mode
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// `word` is in AppKit screen coordinates.
    func show(_ suggestion: WritingSuggestion, near word: NSRect, actions: SuggestionCardActions, position: SuggestionCardPosition? = nil) {
        suggestionKey = Self.key(for: suggestion)
        let host = FirstMouseHostingView(rootView: SuggestionCardView(suggestion: suggestion, actions: actions, position: position))
        host.appearance = NSAppearance(named: .aqua)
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

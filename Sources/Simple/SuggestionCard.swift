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
    /// Language, rewrite, translate and the settings for this app; nil hides the button.
    var more: (() -> Void)? = nil
}

/// What the card is doing with its fix.
enum SuggestionCardState: Equatable {
    case ready
    /// The fix was sent to the other app; the card waits for the text to change, then shows the next suggestion.
    case applying
    /// The app did not take the fix; the message says what to do instead.
    case failed(String)
}

/// Where the card's suggestion sits among the suggestions on screen, in reading order.
struct SuggestionCardPosition {
    let jobs: [Job]
    let index: Int
}

/// The card that opens when you click an underlined word in another app: the job as a chip, the change as
/// before → after, why, then Ignore, Add to Dictionary and the fix on a button in the job's colour. The footer
/// says the check ran on this Mac and holds Rewrite, the way to the previous and next suggestion, and More.
/// After a fix the card moves on to the next suggestion and closes when none are left.
/// Right-click still opens the same choices as a menu. Always drawn light (a white card), whatever the
/// system appearance.
struct SuggestionCardView: View {
    let suggestion: WritingSuggestion
    let actions: SuggestionCardActions
    var position: SuggestionCardPosition? = nil
    var state: SuggestionCardState = .ready
    /// Named in the tooltips.
    var shortcuts = AppPreferences().shortcutModifiers

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            VStack(alignment: .leading, spacing: 8) {
                Text(suggestion.displayTitle).font(.headline)
                SwapLine(suggestion: suggestion)
                if case .failed(let message) = state {
                    Text(message)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let explanation = suggestion.displayExplanation {
                    Text(explanation)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            actionRow
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 360)
        .floatingCardSurface()
    }

    private var header: some View {
        HStack(spacing: 8) {
            JobChip(job: suggestion.job)
            Spacer(minLength: 8)
            if let position, position.jobs.count > 1 {
                SuggestionDots(jobs: position.jobs, index: position.index)
            }
            CloseButton(action: actions.close)
        }
    }

    private var actionRow: some View {
        HStack(spacing: 16) {
            Button("Ignore", action: actions.ignore)
                .help(shortcuts.tip("Leave it as it is", .ignore))
            if suggestion.isSpelling {
                Button("Add to Dictionary", action: actions.learn)
            }
            Spacer(minLength: 8)
            if case .failed = state, let replacement = suggestion.replacement, !replacement.isEmpty {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(replacement, forType: .string)
                    actions.close()
                }
                .buttonStyle(FilledButtonStyle(color: suggestion.job.color))
                .accessibilityLabel("Copy “\(replacement)”")
            } else {
                AcceptButton(suggestion: suggestion, tip: shortcuts.tip("Put this into your text", .accept), action: actions.apply)
            }
        }
        .disabled(state == .applying)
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
            HStack(spacing: 4) {
                if position.map({ $0.jobs.count > 1 }) == true {
                    step("chevron.left", label: "Previous suggestion", tip: shortcuts.tip("Previous suggestion", .previous), action: actions.previous)
                    step("chevron.right", label: "Next suggestion", tip: shortcuts.tip("Next suggestion", .next), action: actions.next)
                }
                if actions.more != nil {
                    step("ellipsis", label: "More: language, rewrite, translate", action: actions.more)
                }
            }
        }
        .foregroundStyle(.secondary)
        .disabled(state == .applying)
    }

    private func step(_ symbol: String, label: String, tip: String? = nil, action: (() -> Void)?) -> some View {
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
        .help(tip ?? label)
        .accessibilityLabel(label)
    }
}

/// A floating panel that shows `SuggestionCardView` under (or above) the clicked word, or by the field button.
/// It never takes focus, so the other app keeps its cursor while the card is open. Escape closes it.
@MainActor
final class SuggestionCardPanel: NSPanel {
    /// What the card is attached to, in AppKit screen coordinates. By the field button it stays put from one
    /// suggestion to the next, so the Accept button stays under the pointer.
    enum Anchor: Equatable {
        case word(NSRect)
        case button(NSRect)
    }

    /// Which finding the card shows, by place and text (ids change whenever the field is checked again).
    private(set) var suggestionKey: String?
    /// Escape was pressed while the card was open.
    var onEscape: () -> Void = {}
    private var host: CardHostingView<SuggestionCardView>?
    private var escapeMonitor: Any?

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

    func show(_ suggestion: WritingSuggestion, at anchor: Anchor, actions: SuggestionCardActions,
              position: SuggestionCardPosition? = nil, state: SuggestionCardState = .ready) {
        let key = Self.key(for: suggestion)
        let isNew = key != suggestionKey || !isVisible
        suggestionKey = key
        let view = SuggestionCardView(suggestion: suggestion, actions: actions, position: position, state: state)
        let host: CardHostingView<SuggestionCardView>
        if let existing = self.host {
            existing.rootView = view   // the same view, so a card that moves on never flashes
            host = existing
        } else {
            host = CardHostingView(rootView: view)
            host.appearance = NSAppearance(named: .aqua)
            contentView = host
            self.host = host
        }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        setFrame(NSRect(origin: Self.origin(for: size, at: anchor), size: size), display: true)
        invalidateShadow()
        orderFrontRegardless()
        if isNew { NSAccessibility.post(element: host, notification: .layoutChanged) }
        if escapeMonitor == nil {
            escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { if event.keyCode == 53 { self?.onEscape() } }
            }
        }
    }

    private static func origin(for size: NSSize, at anchor: Anchor) -> NSPoint {
        let target = switch anchor { case .word(let rect), .button(let rect): rect }
        let visible = NSScreen.screens.first(where: { $0.frame.intersects(target) })?.visibleFrame ?? target
        return origin(for: size, at: anchor, visible: visible)
    }

    /// Under a word, above it when there is no room below; above the button, below it when there is no room above.
    /// Always whole on `visible`.
    static func origin(for size: NSSize, at anchor: Anchor, visible: NSRect) -> NSPoint {
        var origin: NSPoint
        switch anchor {
        case .word(let word):
            origin = NSPoint(x: word.minX - 12, y: word.minY - size.height - 8)
            if origin.y < visible.minY { origin.y = word.maxY + 8 }
        case .button(let button):
            origin = NSPoint(x: button.maxX - size.width, y: button.maxY + 8)
            if origin.y + size.height > visible.maxY { origin.y = button.minY - size.height - 8 }
        }
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        return origin
    }

    func dismiss() {
        suggestionKey = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        orderOut(nil)
    }
}

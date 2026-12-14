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

/// The card that opens when you click an underlined word in another app: the fix on a button in the job's
/// colour, why, and Rewrite, Add to Dictionary and Ignore. Right-click still opens the same choices as a menu.
/// Always drawn light (a white card), whatever the system appearance.
struct SuggestionCardView: View {
    let suggestion: WritingSuggestion
    let actions: SuggestionCardActions

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let replacement = suggestion.replacement {
                Button(action: actions.apply) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(replacement.isEmpty ? "Remove “\(suggestion.original)”" : replacement)
                            .font(.title3.weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        Text(replacement.isEmpty ? "Remove" : "Replace")
                            .font(.footnote.weight(.semibold))
                            .opacity(0.9)
                    }
                }
                .buttonStyle(FixButtonStyle(color: suggestion.job.color))
                .help("Put this into your text")
                .accessibilityLabel(replacement.isEmpty ? "Remove “\(suggestion.original)”" : "Replace “\(suggestion.original)” with “\(replacement)”")
            }
            Text(suggestion.explanation)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 320)
        // Always a white card with dark text, in Light and Dark mode alike (the panel is drawn in the
        // light appearance, so every semantic colour inside keeps its contrast on white).
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: SimpleRadius.card))
        .environment(\.colorScheme, .light)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            KindMark(job: suggestion.job, side: 10)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            VStack(alignment: .leading, spacing: 4) {
                Text(suggestion.job.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(suggestion.title).font(.headline)
            }
            Spacer(minLength: 8)
            Button(action: actions.close) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Color(nsColor: .quaternaryLabelColor).opacity(0.5), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
    }

    private var footer: some View {
        HStack(spacing: 16) {
            Menu {
                ForEach(WritingTone.allCases, id: \.self) { tone in
                    Button(tone.rawValue) { actions.rewrite(tone) }
                }
            } label: {
                Text("Rewrite").foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Rewrite the sentence")
            Spacer(minLength: 0)
            if suggestion.isSpelling {
                Button("Add to Dictionary", action: actions.learn)
            }
            Button("Ignore", action: actions.ignore)
        }
        .buttonStyle(.borderless)
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

/// The fix: a flat fill in the job's colour, darkened enough that white text passes contrast, and never
/// greyed out (the card's panel is never the key window, which would dim a standard prominent button).
private struct FixButtonStyle: ButtonStyle {
    let color: NSColor

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color(nsColor: .alternateSelectedControlTextColor))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: SimpleRadius.control)
                    .fill(Color(nsColor: color.blended(withFraction: configuration.isPressed ? 0.5 : 0.4, of: .shadowColor) ?? color))
            )
            .contentShape(RoundedRectangle(cornerRadius: SimpleRadius.control))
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
    func show(_ suggestion: WritingSuggestion, near word: NSRect, actions: SuggestionCardActions) {
        suggestionKey = Self.key(for: suggestion)
        let host = FirstMouseHostingView(rootView: SuggestionCardView(suggestion: suggestion, actions: actions))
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

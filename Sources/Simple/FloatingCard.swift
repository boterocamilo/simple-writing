import AppKit
import SwiftUI
import SimpleCore

/// The container the floating cards share (Rewrite, Translate): a header with the job's shape, a
/// title and a close button, then the body, then the footer buttons, on the same white card as a suggestion.
struct FloatingCard<Mark: View, Content: View, Footer: View>: View {
    let title: String
    var width: CGFloat = FloatingCardMetrics.width
    let onClose: () -> Void
    @ViewBuilder var mark: Mark
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                mark
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                CloseButton(action: onClose)
            }
            content
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                footer
            }
        }
        .padding(16)
        .frame(width: width)
        .floatingCardSurface()
    }
}

enum FloatingCardMetrics {
    static let width: CGFloat = 420
}

/// Text in a card: wraps, scrolls past 240 pt, and can be selected.
struct CardText: View {
    let text: String
    var secondary = false
    var label: String?

    var body: some View {
        ScrollView {
            Text(text)
                .font(.body)
                .foregroundStyle(secondary ? .secondary : .primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 240)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel(label ?? "Text")
        .accessibilityValue(text)
    }
}

/// The original text under a card's title, trimmed to a few lines.
struct CardQuote: View {
    let text: String
    var lines = 3

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(lines)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("Original text")
            .accessibilityValue(text)
    }
}

/// "Working…" with a spinner, or only the words when Reduce Motion is on.
struct CardBusyLabel: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            if !reduceMotion { ProgressView().controlSize(.small) }
            Text(text).font(.callout).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// The card's one prominent action. Not the system's prominent style, which dims in a panel that is never the
    /// key window; and no Return shortcut, because the keys go to the app underneath.
    func cardPrimary(_ color: NSColor = .simpleAccent) -> some View {
        buttonStyle(FilledButtonStyle(color: color))
    }

    /// The surface every floating card shares: a white card with dark text, in Light and Dark mode alike (the panel
    /// is drawn in the light appearance, so every semantic colour inside keeps its contrast on white).
    func floatingCardSurface() -> some View {
        background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: SimpleRadius.card))
            .environment(\.colorScheme, .light)
    }
}

/// Clicks reach a card's buttons even though the card never becomes key (the other app keeps focus).
final class CardHostingView<Content: View>: NSHostingView<Content> {
    var onSizeChange: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        onSizeChange?()
    }
}

/// A floating, non-activating panel for a card. It never takes focus, so the other app keeps its cursor and
/// selection; a click elsewhere or Escape closes it. It is placed below the text (above when there is no room)
/// and follows the card's height as its steps change.
@MainActor
class FloatingCardPanel: NSPanel {
    let cardWidth: CGFloat
    var anchor = NSRect.zero
    private var host: NSView?
    private var monitors: [Any] = []
    private var fitScheduled = false

    init(width: CGFloat = FloatingCardMetrics.width) {
        cardWidth = width
        super.init(contentRect: NSRect(x: 0, y: 0, width: width, height: 100), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false; backgroundColor = .clear; hasShadow = true
        appearance = NSAppearance(named: .aqua)   // the white card, see `floatingCardSurface`
        level = .popUpMenu; collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Shows `root` as the card and sizes the panel to it.
    func install<V: View>(_ root: V) {
        let view = CardHostingView(rootView: root)
        view.sizingOptions = [.intrinsicContentSize]
        view.onSizeChange = { [weak self] in self?.scheduleFit() }
        host = view
        contentView = view
        fit()
    }

    /// Orders the card in, tells VoiceOver it appeared and starts watching for clicks elsewhere and Escape.
    func appear() {
        orderFrontRegardless()
        if let host { NSAccessibility.post(element: host, notification: .layoutChanged) }
        stopMonitors()
        // Global monitors see clicks and Escape aimed at other apps; local ones those aimed at Simple's own
        // windows (a card opened from the main window). Clicks on the card itself pass through.
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in MainActor.assumeIsolated { self?.close() } },
            NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in MainActor.assumeIsolated { if event.keyCode == 53 { self?.close() } } },
            NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
                let swallow = MainActor.assumeIsolated { () -> Bool in
                    guard let self, self.isVisible, event.window !== self else { return false }
                    if event.type == .keyDown {
                        guard event.keyCode == 53 else { return false }
                        self.close()
                        return true   // Escape was for the card
                    }
                    // A click in a menu (the language pop-ups) belongs to the card; any other window closes it.
                    if event.window?.className.contains("Menu") != true { self.close() }
                    return false
                }
                return swallow ? nil : event
            }
        ].compactMap { $0 }
    }

    func stopMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    override func close() {
        stopMonitors()
        orderOut(nil)
    }

    private func scheduleFit() {
        guard !fitScheduled else { return }
        fitScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.fitScheduled = false
            self?.fit()
        }
    }

    private func fit() {
        guard let host else { return }
        let height = host.fittingSize.height
        guard height > 0 else { return }
        place(size: NSSize(width: cardWidth, height: height))
    }

    /// Below the text when there is room, otherwise above it; always on the text's screen.
    private func place(size: NSSize) {
        let visible = NSScreen.screens.first(where: { $0.frame.intersects(anchor) })?.visibleFrame ?? NSScreen.main?.visibleFrame ?? anchor
        var origin = NSPoint(x: anchor.minX, y: anchor.minY - size.height - 8)
        if origin.y < visible.minY { origin.y = anchor.maxY + 8 }
        origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
        origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        let frame = NSRect(origin: origin, size: size)
        if frame != self.frame { setFrame(frame, display: true) }
    }
}

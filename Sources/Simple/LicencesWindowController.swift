import AppKit
import SimpleTranslate

/// Simple > Open-Source Licences: the notices whose licences require them to travel with the
/// app. MIT, Apache-2.0 and MPL-2.0 all ask for the full text, so a link is not enough.
@MainActor
final class LicencesWindowController: NSWindowController {

    static var text: String { SimpleLicences.text }

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 640),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
        )
        window.title = "Open-Source Licences"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 420, height: 320)
        super.init(window: window)

        let scroll = NSTextView.scrollableTextView()
        scroll.hasVerticalScroller = true
        if let textView = scroll.documentView as? NSTextView {
            textView.isEditable = false
            textView.font = .monospacedSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
            textView.textContainerInset = NSSize(width: 16, height: 16)
            textView.string = Self.text
            textView.setAccessibilityLabel("Licence notices")
        }
        window.contentView = scroll
        window.center()
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

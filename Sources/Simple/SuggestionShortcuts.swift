import AppKit
import Carbon.HIToolbox

/// Going through the suggestions from the keyboard, the same over other apps and in Simple's own window: two modifiers
/// and an arrow. Up takes the fix, down lets it go, left and right move.
///
/// Not Return, though it is the usual key for "accept": ⌘Return sends the message in Gmail and other apps, and one press
/// too many, after the last suggestion, would go to the app.
enum SuggestionShortcut: UInt32, CaseIterable {
    case accept = 1, ignore, previous, next

    var title: String {
        switch self {
        case .accept: "Accept"
        case .ignore: "Ignore"
        case .previous: "Previous Suggestion"
        case .next: "Next Suggestion"
        }
    }

    var arrow: String {
        switch self { case .accept: "↑"; case .ignore: "↓"; case .previous: "←"; case .next: "→" }
    }

    var keyCode: Int {
        switch self {
        case .accept: kVK_UpArrow
        case .ignore: kVK_DownArrow
        case .previous: kVK_LeftArrow
        case .next: kVK_RightArrow
        }
    }

    /// The arrow as a menu key equivalent.
    var menuKey: String {
        let code = switch self {
        case .accept: NSUpArrowFunctionKey
        case .ignore: NSDownArrowFunctionKey
        case .previous: NSLeftArrowFunctionKey
        case .next: NSRightArrowFunctionKey
        }
        return UnicodeScalar(code).map(String.init) ?? ""
    }
}

/// The modifiers held with the arrows. There is a choice because window managers use arrows too.
enum ShortcutModifiers: String, CaseIterable, Identifiable {
    case optionCommand, controlCommand, off

    var id: Self { self }

    var flags: NSEvent.ModifierFlags {
        switch self { case .optionCommand: [.option, .command]; case .controlCommand: [.control, .command]; case .off: [] }
    }

    var carbon: UInt32 {
        switch self { case .optionCommand: UInt32(optionKey | cmdKey); case .controlCommand: UInt32(controlKey | cmdKey); case .off: 0 }
    }

    var title: String {
        switch self { case .optionCommand: "⌥⌘ Arrows"; case .controlCommand: "⌃⌘ Arrows"; case .off: "Off" }
    }

    /// "⌥⌘↑", or nil when the shortcuts are off.
    func label(_ shortcut: SuggestionShortcut) -> String? {
        switch self {
        case .optionCommand: "⌥⌘" + shortcut.arrow
        case .controlCommand: "⌃⌘" + shortcut.arrow
        case .off: nil
        }
    }

    /// `text` followed by the shortcut, for a tooltip: "Next suggestion (⌥⌘→)".
    func tip(_ text: String, _ shortcut: SuggestionShortcut) -> String {
        label(shortcut).map { "\(text) (\($0))" } ?? text
    }
}

#if !SIMPLE_APP_STORE
/// The shortcuts while another app is in front. They are registered with the system only while they have something to
/// act on, so the rest of the time the keys belong to the app in front.
@MainActor
final class SuggestionHotKeys {
    private static let signature: OSType = 0x534D_504C   // "SMPL"
    private let onPress: (SuggestionShortcut) -> Void
    private var registered: [SuggestionShortcut: EventHotKeyRef] = [:]
    private var modifiers = ShortcutModifiers.off
    private var handler: EventHandlerRef?

    init(onPress: @escaping (SuggestionShortcut) -> Void) { self.onPress = onPress }

    var active: Set<SuggestionShortcut> { Set(registered.keys) }

    /// Registers exactly `wanted`, with `modifiers`.
    func set(_ wanted: Set<SuggestionShortcut>, modifiers: ShortcutModifiers) {
        let wanted = modifiers == .off ? [] : wanted
        guard wanted != active || (modifiers != self.modifiers && !wanted.isEmpty) else { return }
        for (shortcut, key) in registered where modifiers != self.modifiers || !wanted.contains(shortcut) {
            UnregisterEventHotKey(key)
            registered[shortcut] = nil
        }
        self.modifiers = modifiers
        guard !wanted.isEmpty else { return }
        installHandler()
        for shortcut in wanted where registered[shortcut] == nil {
            var key: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: shortcut.rawValue)
            if RegisterEventHotKey(UInt32(shortcut.keyCode), modifiers.carbon, id, GetEventDispatcherTarget(), 0, &key) == noErr, let key {
                registered[shortcut] = key
            }
        }
    }

    /// Lives as long as the app does, like the assistant that owns this.
    private func installHandler() {
        guard handler == nil else { return }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            let keys = Unmanaged<SuggestionHotKeys>.fromOpaque(context).takeUnretainedValue()
            // Hot keys are dispatched on the main thread.
            return MainActor.assumeIsolated {
                guard status == noErr, id.signature == SuggestionHotKeys.signature, let shortcut = SuggestionShortcut(rawValue: id.id) else {
                    return OSStatus(eventNotHandledErr)
                }
                keys.onPress(shortcut)
                return noErr
            }
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    isolated deinit {
        registered.values.forEach { UnregisterEventHotKey($0) }
        if let handler { RemoveEventHandler(handler) }
    }
}
#endif

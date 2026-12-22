import AppKit
import Carbon.HIToolbox
import SimpleCore
import Testing
@testable import Simple

@MainActor
@Suite(.serialized)
struct SuggestionShortcutTests {
    @Test func labelsNameTheKeys() {
        #expect(ShortcutModifiers.optionCommand.label(.accept) == "⌥⌘↑")
        #expect(ShortcutModifiers.controlCommand.tip("Next suggestion", .next) == "Next suggestion (⌃⌘→)")
        #expect(ShortcutModifiers.off.tip("Next suggestion", .next) == "Next suggestion")
        #expect(SuggestionShortcut.allCases.allSatisfy { $0.menuKey.count == 1 })
    }

    @Test func theChoiceIsRemembered() throws {
        let name = "SuggestionShortcutTests"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(AppPreferences(defaults: defaults).shortcutModifiers == .optionCommand)
        AppPreferences(defaults: defaults).shortcutModifiers = .off
        #expect(AppPreferences(defaults: defaults).shortcutModifiers == .off)
    }

    /// The system's own event, sent to where the system sends it: no key is pressed.
    @Test func aRegisteredKeyReachesItsAction() {
        var pressed: [SuggestionShortcut] = []
        let keys = SuggestionHotKeys { pressed.append($0) }
        keys.set([.accept, .next], modifiers: .controlCommand)
        #expect(keys.active == [.accept, .next])
        press(.next)
        #expect(pressed == [.next])
        keys.set([.accept], modifiers: .controlCommand)
        #expect(keys.active == [.accept])
        keys.set([.accept], modifiers: .off)
        #expect(keys.active.isEmpty)
    }

    private func press(_ shortcut: SuggestionShortcut) {
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, EventAttributes(kEventAttributeNone), &event)
        var id = EventHotKeyID(signature: 0x534D_504C, id: shortcut.rawValue)
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id)
        SendEventToEventTarget(event, GetEventDispatcherTarget())
        ReleaseEvent(event)
    }
}

/// The document window's walk through its suggestions.
@MainActor
struct EditorShortcutTests {
    @Test func acceptOpensThenAcceptsThenGoesOn() {
        let model = MacEditorModel()
        model.text = "We utilize it in order to win, and it is very good."
        #expect(model.current == nil)
        model.perform(.accept)
        #expect(model.current?.original == "utilize")
        #expect(model.text.contains("utilize"), "the first press only shows it")
        model.perform(.accept)
        #expect(model.text.hasPrefix("We use it in order to"))
        #expect(model.current?.original == "in order to")
        model.perform(.previous)
        #expect(model.current?.original == "in order to", "nothing before it")
        model.perform(.ignore)
        #expect(model.text.contains("in order to"))
        #expect(model.current?.original == "very")
    }

    @Test func currentFollowsItsWordsAndEndsWithThem() {
        let model = MacEditorModel()
        model.text = "We utilize it."
        model.perform(.next)
        let steps = model.steps
        model.text = "Today we utilize it."
        #expect(model.current?.range.location == 9)
        #expect(model.steps == steps, "typing must not scroll back to it")
        model.text = "Today we use it."
        #expect(model.current == nil)
    }
}

import AppKit
import SimpleCore

/// The language of one text field or document on the Mac, detected like the iOS keyboard does
/// (`LanguageHysteresis`: whole words only, the user's languages first, languages macOS can check
/// next) and pinned when the user chooses one from the Language menu.
@MainActor
final class MacLanguage {
    private var detector = LanguageHysteresis()
    /// The language of the last check.
    private(set) var current = "en"

    init() {
        let checker = NSSpellChecker.shared
        detector.setUserLanguages(Locale.preferredLanguages + checker.userPreferredLanguages)
        detector.setCheckableLanguages(checker.availableLanguages + ["en"])   // Harper checks English
        detector.fallbackLanguage = "en"
    }

    /// Detects `text`'s language (or keeps the pinned one) and returns its code, such as "es".
    @discardableResult
    func update(with text: String) -> String {
        // An emptied field is a new message, unless the user chose its language (before typing, say).
        if text.allSatisfy(\.isWhitespace), !isPinned { detector.reset() }
        current = detector.update(with: text)
        return current
    }

    /// The user chose the language; `nil` goes back to detecting.
    func pin(_ code: String?) {
        detector.pin(code)
        if let code { current = code }
    }

    /// A new field or document: detect afresh and forget a chosen language.
    func reset() {
        detector.reset()
        current = "en"
    }

    var isPinned: Bool { detector.pinned != nil }

    /// "Spanish", or the code when the system has no name for it.
    var name: String { LanguageHysteresis.displayName(of: current) ?? current }

    /// Whether this Mac can check the current language (a dictionary, or Harper for English).
    var canCheck: Bool { detector.checkableLanguages.contains(current) }

    /// Languages to offer: the current one, then the user's, the detector's other guesses and common
    /// ones, keeping only languages this Mac can check (choosing one it can't would quietly turn
    /// checking off). The current one stays even when it can't be checked, so the menu names it.
    var choices: [String] {
        var seen = Set<String>()
        let others = (detector.userLanguages + detector.lastCandidates + ["en", "es", "fr", "de", "pt", "it"])
            .filter { detector.checkableLanguages.contains($0) }
        return ([current] + others).filter { LanguageHysteresis.displayName(of: $0) != nil && seen.insert($0).inserted }
    }

    /// "Spanish", "Spanish (chosen)", or "Catalan (can't check)".
    var label: String {
        if !canCheck { return "\(name) (can't check)" }
        return isPinned ? "\(name) (chosen)" : name
    }

    /// A "Language: Spanish" submenu: each choice, checked for the current one, and "Detect
    /// Automatically" when the user chose. `choose` receives the code, or nil for detecting.
    func menuItem(target: AnyObject, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: "Language: \(label)", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        menu.autoenablesItems = false
        for code in choices {
            let choice = menu.addItem(withTitle: LanguageHysteresis.displayName(of: code) ?? code, action: action, keyEquivalent: "")
            choice.target = target
            choice.representedObject = code
            choice.state = code == current ? .on : .off
            choice.isEnabled = detector.checkableLanguages.contains(code)
        }
        if isPinned {
            menu.addItem(.separator())
            let auto = menu.addItem(withTitle: "Detect Automatically", action: action, keyEquivalent: "")
            auto.target = target
            auto.representedObject = nil
        }
        item.submenu = menu
        return item
    }
}

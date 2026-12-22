import Foundation
import AppKit

@MainActor
struct AppPreferences {
    private static let hideFromDockKey = "hideFromDock"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var hideFromDock: Bool {
        get { defaults.bool(forKey: Self.hideFromDockKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.hideFromDockKey) }
    }

    // MARK: Shortcuts

    private static let shortcutModifiersKey = "shortcutModifiers"
    /// Posted when the keys change, so the menu and the system-wide keys follow at once.
    static let shortcutsDidChange = Notification.Name("SimpleShortcutsDidChange")

    /// The keys held with the arrows to go through the suggestions.
    var shortcutModifiers: ShortcutModifiers {
        get { defaults.string(forKey: Self.shortcutModifiersKey).flatMap(ShortcutModifiers.init) ?? .optionCommand }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.shortcutModifiersKey) }
    }

    // MARK: Other apps

    private static let excludedAppsKey = "excludedApps"
    private static let buttonPlacementsKey = "fieldButtonPlacements"

    /// Bundle IDs of the apps Simple leaves alone.
    var excludedApps: [String] {
        get { defaults.stringArray(forKey: Self.excludedAppsKey) ?? [] }
        nonmutating set { defaults.set(newValue, forKey: Self.excludedAppsKey) }
    }

    func setExcluded(_ excluded: Bool, app bundleID: String) {
        let others = excludedApps.filter { $0 != bundleID }
        excludedApps = excluded ? others + [bundleID] : others
    }

    /// Where the user put the field button in the app `bundleID`; nil when it was never moved there.
    func buttonPlacement(app bundleID: String) -> ButtonPlacement? {
        (defaults.dictionary(forKey: Self.buttonPlacementsKey)?[bundleID] as? Data)
            .flatMap { try? JSONDecoder().decode(ButtonPlacement.self, from: $0) }
    }

    /// Saves the place, or with nil forgets it (the button goes back to its corner).
    func setButtonPlacement(_ placement: ButtonPlacement?, app bundleID: String) {
        var all = defaults.dictionary(forKey: Self.buttonPlacementsKey) ?? [:]
        all[bundleID] = placement.flatMap { try? JSONEncoder().encode($0) }
        defaults.set(all, forKey: Self.buttonPlacementsKey)
    }

    /// Posted when "Never Show in the Dock" changes, so the Dock icon follows at once.
    static let dockPresenceDidChange = Notification.Name("SimpleDockPresenceDidChange")

    /// In the Dock only while one of Simple's windows is open (and never, if the user chose so).
    func activationPolicy(windowOpen: Bool) -> NSApplication.ActivationPolicy {
        #if SIMPLE_APP_STORE
        return .regular   // The App Store edition is an ordinary Dock app.
        #else
        return hideFromDock || !windowOpen ? .accessory : .regular
        #endif
    }
}

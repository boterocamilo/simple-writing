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

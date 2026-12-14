import AppKit
import Testing
@testable import Simple

@MainActor
@Suite struct AppPreferencesTests {
    @Test func dockVisibilityDefaultsToVisible() throws {
        let suiteName = "Simple.AppPreferencesTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        #expect(!preferences.hideFromDock)
        #expect(preferences.activationPolicy(windowOpen: true) == .regular)
    }

    @Test func simpleLeavesTheDockWhenItsWindowsClose() throws {
        let suiteName = "Simple.AppPreferencesTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        #expect(AppPreferences(defaults: defaults).activationPolicy(windowOpen: false) == .accessory)
    }

    @Test(arguments: [true, false])
    func savedDockVisibilityDeterminesActivationPolicy(hideFromDock: Bool) throws {
        let suiteName = "Simple.AppPreferencesTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        preferences.hideFromDock = !hideFromDock
        preferences.hideFromDock = hideFromDock

        let reopened = AppPreferences(defaults: try #require(UserDefaults(suiteName: suiteName)))
        #expect(reopened.hideFromDock == hideFromDock)
        #expect(reopened.activationPolicy(windowOpen: true) == (hideFromDock ? .accessory : .regular))
    }
}

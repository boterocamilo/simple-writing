import SwiftUI
import SimpleCore
import SimpleTranslate

@main
struct SimpleApp: App {
    /// One document for the whole app, so iPad windows show the same text instead of overwriting each other.
    @State private var model = EditorModel()
    /// Automatic, Light or Dark, chosen in Settings.
    @AppStorage(AppAppearance.defaultsKey) private var appearance: AppAppearance = .system

    var body: some Scene {
        WindowGroup {
            TabView {
                Tab("Write", systemImage: "square.and.pencil") {
                    NavigationStack { EditorScreen(model: model) }
                }
                Tab("Translate", systemImage: "character.bubble") {
                    TranslateScreen()
                }
                Tab("Settings", systemImage: "gearshape") {
                    SettingsScreen()
                }
            }
            .preferredColorScheme(appearance.colorScheme)
            // The text shade of the accent: #C93400 itself is too faint as text in dark mode.
            .tint(Color(uiColor: .simpleAccentText))
            // A cold first model request can take a minute; load the model while the user starts typing.
            .task { AIWriter.prewarm() }
        }
    }
}

extension AppAppearance {
    /// nil follows the system.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

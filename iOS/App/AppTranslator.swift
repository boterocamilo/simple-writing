import UIKit
import SimpleTranslate

extension SimpleTranslator {
    /// The app's translator. Models and the target language live in the App Group, so the share
    /// extension uses what the app downloaded. The engine's hidden view sits in the key window:
    /// iOS throttles a detached web view, and long translations stall.
    @MainActor static let app: SimpleTranslator = {
        let translator = SimpleTranslator(
            defaults: SimpleTranslator.sharedDefaults(),
            hostView: SuperviewHostView {
                UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
            }
        )
        // The engine's WebContent process holds ~350 MB with a model; give it back when iOS asks.
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { translator.shutdown() }
        }
        return translator
    }()
}

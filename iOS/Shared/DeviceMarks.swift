import SwiftUI
import UIKit

extension UIDevice {
    /// "this iPhone" or "this iPad", for sentences about where the work happens.
    static var thisDevice: String { current.userInterfaceIdiom == .pad ? "this iPad" : "this iPhone" }
}

/// Privacy's mark: a teal half-disc, as on the Mac. Decorative; the words next to it say what it means.
struct PrivacyMark: View {
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 24

    var body: some View {
        Circle()
            .trim(from: 0.5, to: 1)
            .fill(Color(uiColor: .systemTeal))
            .frame(width: side, height: side)
            .offset(y: side / 4)
            .accessibilityHidden(true)
    }
}

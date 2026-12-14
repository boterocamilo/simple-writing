import SwiftUI

/// A text button in a navigation bar, in full-contrast label colour (the accent on bar glass failed
/// the contrast audit). Bars don't scale text with Dynamic Type; iOS shows the Large Content Viewer
/// on a long press instead, which this turns on explicitly.
struct BarButton: ToolbarContent {
    let title: String
    var placement: ToolbarItemPlacement = .confirmationAction
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: placement) {
            Button(title, action: action)
                .tint(.primary)
                .accessibilityShowsLargeContentViewer()
        }
    }
}

import CoreGraphics
import AppKit
import SimpleCore
import Testing
@testable import Simple

/// Where the movable field button goes, and that each app remembers its own place.
@MainActor
struct ButtonPlacementTests {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let size: CGFloat = 26

    private func frame(_ placement: ButtonPlacement, _ field: CGRect) -> CGRect {
        CGRect(origin: placement.origin(in: field, size: size, visible: screen), size: CGSize(width: size, height: size))
    }

    @Test func startsInTheBottomRightCorner() {
        #expect(frame(.standard, CGRect(x: 100, y: 100, width: 400, height: 200)) == CGRect(x: 468, y: 106, width: 26, height: 26))
    }

    @Test(arguments: [CGPoint(x: 110, y: 280), CGPoint(x: 470, y: 280), CGPoint(x: 104, y: 96), CGPoint(x: 520, y: 150)])
    func staysWhereItWasDropped(origin: CGPoint) {
        let field = CGRect(x: 100, y: 100, width: 400, height: 200)
        let dropped = CGRect(origin: origin, size: CGSize(width: size, height: size))
        #expect(frame(ButtonPlacement(button: dropped, in: field), field) == dropped)
    }

    @Test func followsItsCornerWhenTheFieldGrows() {
        let field = CGRect(x: 100, y: 100, width: 400, height: 40)
        let outside = CGRect(x: 508, y: 107, width: 26, height: 26)   // to the right of the field
        let placement = ButtonPlacement(button: outside, in: field)
        #expect(frame(placement, CGRect(x: 100, y: 100, width: 600, height: 40)).minX == 708)
    }

    @Test func neverLeavesTheScreen() {
        let far = ButtonPlacement(fromRight: true, fromTop: true, x: -5_000, y: -5_000)
        #expect(screen.contains(frame(far, CGRect(x: 100, y: 100, width: 400, height: 200))))
    }

    @Test func eachAppRemembersItsOwn() throws {
        let suite = "Simple.ButtonPlacementTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        let placement = ButtonPlacement(fromRight: false, fromTop: true, x: -30, y: 4)
        preferences.setButtonPlacement(placement, app: "com.example.mail")
        #expect(preferences.buttonPlacement(app: "com.example.mail") == placement)
        #expect(preferences.buttonPlacement(app: "com.example.notes") == nil)
        preferences.setButtonPlacement(nil, app: "com.example.mail")
        #expect(preferences.buttonPlacement(app: "com.example.mail") == nil)
    }

    @Test func excludedAppsAreListedOnce() throws {
        let suite = "Simple.ButtonPlacementTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.setExcluded(true, app: "a"); preferences.setExcluded(true, app: "b"); preferences.setExcluded(true, app: "a")
        #expect(preferences.excludedApps.sorted() == ["a", "b"])
        preferences.setExcluded(false, app: "a")
        #expect(preferences.excludedApps == ["b"])
    }
}

/// Where the suggestion card opens.
@MainActor
struct SuggestionCardOriginTests {
    private let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
    private let size = NSSize(width: 360, height: 220)

    @Test func byTheButtonItsBottomEdgeStaysWhateverItsHeight() {
        // So the Accept button stays under the pointer from one suggestion to the next.
        let button = NSRect(x: 900, y: 200, width: 26, height: 26)
        let short = SuggestionCardPanel.origin(for: size, at: .button(button), visible: screen)
        let tall = SuggestionCardPanel.origin(for: NSSize(width: 360, height: 320), at: .button(button), visible: screen)
        #expect(short == tall)
        #expect(short == NSPoint(x: 926 - 360, y: 234))
    }

    @Test func neverCoversItsWordOrButton() {
        for y in [CGFloat(20), 450, 860] {
            let target = NSRect(x: 700, y: y, width: 40, height: 16)
            for anchor in [SuggestionCardPanel.Anchor.word(target), .button(target)] {
                let card = NSRect(origin: SuggestionCardPanel.origin(for: size, at: anchor, visible: screen), size: size)
                #expect(!card.intersects(target), "\(anchor)")
                #expect(screen.contains(card), "\(anchor)")
            }
        }
    }
}

/// How a suggestion reads in a menu.
@MainActor
struct SuggestionMenuTitleTests {
    @Test(arguments: [("the", "teh → the"), ("", "Remove “teh”"), (nil, "teh: Word order")] as [(String?, String)])
    func title(replacement: String?, expected: String) {
        let suggestion = WritingSuggestion(kind: .correctness, title: "Word order.", explanation: "", original: "teh", replacement: replacement,
                                           range: NSRange(location: 0, length: 3))
        #expect(SystemWritingAssistant.menuTitle(suggestion) == expected)
    }
}

/// A field across two displays: the button stays on the one it was dropped on.
struct ButtonPlacementScreenTests {
    private let left = (frame: CGRect(x: 0, y: 0, width: 1000, height: 800), visible: CGRect(x: 0, y: 0, width: 1000, height: 775))
    private let right = (frame: CGRect(x: 1000, y: 0, width: 1000, height: 800), visible: CGRect(x: 1000, y: 0, width: 1000, height: 775))

    @Test func staysOnTheScreenItFallsOn() {
        let field = CGRect(x: 800, y: 100, width: 900, height: 400)
        #expect(ButtonPlacement.standard.origin(in: field, size: 26, screens: [left, right]) == CGPoint(x: 1668, y: 106))
        let atLeft = ButtonPlacement(fromRight: false, fromTop: false, x: 6, y: 6)
        #expect(atLeft.origin(in: field, size: 26, screens: [left, right]) == CGPoint(x: 806, y: 106))
    }

    @Test func offEveryScreenItGoesToTheOneShowingTheField() {
        let field = CGRect(x: 1200, y: -300, width: 500, height: 600)   // its bottom is below the display
        #expect(ButtonPlacement.standard.origin(in: field, size: 26, screens: [left, right]) == CGPoint(x: 1668, y: 0))
    }
}

struct RewriteEdgesTests {
    @Test(arguments: [("First one.\n", "First two.", "First two.\n"), (" there ", "here", " here "), ("a", "b", "b"), ("\n\nHi\u{301} \n", "Yo", "\n\nYo \n"), ("  ", "x", "x")])
    func keepsTheSelectionsOwnSpaces(text: String, output: String, expected: String) {
        #expect(WritingEngine.withEdges(of: text, around: output) == expected)
    }
}

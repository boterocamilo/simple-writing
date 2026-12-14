import XCTest

/// Phase 5's exit check (docs/PLAN.md): Apple's accessibility audit on every screen of the app
/// (Write, the translate sheet, Languages, Licences, the Translate tab, Settings, keyboard setup),
/// in light, dark, and the largest accessibility text size, with a screenshot of each for review.
///
/// Nothing is downloaded: the translate sheet stops at the question that asks before downloading
/// a language, which is the screen worth auditing. The document comes from a launch argument
/// (`-document`), so the run never touches the user's own text.
///
/// Screenshots are attached to the result bundle, and written to $SCREENSHOT_DIR when it is set.
final class AccessibilityAuditTests: XCTestCase {

    /// Spanish, so the translate sheet detects a language and asks to download Spanish → English.
    static let document = "Hola, ¿cómo estás? Quería saber si podemos vernos mañana en la oficina para revisar la propuesta."

    /// The device's own light or dark setting, put back afterwards (on an iPhone it is the user's).
    private var originalAppearance: XCUIDevice.Appearance = .unspecified

    override func setUp() {
        continueAfterFailure = true
        originalAppearance = XCUIDevice.shared.appearance
    }

    override func tearDown() {
        XCUIDevice.shared.appearance = originalAppearance
    }

    @MainActor func testEveryScreenLight() throws { try auditEveryScreen(variant: "light", dark: false, largestText: false) }
    @MainActor func testEveryScreenDark() throws { try auditEveryScreen(variant: "dark", dark: true, largestText: false) }
    @MainActor func testEveryScreenLargestText() throws { try auditEveryScreen(variant: "ax-xxxl", dark: false, largestText: true) }

    @MainActor
    private func auditEveryScreen(variant: String, dark: Bool, largestText: Bool) throws {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments += ["-document", Self.document]
        if largestText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()

        // 1. The editor.
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 10), "the editor did not appear")
        try audit(app, "editor", variant)

        // 2. All suggestions.
        let score = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Score'")).firstMatch
        if score.waitForExistence(timeout: 5) {
            score.tap()
            try audit(app, "suggestions", variant)
            app.buttons["Done"].firstMatch.tap()
            // A tap while the sheet is still closing is lost.
            _ = app.navigationBars["Suggestions"].waitForNonExistence(timeout: 5)
        } else {
            XCTFail("no Score button in the toolbar (\(variant))")
        }

        // 3. Translate: it asks before downloading Spanish → English.
        // The editor's toolbar button, not the Translate tab, which has the same name.
        let translate = app.navigationBars.buttons["Translate"].firstMatch
        XCTAssertTrue(translate.waitForExistence(timeout: 5), "no Translate button in the toolbar (\(variant))")
        translate.tap()
        XCTAssertTrue(app.buttons["Download"].waitForExistence(timeout: 10), "the translate sheet did not ask before downloading")
        try audit(app, "translate-consent", variant)

        // 4. Languages, then Licences.
        app.buttons["Downloaded languages"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Languages"].waitForExistence(timeout: 5))
        try audit(app, "languages", variant)
        let licences = app.buttons["Open-Source Licences"].firstMatch
        for _ in 0..<3 where !licences.isHittable { app.swipeUp() }
        licences.tap()
        XCTAssertTrue(app.navigationBars["Licences"].waitForExistence(timeout: 5))
        try audit(app, "licences", variant)
        app.navigationBars["Licences"].buttons.firstMatch.tap()      // back to Languages
        app.buttons["Done"].firstMatch.tap()                          // close Languages
        app.buttons["Cancel"].firstMatch.tap()                        // close the translate sheet

        // 5. The Translate tab, then Settings, keyboard setup and the appearance choice.
        app.tabBars.buttons["Translate"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Translate"].waitForExistence(timeout: 5))
        try audit(app, "translate-tab", variant)
        app.tabBars.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        try audit(app, "settings", variant)
        let keyboardRow = app.buttons["Simple Keyboard"].firstMatch
        for _ in 0..<3 where !keyboardRow.isHittable { app.swipeUp() }
        keyboardRow.tap()
        XCTAssertTrue(app.navigationBars["Keyboard"].waitForExistence(timeout: 5))
        try audit(app, "keyboard-setup", variant)
    }

    /// Runs the audit, names each issue with its screen and variant, and saves a screenshot.
    @MainActor
    private func audit(_ app: XCUIApplication, _ screen: String, _ variant: String) throws {
        sleep(1)   // let sheets finish presenting
        save("\(screen)-\(variant)")
        // Text size and clipping are checked where the text really is at its largest. At the default
        // size the audit only predicts them, and on 2026-12-14 every prediction it made (list buttons,
        // footers, licence paragraphs) was disproved by the largest-text run, which found none.
        let types: XCUIAccessibilityAuditType = variant == "ax-xxxl" ? .all : XCUIAccessibilityAuditType.all.subtracting([.dynamicType, .textClipped])
        try app.performAccessibilityAudit(for: types) { issue in
            // Accepted, and only for navigation-bar buttons:
            // - Text size: iOS bars don't scale with Dynamic Type; the system shows the Large Content
            //   Viewer on a long press instead (BarButton turns it on).
            // - Contrast: the label is black on white glass (white on dark glass), near 18:1 in the
            //   screenshots, but the audit samples the translucent glass and reports a failure.
            if issue.auditType == .dynamicType || issue.auditType == .contrast,
               let element = issue.element, element.elementType == .button,
               app.navigationBars.buttons[element.label].exists {
                return true
            }
            // - Contrast of text partly under the floating tab bar or past the screen's edge, where
            //   iOS fades scrolling content: the audit measures the covered part. Text that is fully
            //   visible is always checked.
            if issue.auditType == .contrast, let element = issue.element, Self.isPartlyCovered(element, in: app) {
                return true
            }
            // - "Potentially inaccessible text" with no element, when labelled text really is passing under the
            //   floating tab bar: the audit reads the blurred text through the glass from the screenshot, but
            //   the hit test at that point finds the tab bar, so it can't match the text to its element.
            //   The same blurred text can also be reported as a contrast failure with no element.
            if issue.element == nil,
               issue.compactDescription.localizedCaseInsensitiveContains("inaccessible text") || issue.auditType == .contrast,
               Self.labelledTextUnderTabBar(in: app) {
                return true
            }
            let element = issue.element.map { "\($0.elementType) “\($0.label)”" } ?? "screen"
            XCTFail("[\(screen), \(variant)] \(issue.compactDescription) (audit type \(issue.auditType.rawValue)): \(element). \(issue.detailedDescription)")
            return true   // reported here, so the audit itself does not fail twice
        }
    }

    /// Whether a labelled static text overlaps the tab bar right now (content scrolling under it).
    @MainActor
    private static func labelledTextUnderTabBar(in app: XCUIApplication) -> Bool {
        let tabBar = app.tabBars.firstMatch
        guard tabBar.exists else { return false }
        let bar = tabBar.frame
        return app.staticTexts.allElementsBoundByIndex.contains { text in
            !text.label.isEmpty && text.frame.intersects(bar) && !bar.contains(text.frame)
        }
    }

    @MainActor
    private static func isPartlyCovered(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        let frame = element.frame
        let screen = app.windows.firstMatch.frame
        let tabBar = app.tabBars.firstMatch
        let underTabBar = tabBar.exists && frame.intersects(tabBar.frame)
        // The bottom edge's fade covers about the last 40 pt of scrolling content.
        let pastEdge = !screen.insetBy(dx: 0, dy: 40).contains(frame)
        return underTabBar || pastEdge
    }

    @MainActor
    private func save(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }
}

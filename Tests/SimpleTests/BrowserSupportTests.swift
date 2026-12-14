import Foundation
import Testing
@testable import Simple
@testable import SimpleCore

@MainActor
@Suite struct BrowserSupportTests {
    @Test(arguments: ["org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "app.zen-browser.zen", "net.waterfox.waterfox"])
    func firefoxAndItsForksAreBrowsersThatNeedTheFlag(bundleID: String) {
        #expect(SystemWritingAssistant.browserKind(bundleID: bundleID) == .gecko)
        #expect(SystemWritingAssistant.needsEnhancedUserInterface(bundleID: bundleID))
    }

    @Test(arguments: ["company.thebrowser.dia", "com.openai.atlas", "ai.perplexity.comet", "org.chromium.Thorium", "com.google.Chrome.canary"])
    func newerChromiumBrowsersCount(bundleID: String) {
        #expect(SystemWritingAssistant.browserKind(bundleID: bundleID) == .chromium)
    }

    @Test func safariAndOrionAreBrowsersWithoutTheFlag() {
        #expect(SystemWritingAssistant.browserKind(bundleID: "com.apple.Safari") == .webkit)
        #expect(SystemWritingAssistant.browserKind(bundleID: "com.kagi.kagimacOS") == .webkit)
        #expect(!SystemWritingAssistant.needsEnhancedUserInterface(bundleID: "com.apple.Safari"))
    }

    @Test func otherAppsAreNotBrowsers() {
        #expect(SystemWritingAssistant.browserKind(bundleID: "com.tinyspeck.slackmacgap") == nil)
        #expect(SystemWritingAssistant.browserKind(bundleID: "org.mozillaish.app") == nil)
    }

    @Test func browserChromeOutsideTheToolbarIsSkipped() {
        // Arc's sidebar address field: a single-line field that reaches the window without meeting a page.
        #expect(SystemWritingAssistant.isAddressOrSearchField(role: "AXTextField", subrole: nil, inBrowser: true,
                                                              ancestorRoles: ["AXGroup", "AXSplitGroup", "AXWindow"]))
        // A field on a web page: the walk stops at the web area, so it never reaches the window.
        #expect(!SystemWritingAssistant.isAddressOrSearchField(role: "AXTextField", subrole: nil, inBrowser: true,
                                                               ancestorRoles: ["AXGroup", "AXGroup"]))
        // Outside browsers a dialog's field stays checkable.
        #expect(!SystemWritingAssistant.isAddressOrSearchField(role: "AXTextField", subrole: nil,
                                                               ancestorRoles: ["AXGroup", "AXSheet", "AXWindow"]))
    }
}

@MainActor
@Suite struct LongFieldWindowTests {
    @Test func shortFieldsAreCheckedWhole() {
        let text = "Short text." as NSString
        #expect(SystemWritingAssistant.checkWindow(in: text, around: 3) == NSRange(location: 0, length: text.length))
    }

    @Test func longFieldsAreCheckedAroundTheCaretInWholeParagraphs() {
        let paragraph = String(repeating: "word ", count: 199) + "end.\n"   // 1,000 units
        let text = String(repeating: paragraph, count: 30) as NSString        // 30,000 units
        let window = SystemWritingAssistant.checkWindow(in: text, around: 15_500)
        #expect(window.length <= WritingEngine.maxLength)
        #expect(window.length >= 8_000)
        #expect(NSLocationInRange(15_500, window))
        #expect(window.location % 1_000 == 0)              // starts at a paragraph
        #expect(NSMaxRange(window) % 1_000 == 0)           // ends after one
    }

    @Test func theWindowNeverSplitsACharacter() {
        let text = (String(repeating: "😀", count: 12_000)) as NSString    // 24,000 units, all surrogate pairs
        let window = SystemWritingAssistant.checkWindow(in: text, around: 9_001)
        #expect(window.location % 2 == 0 && window.length % 2 == 0)
    }

    @Test func shiftedSuggestionsKeepEverythingButTheirPlace() {
        let suggestion = WritingSuggestion(kind: .correctness, title: "Spelling", explanation: "x", original: "teh",
                                           replacement: "the", range: NSRange(location: 4, length: 3), isSpelling: true)
        let moved = suggestion.shifted(by: 100)
        #expect(moved.range == NSRange(location: 104, length: 3))
        #expect(moved.original == "teh" && moved.replacement == "the" && moved.isSpelling && moved.job == .spelling)
    }
}

@MainActor
@Suite struct PasteKeyTests {
    @Test func theVKeyIsFoundInTheCurrentLayout() {
        // Whatever the layout, some key types "v" (on QWERTY it is key 9).
        #expect(SystemWritingAssistant.keyCode(producing: "v") != nil)
    }
}

@MainActor
@Suite struct LongParagraphWindowTests {
    @Test func oneHugeParagraphIsCutBetweenWords() {
        let text = String(repeating: "abcdefg ", count: 4_000) as NSString   // 32,000 units, no newline
        let window = SystemWritingAssistant.checkWindow(in: text, around: 16_003)
        #expect(window.location == 0 || text.character(at: window.location - 1) == 32)
        #expect(NSMaxRange(window) == text.length || text.character(at: NSMaxRange(window)) == 32)
        #expect(window.length <= WritingEngine.maxLength)
    }

    @Test func cefAppsAreNotBrowsers() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("CEF-\(UUID()).app")
        let frameworks = app.appendingPathComponent("Contents/Frameworks")
        try FileManager.default.createDirectory(at: frameworks.appendingPathComponent("Chromium Embedded Framework.framework"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: app) }
        #expect(SystemWritingAssistant.browserKind(bundleID: "com.spotify.client", bundleURL: app) == nil)
    }
}

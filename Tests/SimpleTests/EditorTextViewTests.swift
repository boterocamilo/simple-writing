import AppKit
import Testing
@testable import Simple

/// Accept, Replace and New Document edit the Mac editor through `replaceChanged`, so they can be
/// undone and the caret stays put (review finding, 2026-12-14).
@Suite @MainActor struct EditorTextViewTests {
    func editor(_ text: String) -> NSTextView {
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        view.allowsUndo = true
        view.string = text
        return view
    }

    @Test func onlyTheChangedWordIsReplacedAndTheCaretStays() {
        let view = editor("I wanted to recieve your feedback.")
        view.setSelectedRange(NSRange(location: 33, length: 0))   // after "feedback"
        EditorTextView.replaceChanged(in: view, with: "I wanted to receive your feedback.")
        #expect(view.string == "I wanted to receive your feedback.")
        #expect(view.selectedRange().location == 33, "the caret moved")
    }

    @Test func theEditCanBeUndone() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        let view = editor("Hola amigo")
        window.contentView = view
        EditorTextView.replaceChanged(in: view, with: "Hola, amigo")
        #expect(view.string == "Hola, amigo")
        let undo = try #require(view.undoManager)
        #expect(undo.canUndo)
        undo.undo()
        #expect(view.string == "Hola amigo")
    }

    @Test func clearingAndFillingWork() {
        let view = editor("Something")
        EditorTextView.replaceChanged(in: view, with: "")
        #expect(view.string.isEmpty)
        EditorTextView.replaceChanged(in: view, with: "New text")
        #expect(view.string == "New text")
    }
}

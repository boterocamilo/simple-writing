import Foundation
import SimpleCore

/// A text field as a keyboard sees it: only a window of text around the caret, and `adjust(by:)` counted in
/// UTF-16 units or in user-perceived characters, like the hosts the keyboard meets.
@MainActor
final class FakeTextProxy: TextContextProxy {
    enum Unit { case utf16, characters }

    private(set) var characters: [Character]
    private(set) var caret: Int          // index into `characters`
    var window: Int                      // most characters returned on each side
    var unit: Unit
    /// Hosts like Notes can return nothing at a paragraph start; this models "context stops at a newline".
    var stopsAtNewline = false
    var secure = false
    private(set) var adjustCalls = 0
    /// Characters selected after the caret (0 = no selection).
    var selection = 0

    init(text: String, caret: Int? = nil, window: Int = 40, unit: Unit = .utf16) {
        characters = Array(text)
        self.caret = caret ?? text.count
        self.window = window
        self.unit = unit
    }

    var text: String { String(characters) }
    var contextBefore: String? {
        var slice = Array(characters[max(0, caret - window)..<caret])
        if stopsAtNewline, let newline = slice.lastIndex(of: "\n") { slice = Array(slice[(newline + 1)...]) }
        return slice.isEmpty ? nil : String(slice)
    }
    var contextAfter: String? {
        let start = min(characters.count, caret + selection)
        var slice = Array(characters[start..<min(characters.count, start + window)])
        if stopsAtNewline, let newline = slice.firstIndex(of: "\n") { slice = Array(slice[..<newline]) }
        return slice.isEmpty ? nil : String(slice)
    }
    var selectedText: String? { selection == 0 ? nil : String(characters[caret..<min(characters.count, caret + selection)]) }
    var isSecure: Bool { secure }

    func adjust(by offset: Int) {
        adjustCalls += 1
        var remaining = abs(offset)
        while remaining > 0 {
            if offset > 0, caret < characters.count {
                remaining -= unit == .utf16 ? String(characters[caret]).utf16.count : 1
                caret += 1
            } else if offset < 0, caret > 0 {
                caret -= 1
                remaining -= unit == .utf16 ? String(characters[caret]).utf16.count : 1
            } else { break }
        }
    }
    func insert(_ text: String) {
        if selection > 0 { characters.removeSubrange(caret..<min(characters.count, caret + selection)); selection = 0 }
        characters.insert(contentsOf: Array(text), at: caret)
        caret += text.count
    }
    func deleteBackward() {
        if selection > 0 { characters.removeSubrange(caret..<min(characters.count, caret + selection)); selection = 0; return }
        guard caret > 0 else { return }
        characters.remove(at: caret - 1)
        caret -= 1
    }
}

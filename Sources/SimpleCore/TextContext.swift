import Foundation

/// What a keyboard can do to the host text field. `UITextDocumentProxy` is adapted to this in the keyboard,
/// and tests drive a fake that models the proxy's limited windows and offset units.
@MainActor
public protocol TextContextProxy: AnyObject {
    var contextBefore: String? { get }
    var contextAfter: String? { get }
    var selectedText: String? { get }
    var isSecure: Bool { get }
    func adjust(by offset: Int)
    func insert(_ text: String)
    func deleteBackward()
}

/// The text a keyboard collected, with the caret's position inside it.
public struct TextSnapshot: Equatable, Sendable {
    public var text: String
    /// UTF-16 offset of the caret (or of the start of the selection) in `text`.
    public var caret: Int
    public var selectionLength: Int
    /// True when `text` is only what the proxy returned around the caret, not the whole field.
    public var isPartial: Bool
    public var isSecure: Bool

    public init(text: String, caret: Int, selectionLength: Int = 0, isPartial: Bool = true, isSecure: Bool = false) {
        self.text = text; self.caret = caret; self.selectionLength = selectionLength
        self.isPartial = isPartial; self.isSecure = isSecure
    }

    public static let empty = TextSnapshot(text: "", caret: 0)

    public var utf16Length: Int { (text as NSString).length }
}

public enum TextReading {
    /// One synchronous read of the proxy's context window. Never moves the caret.
    @MainActor
    public static func snapshot(of proxy: TextContextProxy) -> TextSnapshot {
        if proxy.isSecure { return TextSnapshot(text: "", caret: 0, isSecure: true) }
        let before = proxy.contextBefore ?? ""
        let selected = proxy.selectedText ?? ""
        let after = proxy.contextAfter ?? ""
        return TextSnapshot(text: before + selected + after, caret: before.utf16.count, selectionLength: selected.utf16.count)
    }

    /// True when the proxy's current context still matches `snapshot` around the caret, so its ranges can be trusted.
    @MainActor
    public static func isCurrent(_ snapshot: TextSnapshot, in proxy: TextContextProxy) -> Bool {
        let current = Self.snapshot(of: proxy)
        guard !current.isSecure else { return false }
        let ns = snapshot.text as NSString
        guard snapshot.caret <= ns.length else { return false }
        let before = ns.substring(to: snapshot.caret)
        let after = ns.substring(from: min(ns.length, snapshot.caret + snapshot.selectionLength))
        let currentBefore = (current.text as NSString).substring(to: current.caret)
        let currentAfter = (current.text as NSString).substring(from: min(current.utf16Length, current.caret + current.selectionLength))
        return before.hasSuffix(currentBefore) && after.hasPrefix(currentAfter)
    }
}

/// Collects text beyond the proxy's context window by walking the caret with `adjust(by:)`, then restores the caret.
public struct WholeMessageReader: Sendable {
    public static let maxCharacters = 10_000
    public static let timeLimit: TimeInterval = 1.5

    public struct Result: Sendable {
        public var snapshot: TextSnapshot
        public var reachedStart: Bool
        public var reachedEnd: Bool
        public var timedOut: Bool
        public var caretRestored: Bool
        public var moves: Int
    }

    public var maxCharacters: Int
    public var timeLimit: TimeInterval

    public init(maxCharacters: Int = WholeMessageReader.maxCharacters, timeLimit: TimeInterval = WholeMessageReader.timeLimit) {
        self.maxCharacters = maxCharacters; self.timeLimit = timeLimit
    }

    /// `settle` waits for the host to publish its new context after a caret move (about 30 ms in a real app).
    @MainActor
    public func collect(from proxy: TextContextProxy, now: () -> Date = Date.init, settle: () async -> Void) async -> Result {
        let start = now()
        let initial = TextReading.snapshot(of: proxy)
        guard !initial.isSecure, initial.selectionLength == 0 else {
            // A selection would be lost by moving the caret, so only the context window is used.
            return Result(snapshot: initial, reachedStart: false, reachedEnd: false, timedOut: false, caretRestored: true, moves: 0)
        }
        let before0 = proxy.contextBefore ?? ""
        let after0 = proxy.contextAfter ?? ""
        var prefix = before0
        var suffix = after0
        var moves = 0
        var reachedStart = before0.isEmpty
        var reachedEnd = after0.isEmpty
        var timedOut = false
        func budgetLeft() -> Bool {
            if now().timeIntervalSince(start) > timeLimit { timedOut = true; return false }
            return prefix.utf16.count + suffix.utf16.count < maxCharacters
        }

        // Backwards: jump over the chunk just read; the proxy then returns the text before that.
        var chunk = before0
        while !chunk.isEmpty, budgetLeft() {
            let step = chunk.utf16.count
            proxy.adjust(by: -step); moves -= step
            await settle()
            var next = proxy.contextBefore ?? ""
            if next.isEmpty {
                // Many hosts return nothing at a paragraph start. Step over one character and look again.
                let afterBefore = proxy.contextAfter
                proxy.adjust(by: -1)
                await settle()
                let stepped = proxy.contextBefore ?? ""
                let movedAfter = proxy.contextAfter
                if !stepped.isEmpty || movedAfter != afterBefore {
                    moves -= 1
                    let crossed = movedAfter?.first.map(String.init) ?? "\n"
                    prefix = stepped + crossed + prefix
                    chunk = stepped
                    if stepped.isEmpty { reachedStart = true }
                    continue
                }
                reachedStart = true
                break
            }
            prefix = next + prefix
            chunk = next
            next = ""
        }
        if moves != 0 { proxy.adjust(by: -moves); moves = 0; await settle() }

        // Forwards, the same way.
        chunk = after0
        while !chunk.isEmpty, budgetLeft() {
            let step = chunk.utf16.count
            proxy.adjust(by: step); moves += step
            await settle()
            let next = proxy.contextAfter ?? ""
            if next.isEmpty {
                let beforeBefore = proxy.contextBefore
                proxy.adjust(by: 1)
                await settle()
                let stepped = proxy.contextAfter ?? ""
                let movedBefore = proxy.contextBefore
                if !stepped.isEmpty || movedBefore != beforeBefore {
                    moves += 1
                    let crossed = movedBefore?.last.map(String.init) ?? "\n"
                    suffix += crossed + stepped
                    chunk = stepped
                    if stepped.isEmpty { reachedEnd = true }
                    continue
                }
                reachedEnd = true
                break
            }
            suffix += next
            chunk = next
        }
        if moves != 0 { proxy.adjust(by: -moves); moves = 0; await settle() }

        var restored = (proxy.contextBefore ?? "") == before0
        if !restored { restored = await repairCaret(proxy, before: before0, after: after0, settle: settle) }
        let snapshot = TextSnapshot(text: prefix + suffix, caret: prefix.utf16.count, isPartial: !(reachedStart && reachedEnd))
        return Result(snapshot: snapshot, reachedStart: reachedStart, reachedEnd: reachedEnd, timedOut: timedOut, caretRestored: restored, moves: 0)
    }
}

extension WholeMessageReader {
    /// When the host counted offsets differently from us (emoji) or clamped a move at an end of the text, the
    /// caret can come back a few characters off. Work out the shift from the text around it, move once, and keep
    /// the move only if the text before the caret then matches what it was.
    @MainActor
    func repairCaret(_ proxy: TextContextProxy, before: String, after: String, settle: () async -> Void) async -> Bool {
        let nowBefore = proxy.contextBefore ?? ""
        let nowAfter = proxy.contextAfter ?? ""
        var shift = 0
        if !after.isEmpty, nowAfter.count > after.count, nowAfter.hasSuffix(after) { shift = nowAfter.count - after.count }
        else if !before.isEmpty, nowBefore.count > before.count, nowBefore.hasSuffix(before) { shift = -(nowBefore.count - before.count) }
        guard shift != 0 else { return false }
        proxy.adjust(by: shift)
        await settle()
        if (proxy.contextBefore ?? "") == before { return true }
        proxy.adjust(by: -shift)
        await settle()
        return false
    }
}

/// Applies a fix through the proxy: caret to the end of the wrong range, delete it, type the replacement, caret back.
public struct FixApplier: Sendable {
    public enum Outcome: Equatable, Sendable {
        case applied
        /// The text no longer matched, or the proxy's offsets did not line up. Nothing was changed.
        case skipped(String)
    }

    /// The units a host uses for `adjustTextPosition`: UTF-16 units, or user-perceived characters.
    enum Unit: CaseIterable { case utf16, characters }

    public init() {}

    @MainActor
    public func apply(_ issue: ReviewIssue, in snapshot: TextSnapshot, using proxy: TextContextProxy, settle: () async -> Void) async -> Outcome {
        guard let replacement = issue.replacement else { return .skipped("No replacement") }
        let ns = snapshot.text as NSString
        guard NSMaxRange(issue.range) <= ns.length, ns.substring(with: issue.range) == issue.original else { return .skipped("Text changed") }
        if snapshot.selectionLength > 0 {
            // The host has text selected (Notes often selects a word). When the selection is exactly the wrong word,
            // typing the fix replaces it; any other selection is left alone rather than deleted.
            guard snapshot.caret == issue.range.location, snapshot.selectionLength == issue.range.length,
                  proxy.selectedText == issue.original, TextReading.isCurrent(snapshot, in: proxy) else {
                return .skipped("Text is selected; tap in the text, then try again")
            }
            if replacement.isEmpty { proxy.deleteBackward() } else { proxy.insert(replacement) }
            return .applied
        }
        guard TextReading.isCurrent(snapshot, in: proxy) else { return .skipped("Text changed") }

        let end = NSMaxRange(issue.range)
        let caret = min(snapshot.caret, ns.length)
        let newText = ns.replacingCharacters(in: issue.range, with: replacement) as NSString
        let newEnd = end + issue.lengthDelta
        let newCaret = IssueShift.caretAfterFix(caret, fixed: issue)

        for unit in Unit.allCases {
            let toEnd = Self.signedDistance(from: caret, to: end, in: ns, unit: unit)
            let back = Self.signedDistance(from: newEnd, to: newCaret, in: newText, unit: unit)
            if unit == .characters, toEnd == Self.signedDistance(from: caret, to: end, in: ns, unit: .utf16),
               back == Self.signedDistance(from: newEnd, to: newCaret, in: newText, unit: .utf16) { continue }   // same as the first try
            if toEnd != 0 { proxy.adjust(by: toEnd); await settle() }
            // Guard: the text before the caret must now end with the wrong word.
            if await endsWith(issue.original, expectedBefore: ns.substring(to: end), proxy: proxy, settle: settle) {
                for _ in 0..<issue.original.count { proxy.deleteBackward() }
                if !replacement.isEmpty { proxy.insert(replacement) }
                if back != 0 { proxy.adjust(by: back); await settle() }
                return .applied
            }
            if toEnd != 0 { proxy.adjust(by: -toEnd); await settle() }
        }
        return .skipped("Couldn't line up with the text")
    }

    /// Offset to move the caret from UTF-16 position `from` to `to`, counted in the host's `unit`.
    private static func signedDistance(from: Int, to: Int, in text: NSString, unit: Unit) -> Int {
        let low = max(0, min(from, to, text.length)), high = min(text.length, max(from, to))
        let slice = text.substring(with: NSRange(location: low, length: high - low))
        let size = unit == .utf16 ? slice.utf16.count : slice.count
        return to >= from ? size : -size
    }

    @MainActor
    private func endsWith(_ word: String, expectedBefore: String, proxy: TextContextProxy, settle: () async -> Void) async -> Bool {
        if Self.matches(proxy.contextBefore ?? "", word: word, expectedBefore: expectedBefore) { return true }
        await settle()
        return Self.matches(proxy.contextBefore ?? "", word: word, expectedBefore: expectedBefore)
    }

    /// The text before the caret must end with the wrong word, and the characters before the word must agree with
    /// what the snapshot had there (up to 24 of them), so a repeated word elsewhere cannot be mistaken for it.
    public static func matches(_ current: String, word: String, expectedBefore: String) -> Bool {
        guard current.hasSuffix(word) else { return false }
        let k = min(current.count, expectedBefore.count, max(word.count + 24, 24))
        return current.suffix(k) == expectedBefore.suffix(k)
    }
}

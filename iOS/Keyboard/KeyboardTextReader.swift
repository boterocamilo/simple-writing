import UIKit
import SimpleCore

/// Adapts the host field's `UITextDocumentProxy` to the keyboard-independent `TextContextProxy`.
@MainActor
final class ProxyAdapter: TextContextProxy {
    private let provider: () -> UITextDocumentProxy

    init(_ provider: @escaping () -> UITextDocumentProxy) { self.provider = provider }

    var contextBefore: String? { provider().documentContextBeforeInput }
    var contextAfter: String? { provider().documentContextAfterInput }
    var selectedText: String? { provider().selectedText }
    var isSecure: Bool { provider().isSecureTextEntry ?? false }
    func adjust(by offset: Int) { provider().adjustTextPosition(byCharacterOffset: offset) }
    func insert(_ text: String) { provider().insertText(text) }
    func deleteBackward() { provider().deleteBackward() }
}

/// Reads the text around the caret when the keyboard appears and after the text changes (debounced, never on the
/// keystroke), and collects the whole message on request. It never moves the caret by itself.
@MainActor
final class KeyboardTextReader {
    static let debounce: Duration = .milliseconds(400)
    /// How long the host needs to publish its new context after the caret moves.
    static let settleDelay: Duration = .milliseconds(40)

    let proxy: ProxyAdapter
    var onSnapshot: ((TextSnapshot) -> Void)?
    private(set) var isCollecting = false
    private var task: Task<Void, Never>?
    private var quietUntil = ContinuousClock.now

    init(proxy: ProxyAdapter) { self.proxy = proxy }

    /// Reads once after the debounce. Later calls restart the wait.
    func scheduleRead(after delay: Duration = KeyboardTextReader.debounce) {
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: delay)
            // Our own edits are still settling: wait them out instead of dropping the read, so the last keystroke is checked.
            if let self, ContinuousClock.now < self.quietUntil { try? await Task.sleep(until: self.quietUntil, clock: .continuous) }
            guard let self, !Task.isCancelled, !self.isCollecting else { return }
            self.onSnapshot?(self.readNow())
        }
    }

    func cancel() { task?.cancel() }

    /// Ignore reads for a moment: our own edits and caret moves fire `textDidChange` too.
    func stayQuiet(for duration: Duration = .milliseconds(600)) {
        quietUntil = ContinuousClock.now.advanced(by: duration)
    }

    func readNow() -> TextSnapshot {
        let started = ContinuousClock.now
        let snapshot = TextReading.snapshot(of: proxy)
        let micros = (ContinuousClock.now - started).components.attoseconds / 1_000_000_000_000
        KeyboardLog.reader.info("read \(snapshot.utf16Length) chars, caret \(snapshot.caret), secure \(snapshot.isSecure), \(micros) us")
        return snapshot
    }

    /// Walks the caret to collect text beyond the context window (at most 10,000 characters and 1.5 s),
    /// then restores the caret. Only runs when the user asks.
    func collectWholeMessage() async -> WholeMessageReader.Result {
        isCollecting = true
        task?.cancel()
        let started = ContinuousClock.now
        let memoryBefore = KeyboardLog.freeMemoryMB
        let result = await WholeMessageReader().collect(from: proxy, settle: { try? await Task.sleep(for: Self.settleDelay) })
        isCollecting = false
        stayQuiet()
        let millis = Int((ContinuousClock.now - started).components.attoseconds / 1_000_000_000_000_000)
        KeyboardLog.reader.info("whole message \(result.snapshot.utf16Length) chars in \(millis) ms, start \(result.reachedStart), end \(result.reachedEnd), timed out \(result.timedOut), caret restored \(result.caretRestored), free \(memoryBefore) MB before")
        return result
    }
}

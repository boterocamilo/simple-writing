import UIKit
import SimpleCore

/// The issues found in the text the keyboard collected, which of them the user has settled, and how to apply a fix.
/// Fixes go through the proxy; the remaining ranges move by the change in length.
@MainActor
final class ReviewSession {
    private(set) var snapshot = TextSnapshot.empty
    private(set) var report = CheckReport()
    private var found: [ReviewIssue] = []
    private var ignored: Set<String> = []
    private(set) var failures: [UUID: String] = [:]
    /// Issues in the batch when review opened, and how many are settled (accepted or ignored) since.
    private(set) var total = 0
    private(set) var settled = 0

    /// How long after a keystroke the word at the cursor counts as still being typed.
    static let typingWindow: Duration = .milliseconds(1_200)
    /// The last key the user typed; nil before any. Review mode and an idle keyboard check the word at the cursor too.
    var lastKeystroke: ContinuousClock.Instant?
    /// In review mode nothing is being typed, so the word at the cursor is never held back (it was hiding "Thursda"
    /// when the cursor sat right after it, with no re-render once the typing window ended).
    var isReviewing = false
    /// Debug builds: time from the start of a check to each layer's result, e.g. "spelling 18 ms".
    var layerTimes: [String] = []

    /// What the user should see: not ignored, and not a word the cursor may still be typing.
    var issues: [ReviewIssue] {
        found.filter { !ignored.contains($0.ignoreKey) && !isWordInProgress($0) }
    }

    /// The fix offered in the bar: the one with a replacement closest to the caret.
    var topFix: ReviewIssue? {
        issues.filter { $0.replacement != nil && failures[$0.id] == nil }
            .min { abs(NSMaxRange($0.range) - snapshot.caret) < abs(NSMaxRange($1.range) - snapshot.caret) }
    }

    func update(snapshot: TextSnapshot, report: CheckReport) {
        self.snapshot = snapshot
        self.report = report
        found = report.issues
        failures = failures.filter { id, _ in report.issues.contains { $0.id == id } }
    }

    /// Same text, new caret: the issues' ranges still hold.
    func moveCaret(to snapshot: TextSnapshot) { self.snapshot = snapshot }

    /// New findings arrived while reviewing (the deferred layer): the batch grows, progress stays truthful.
    func refreshTotal() { total = settled + issues.count }

    func beginReview() {
        total = issues.count
        settled = 0
        failures = [:]
    }

    /// Ignores last for one review: reopening the keyboard shows everything again. Nothing on screen lists what is
    /// ignored, so carrying them over silently hid cards in later reviews.
    func resetIgnored() { ignored.removeAll() }

    /// Debug: findings the reviewer is not showing, and why.
    var hiddenSummary: String {
        let ignoredCount = found.filter { ignored.contains($0.ignoreKey) }.count
        let typing = found.filter { !ignored.contains($0.ignoreKey) && isWordInProgress($0) }.count
        var parts: [String] = []
        if ignoredCount > 0 { parts.append("\(ignoredCount) ignored") }
        if typing > 0 { parts.append("\(typing) being typed") }
        return parts.isEmpty ? "" : "hidden: " + parts.joined(separator: ", ")
    }

    func ignore(_ issue: ReviewIssue) {
        ignored.insert(issue.ignoreKey)
        settled += 1
    }

    /// Applies one fix through the proxy. On success the snapshot and the other issues are updated.
    func accept(_ issue: ReviewIssue, reader: KeyboardTextReader) async -> FixApplier.Outcome {
        let started = ContinuousClock.now
        let outcome = await FixApplier().apply(issue, in: snapshot, using: reader.proxy, settle: { try? await Task.sleep(for: KeyboardTextReader.settleDelay) })
        reader.stayQuiet()
        let millis = Int((ContinuousClock.now - started).components.attoseconds / 1_000_000_000_000_000)
        switch outcome {
        case .applied:
            let ns = snapshot.text as NSString
            // A fix that replaced the host's selection leaves the caret after the replacement.
            let caret = snapshot.selectionLength > 0
                ? issue.range.location + ((issue.replacement ?? issue.original) as NSString).length
                : IssueShift.caretAfterFix(snapshot.caret, fixed: issue)
            snapshot = TextSnapshot(text: ns.replacingCharacters(in: issue.range, with: issue.replacement ?? issue.original),
                                    caret: caret, isPartial: snapshot.isPartial)
            found = IssueShift.afterFix(found, fixed: issue)
            settled += 1
            KeyboardLog.apply.info("applied \(issue.kind.rawValue, privacy: .public) fix from \(String(describing: issue.source), privacy: .public) in \(millis) ms")
        case .skipped(let reason):
            failures[issue.id] = "Couldn't apply: \(reason.lowercased())."
            KeyboardLog.apply.notice("skipped fix: \(reason, privacy: .public), \(millis) ms")
        }
        return outcome
    }

    private func isWordInProgress(_ issue: ReviewIssue) -> Bool {
        guard !isReviewing, let lastKeystroke, ContinuousClock.now - lastKeystroke < Self.typingWindow else { return false }
        guard NSMaxRange(issue.range) == snapshot.caret, snapshot.selectionLength == 0, snapshot.caret > 0 else { return false }
        let ns = snapshot.text as NSString
        guard snapshot.caret <= ns.length else { return false }
        let last = ns.substring(with: NSRange(location: snapshot.caret - 1, length: 1))
        return last.first?.isLetter ?? false
    }

    /// The engines that ran, and in debug builds the free memory.
    var footer: String {
        var text = report.footer
        #if DEBUG
        text += " · \(KeyboardLog.freeMemoryMB) MB free"
        if !layerTimes.isEmpty { text += " · " + layerTimes.joined(separator: ", ") }
        if !hiddenSummary.isEmpty { text += " · " + hiddenSummary }
        #endif
        return text
    }
}

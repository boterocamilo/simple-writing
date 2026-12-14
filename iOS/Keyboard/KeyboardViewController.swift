import UIKit
import SimpleCore

/// The Simple keyboard. It reads the text around the cursor, finds spelling, grammar and style issues on the device,
/// shows the top fix above the keys, and opens a review mode with one card per issue. It never asks for Full Access,
/// so iOS keeps it off the network.
final class KeyboardViewController: UIInputViewController {
    /// Longest stretch of text rewritten at once; keeps the model within its context window.
    private static let window = 1_000
    private static let keysHeight: CGFloat = 44 + 216

    private let bar = SuggestionBar()
    private let keys = KeysView()
    private let rewritePanel = RewritePanel()
    private let reviewPanel = ReviewPanel()
    private var heightConstraint: NSLayoutConstraint?

    private var shift: ShiftState = .on
    private var lastShiftTap = Date.distantPast
    private var lastSpaceTap = Date.distantPast

    private lazy var reader = KeyboardTextReader(proxy: ProxyAdapter { [unowned self] in self.textDocumentProxy })
    private let session = ReviewSession()
    private var checkTask: Task<Void, Never>?
    private var lastCheckedText: String?
    private var isChecking = false
    private var isApplying = false
    /// A report arrived (or a read was dropped) while a fix was being applied, so the text must be checked again.
    private var needsRecheck = false
    private var isReviewing = false
    private var resetReviewOnReport = false
    /// The reviewer opened with the keyboard and is waiting for its first report; reads still reach the checker.
    private var awaitingFirstReport = false
    private var lastFitWidth: CGFloat = 0
    private var idleTask: Task<Void, Never>?
    /// Re-check after a fix, once taps settle.
    private var recheckTask: Task<Void, Never>?
    static let recheckDelay: Duration = .milliseconds(400)

    private var rewriteTarget: (range: NSRange, original: String, context: String)?
    private var rewriteResult: String?
    private var rewriteTone: WritingTone = .professional
    private var rewriteTask: Task<Void, Never>?

    private var before: String { textDocumentProxy.documentContextBeforeInput ?? "" }

    override func viewDidLoad() {
        super.viewDidLoad()
        keys.inputController = self
        keys.onAction = { [weak self] in self?.handle($0) }
        bar.onRewrite = { [weak self] in self?.openRewrite() }
        bar.onTopFix = { [weak self] issue in self?.applyFromBar(issue) }
        bar.onIgnore = { [weak self] issue in
            guard let self else { return }
            self.session.ignore(issue)
            self.showBar()
        }
        bar.onIssues = { [weak self] in self?.openReview() }
        reader.onSnapshot = { [weak self] in
            guard let self, !self.isReviewing || self.awaitingFirstReport else { return }
            self.check($0)
        }
        reviewPanel.isHidden = true
        reviewPanel.onKeys = { [weak self] in self?.closeReview() }
        reviewPanel.onAccept = { [weak self] id in self?.accept(issueID: id) }
        reviewPanel.onAlternative = { [weak self] id, word in self?.accept(issueID: id, choosing: word) }
        reviewPanel.onIgnore = { [weak self] id in self?.ignore(issueID: id) }
        reviewPanel.onFixAll = { [weak self] in self?.fixAll() }
        reviewPanel.onWholeMessage = { [weak self] in self?.checkWholeMessage() }
        reviewPanel.onContentSizeChange = { [weak self] in self?.fitReview() }
        reviewPanel.onChooseLanguage = { [weak self] code in self?.chooseLanguage(code) }
        let languages = Self.userLanguages()
        let checkable = UITextChecker.availableLanguages + ["en"]   // Harper checks English
        Task {
            await KeyboardChecker.shared.setUserLanguages(languages)
            await KeyboardChecker.shared.setCheckableLanguages(checkable)
        }
        rewritePanel.isHidden = true
        rewritePanel.onClose = { [weak self] in self?.closeRewrite() }
        rewritePanel.onRetry = { [weak self] in self?.generateRewrite() }
        rewritePanel.onTone = { [weak self] tone in self?.rewriteTone = tone; self?.generateRewrite() }
        rewritePanel.onAccept = { [weak self] in self?.acceptRewrite() }

        for view in [bar, keys, rewritePanel, reviewPanel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            self.view.addSubview(view)
        }
        let height = view.heightAnchor.constraint(equalToConstant: Self.keysHeight)
        height.priority = .init(999)
        heightConstraint = height
        NSLayoutConstraint.activate([
            height,
            bar.topAnchor.constraint(equalTo: view.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 44),
            keys.topAnchor.constraint(equalTo: bar.bottomAnchor),
            keys.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keys.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keys.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            rewritePanel.topAnchor.constraint(equalTo: keys.topAnchor),
            rewritePanel.leadingAnchor.constraint(equalTo: keys.leadingAnchor),
            rewritePanel.trailingAnchor.constraint(equalTo: keys.trailingAnchor),
            rewritePanel.bottomAnchor.constraint(equalTo: keys.bottomAnchor),
            // The reviewer replaces the bar and the keys and sizes the keyboard to its own content.
            reviewPanel.topAnchor.constraint(equalTo: view.topAnchor),
            reviewPanel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            reviewPanel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            reviewPanel.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        AIWriter.prewarm()
        // Load Harper and pay its first-unknown-word cost now, before the first check needs it.
        Task { await HarperWorker.shared.prewarm() }
    }

    /// Hides the word being typed from the bar for a moment, then shows it if the user paused on a mistake.
    private func noteKeystroke() {
        session.lastKeystroke = .now
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: ReviewSession.typingWindow + .milliseconds(100))
            guard let self, !Task.isCancelled else { return }
            // The word at the cursor stops counting as "being typed": show it wherever results are on screen.
            self.refreshAfterLastLayer()
        }
    }

    /// The last layer finished: the "still checking" line in an empty review must update even when nothing new was found.
    private func refreshAfterLastLayer() {
        if isReviewing { renderReview() } else { showBar() }
    }

    override func viewWillLayoutSubviews() {
        keys.showsGlobe = needsInputModeSwitchKey
        super.viewWillLayoutSubviews()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncWithHost()
        // The reviewer comes first: open it, then read the field (cheap, off the typing path) and check what is there.
        enterReview()
        reader.scheduleRead(after: .milliseconds(50))
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        syncWithHost()
        if !isReviewing { reader.scheduleRead() }
    }

    /// Follows the host field's dark keyboard request, its return-key label and sentence capitalisation.
    private func syncWithHost() {
        let proxy = textDocumentProxy
        let style: UIUserInterfaceStyle = switch proxy.keyboardAppearance {
        case .dark: .dark
        case .light: .light
        default: .unspecified
        }
        // Runs on every keystroke; re-setting the style would redo the trait pass each time.
        if view.overrideUserInterfaceStyle != style { view.overrideUserInterfaceStyle = style }
        keys.returnTitle = switch proxy.returnKeyType {
        case .go: "go"
        case .search, .google, .yahoo: "search"
        case .send: "send"
        case .done: "done"
        case .next: "next"
        case .join: "join"
        default: "return"
        }
        updateAutoCapitalization()
    }

    // MARK: Typing

    private func handle(_ action: KeyAction) {
        noteKeystroke()
        let proxy = textDocumentProxy
        switch action {
        case .insert(let character):
            proxy.insertText(character)
            updateAutoCapitalization()
        case .delete:
            proxy.deleteBackward()
            updateAutoCapitalization()
        case .shift:
            let now = Date()
            if shift == .locked { setShift(.off) }
            else if now.timeIntervalSince(lastShiftTap) < 0.3 { setShift(.locked) }
            else { setShift(shift == .off ? .on : .off) }
            lastShiftTap = now
        case .space:
            let now = Date()
            let text = before
            // Double-tap space ends the sentence, as on the system keyboard.
            if now.timeIntervalSince(lastSpaceTap) < 0.35, text.hasSuffix(" "), let previous = text.dropLast().last, previous.isLetter || previous.isNumber {
                proxy.deleteBackward()
                proxy.insertText(". ")
                lastSpaceTap = .distantPast
            } else {
                proxy.insertText(" ")
                lastSpaceTap = now
            }
            if keys.page != .letters { keys.page = .letters }
            updateAutoCapitalization()
        case .newline:
            proxy.insertText("\n")
            updateAutoCapitalization()
        case .page(let page):
            keys.page = page
        }
        reader.scheduleRead()
    }

    private func setShift(_ state: ShiftState) {
        shift = state
        keys.shift = state
    }

    private func updateAutoCapitalization() {
        guard shift != .locked else { return }
        let text = before
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let startsWord = text.isEmpty || text.last?.isWhitespace == true
        let startsSentence = trimmed.isEmpty || text.hasSuffix("\n") || (text.hasSuffix(" ") && [".", "!", "?"].contains(trimmed.last.map(String.init) ?? ""))
        let capitalize = switch textDocumentProxy.autocapitalizationType ?? .sentences {
        case .allCharacters: true
        case .words: startsWord
        case .sentences: startsSentence
        default: false
        }
        setShift(capitalize ? .on : .off)
    }

    /// System languages, then the languages of the keyboards the user added (a Spanish keyboard
    /// means they write Spanish). Dictation and emoji are not languages.
    static func userLanguages() -> [String] {
        let keyboards = UITextInputMode.activeInputModes.compactMap(\.primaryLanguage)
            .filter { $0 != "dictation" && $0 != "emoji" }
        return Locale.preferredLanguages + keyboards
    }

    /// The user picked the language from the reviewer's label; check the message again in it.
    private func chooseLanguage(_ code: String?) {
        Task { [weak self] in
            await KeyboardChecker.shared.pinLanguage(code)
            guard let self else { return }
            self.recheckTask?.cancel()
            self.run(self.session.snapshot)
        }
    }

    // MARK: Checking

    /// Runs the layered check on a snapshot: fast layers first, Apple Intelligence merged when it arrives.
    private func check(_ snapshot: TextSnapshot) {
        guard !isApplying else { return }
        if snapshot.isSecure || !snapshot.text.contains(where: \.isLetter) {
            checkTask?.cancel()
            isChecking = false
            lastCheckedText = nil
            session.update(snapshot: snapshot, report: CheckReport())
            // Nothing to review (empty or secure field): go straight to the keys.
            if isReviewing { closeReview() } else { showBar() }
            return
        }
        // Same text as the last check: only the caret moved, so ranges stay valid.
        if snapshot.text == lastCheckedText, !isChecking {
            session.moveCaret(to: snapshot)
            if isReviewing { awaitingFirstReport = false; renderReview() } else { showBar() }
            return
        }
        run(snapshot)
    }

    private func run(_ snapshot: TextSnapshot) {
        checkTask?.cancel()
        isChecking = true
        checkTask = Task { [weak self] in
            // Each layer shows its findings as soon as it is done: spelling and rules first, then Harper, then Apple Intelligence.
            let started = ContinuousClock.now
            let instant = await KeyboardChecker.shared.checkInstant(snapshot)
            guard let self, !Task.isCancelled else { return }
            self.session.layerTimes = ["spelling \(KeyboardChecker.ms(since: started)) ms"]
            self.lastCheckedText = snapshot.text
            self.accept(report: instant, for: snapshot)
            var fast = instant
            if instant.harperPending {
                fast = await KeyboardChecker.shared.checkHarper(snapshot, after: instant)
                guard !Task.isCancelled else { return }
                self.session.layerTimes.append("Harper \(KeyboardChecker.ms(since: started)) ms")
                self.accept(report: fast, for: snapshot)
            }
            guard fast.aiPending else { self.isChecking = false; self.refreshAfterLastLayer(); return }
            let full = await KeyboardChecker.shared.checkDeferred(snapshot, after: fast)
            guard !Task.isCancelled else { return }
            self.isChecking = false
            self.session.layerTimes.append("AI \(KeyboardChecker.ms(since: started)) ms" + (full.aiSummary.isEmpty ? "" : " (\(full.aiSummary))"))
            self.accept(report: full, for: snapshot)
            self.refreshAfterLastLayer()
        }
    }

    private func accept(report: CheckReport, for snapshot: TextSnapshot) {
        guard !isApplying else { needsRecheck = true; return }
        session.update(snapshot: snapshot, report: report)
        if isReviewing {
            awaitingFirstReport = false
            if resetReviewOnReport { session.beginReview(); resetReviewOnReport = false } else { session.refreshTotal() }
            renderReview()
        } else {
            showBar()
        }
    }

    private func showBar() {
        guard rewritePanel.isHidden, reviewPanel.isHidden else { return }
        let issues = session.issues
        bar.show(topFix: session.topFix, issues: issues, hasText: session.snapshot.text.contains(where: \.isLetter))
    }

    /// The last `window` characters before the cursor, starting at a word boundary (for rewrites).
    private static func checkWindow(of text: String) -> String {
        guard text.count > window else { return text }
        let tail = text.suffix(window)
        // Start at a word boundary when there is one; text without spaces (e.g. Japanese) is kept whole.
        guard tail.contains(where: \.isWhitespace) else { return String(tail) }
        return String(tail.drop { !$0.isWhitespace })
    }

    /// Applies the bar's chip without opening review mode.
    private func applyFromBar(_ issue: ReviewIssue) {
        guard !isApplying else { return }
        isApplying = true
        Task { [weak self] in
            guard let self else { return }
            let outcome = await self.session.accept(issue, reader: self.reader)
            self.finishApply()
            if case .skipped = outcome { self.reader.scheduleRead(after: .milliseconds(100)) }
            self.showBar()
        }
    }

    /// Ends an apply. A check that was running, or whose report was dropped, was made on the text before the fix,
    /// so its ranges are stale: check the updated text again (unchanged paragraphs come from the AI cache).
    private func finishApply() {
        isApplying = false
        lastCheckedText = session.snapshot.text
        if isChecking || needsRecheck {
            needsRecheck = false
            run(session.snapshot)
            return
        }
        // A fix changes the sentence, so the engines may now see something new ("Can meet we" once "wi" became "we").
        // Check the updated text when taps settle; unchanged paragraphs answer from the Apple Intelligence cache.
        recheckTask?.cancel()
        recheckTask = Task { [weak self] in
            try? await Task.sleep(for: Self.recheckDelay)
            guard let self, !Task.isCancelled, !self.isApplying, !self.isChecking, self.isReviewing else { return }
            self.run(self.session.snapshot)
        }
    }

    // MARK: Review mode

    /// Opens the reviewer from the bar's "N issues" button, with the issues already found.
    private func openReview() {
        guard !session.issues.isEmpty else { return }
        showReviewPanel()
        session.beginReview()
        renderReview()
    }

    /// Opens the reviewer when the keyboard appears, before anything is checked: it shows "Checking" until the
    /// first report arrives, then the first issue (or "All clear").
    private func enterReview() {
        guard rewritePanel.isHidden else { return }
        showReviewPanel()
        awaitingFirstReport = true
        resetReviewOnReport = true
        session.resetIgnored()
        lastCheckedText = nil
        reviewPanel.showBusy("Checking")
        reviewPanel.setFooter("")
        reviewPanel.setLanguage(nil)
        fitReview()
    }

    private func showReviewPanel() {
        isReviewing = true
        session.isReviewing = true
        keys.isHidden = true
        bar.isHidden = true
        reviewPanel.isHidden = false
    }

    private func closeReview() {
        isReviewing = false
        session.isReviewing = false
        awaitingFirstReport = false
        heightConstraint?.constant = Self.keysHeight
        reviewPanel.isHidden = true
        bar.isHidden = false
        keys.isHidden = false
        showBar()
        reader.scheduleRead(after: .milliseconds(100))
    }

    /// Sizes the keyboard to the reviewer's content, as tight as it can be.
    private func fitReview() {
        guard isReviewing else { return }
        // Before the first layout the width is 0; viewDidLayoutSubviews fits again once it is known.
        let width = view.bounds.width > 0 ? view.bounds.width : 390
        lastFitWidth = view.bounds.width
        heightConstraint?.constant = reviewPanel.fittingHeight(width: width)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Rotation or the first real layout changes the width, and with it how the sentence wraps.
        if isReviewing, view.bounds.width != lastFitWidth { fitReview() }
    }

    private func renderReview() {
        defer { fitReview() }
        reviewPanel.setFooter(session.footer)
        reviewPanel.setLanguage(session.report.language, choices: session.report.languageChoices, pinned: session.report.languagePinned)
        reviewPanel.setApplying(isApplying)
        let issues = session.issues
        guard !issues.isEmpty else {
            let detail = session.report.footer
            let pending = session.report.notes.filter { $0.state == .pending }.map(\.engine.rawValue)
            let nothingRan = !session.report.notes.contains { $0.state == .ran || $0.state == .pending }
            if nothingRan, let name = LanguageHysteresis.displayName(of: session.report.language) {
                reviewPanel.showCannotCheck(language: name)
            } else if let checking = stillCheckingText {
                reviewPanel.showAllClear(detail: "No spelling mistakes so far. " + checking, stillChecking: true)
            } else {
                reviewPanel.showAllClear(detail: pending.isEmpty ? "Checked with \(detail)." : "Nothing found. \(pending.joined(separator: " and ")) did not finish.")
            }
            return
        }
        let canFixAll = issues.filter { $0.replacement != nil }.count > 1
        let text = session.snapshot.text
        // The panel builds at most `ReviewPanel.maxCards` cards; the header counts all of them.
        reviewPanel.show(issues.map { issue in
            ReviewCard(id: issue.id,
                       key: "\(issue.range.location)|\(issue.original)",
                       kind: issue.kind,
                       context: IssueContext.make(text: text, issue: issue),
                       replacement: issue.replacement,
                       alternatives: issue.alternatives,
                       reason: issue.displayMessage,
                       failure: session.failures[issue.id],
                       canFixAll: canFixAll)
        }, stillChecking: stillCheckingText)
    }

    /// What is still running, for the reviewer to say while it waits, or nil once every layer has answered.
    private var stillCheckingText: String? {
        guard isChecking else { return nil }
        let pending = session.report.notes.filter { $0.state == .pending }.map(\.engine)
        if pending.contains(.ai) { return "Apple Intelligence is still reading your message. More issues may appear." }
        if pending.contains(.harper) { return "Still checking grammar. More issues may appear." }
        return nil
    }

    /// Applies the fix on the card the user tapped, or `word` when they picked one of its other fixes.
    private func accept(issueID: UUID, choosing word: String? = nil) {
        guard !isApplying, let current = session.issues.first(where: { $0.id == issueID }), current.replacement != nil else { return }
        // Only a word the card offered: a stale tap must not put an unrelated word into the text.
        if let word, word != current.replacement, !current.alternatives.contains(word) { return }
        let issue = word.map { current.choosing($0) } ?? current
        isApplying = true
        reviewPanel.setApplying(true)
        Task { [weak self] in
            guard let self else { return }
            _ = await self.session.accept(issue, reader: self.reader)
            self.finishApply()
            self.renderReview()
        }
    }

    private func ignore(issueID: UUID) {
        guard !isApplying, let issue = session.issues.first(where: { $0.id == issueID }) else { return }
        session.ignore(issue)
        renderReview()
    }

    /// Applies every fix, last first, so earlier ranges are untouched while the later ones change.
    private func fixAll() {
        guard !isApplying else { return }
        isApplying = true
        reviewPanel.setApplying(true)
        Task { [weak self] in
            guard let self else { return }
            let todo = self.session.issues.filter { $0.replacement != nil }.sorted { $0.range.location > $1.range.location }
            for issue in todo {
                guard let current = self.session.issues.first(where: { $0.id == issue.id }) else { continue }
                if case .skipped = await self.session.accept(current, reader: self.reader) { break }
            }
            self.finishApply()
            self.renderReview()
        }
    }

    /// Collects text beyond the context window by walking the caret (and putting it back), then checks all of it.
    private func checkWholeMessage() {
        guard !isApplying else { return }
        isApplying = true
        reviewPanel.showBusy("Reading your message")
        reviewPanel.setApplying(true)
        fitReview()
        Task { [weak self] in
            guard let self else { return }
            let result = await self.reader.collectWholeMessage()
            self.isApplying = false
            self.lastCheckedText = nil
            self.resetReviewOnReport = true
            self.run(result.snapshot)
            self.reviewPanel.showBusy("Checking")
            self.reviewPanel.setApplying(false)
        }
    }

    // MARK: Rewriting

    /// Rewrites everything before the cursor.
    private func openRewrite() {
        let context = Self.checkWindow(of: before)
        guard context.contains(where: \.isLetter) else { return }
        let range = NSRange(location: 0, length: (context as NSString).length)
        rewriteTarget = (range, context, context)
        rewritePanel.isHidden = false
        keys.isHidden = true
        bar.showStatus("Rewrite what you've typed")
        generateRewrite()
    }

    private func generateRewrite() {
        guard let target = rewriteTarget else { return }
        let tone = rewriteTone
        rewriteResult = nil
        rewritePanel.showLoading(tone: tone)
        rewriteTask?.cancel()
        rewriteTask = Task { [weak self] in
            let result = await AIWriter.rewrite(target.original, tone: tone) ?? WritingEngine.rewrite(target.original, tone: tone)
            guard let self, !Task.isCancelled else { return }
            self.rewriteResult = result
            self.rewritePanel.showResult(result)
        }
    }

    private func acceptRewrite() {
        guard let target = rewriteTarget, let result = rewriteResult else { return }
        if before.hasSuffix(target.context),
           let edit = ContextEdit.replacing(target.range, in: target.context, expected: target.original, with: result) {
            perform(edit)
        }
        closeRewrite()
    }

    private func perform(_ edit: ContextEdit) {
        // With text selected, the first delete would remove the selection instead of a character.
        guard (textDocumentProxy.selectedText ?? "").isEmpty else { return }
        for _ in 0..<edit.deleteCount { textDocumentProxy.deleteBackward() }
        textDocumentProxy.insertText(edit.insert)
        reader.scheduleRead()
    }

    private func closeRewrite() {
        rewriteTask?.cancel()
        rewriteTarget = nil
        rewriteResult = nil
        rewritePanel.isHidden = true
        keys.isHidden = false
        showBar()
        reader.scheduleRead(after: .milliseconds(100))
    }
}

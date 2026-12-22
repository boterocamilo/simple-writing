#if !SIMPLE_APP_STORE
import AppKit
import SwiftUI
import SimpleCore
import ApplicationServices
import Carbon.HIToolbox
import os

/// Grammarly-style assistance in other apps: reads the focused text field through the Accessibility API,
/// underlines issues in a click-through overlay, and offers fixes on a card (a click on an underline or on the field
/// button) that goes from one suggestion to the next, or in a menu (a right-click).
@MainActor
final class SystemWritingAssistant: NSObject, NSMenuDelegate {
    /// An issue currently drawn on screen; `rect` is in Accessibility (top-left origin) screen coordinates.
    private struct Mark { let suggestion: WritingSuggestion; let rect: CGRect }

    private var pollTimer: Timer?
    private var permissionTimer: Timer?
    /// Change-driven checking: an AXObserver on the frontmost app reports typing, focus moves and window moves the
    /// moment they happen, so a keystroke is checked on the next run-loop pass instead of at the next poll. The poll
    /// stays as a slower safety net for apps that send no notifications and for scrolling, which has none.
    private var observer: AXObserver?
    private var observedPID: pid_t?
    private var observedElement: AXUIElement?
    private var checkScheduled = false
    /// When the change that the scheduled check answers was reported; for `recordLatency`.
    private var changeReportedAt: ContinuousClock.Instant?
    private static let log = Logger(subsystem: "app.simplewrite.mac", category: "latency")
    /// Each step of putting a suggestion into another app, so a fix that doesn't land can be diagnosed with
    /// `log show --predicate 'subsystem == "app.simplewrite.mac" AND category == "replace"' --last 10m`.
    /// Only lengths, offsets and the app's bundle ID are logged, never the text.
    private static let replaceLog = Logger(subsystem: "app.simplewrite.mac", category: "replace")
    private var eventTap: CFMachPort?
    /// Left clicks are only watched (listen-only), so a busy main thread can never hold up the user's clicks.
    private var clickTap: CFMachPort?
    /// The visible frame of the checked field at the last layout (Accessibility coordinates); right-clicks
    /// outside it never cost an Accessibility call.
    private var fieldFrame: CGRect?
    private var lastCaret = 0
    /// While a paste is pending: the user's clipboard as it was before the first one, and our write's count.
    private var pendingClipboard: (saved: [[(NSPasteboard.PasteboardType, Data)]], changeCount: Int)?
    private var clipboardRestore: DispatchWorkItem?
    /// Apps whose AXEnhancedUserInterface Simple switched on; cleared again by `releaseEnhancedUserInterface()`.
    /// Keyed by PID but holding the app itself, so a reused PID never gets its flag changed.
    private var enhancedApps: [pid_t: NSRunningApplication] = [:]
    private var swallowNextRightMouseUp = false
    /// The card a click on an underline opens; see `handleTapEvent`.
    private lazy var card = SuggestionCardPanel()
    /// Where the left button went down, and the underline under it, to tell a click from a drag.
    private var leftDown: (location: CGPoint, suggestion: WritingSuggestion?, rect: CGRect)?
    private var pendingCard: DispatchWorkItem?
    /// The kind of browser in front, if it is one; browsers get their own address-bar and paste rules.
    private var frontmostBrowser: BrowserKind?
    /// Browsers lose AXEnhancedUserInterface a minute after they leave the front, not at once (rebuilding
    /// their tree costs a moment each time the user comes back).
    private var releaseTimers: [pid_t: Timer] = [:]
    /// Focused element → the field Simple checks for it (nil: not checkable). Walking parents to rule out
    /// address bars costs AX calls, so it runs once per focus change, not on every poll.
    private var eligibility: (focused: AXUIElement, field: AXUIElement?, at: Date)?
    /// Bundle ID → browser kind, so the app bundle is read once per app, not on every activation.
    private static var browserKinds: [String: BrowserKind?] = [:]
    /// The part of a long field that was checked (UTF-16), or nil when the whole field was.
    private var checkedWindow: NSRange?
    private var scrollMonitor: Any?
    private var scrollWork: DispatchWorkItem?
    private var lastDocsCheck = Date.distantPast
    private var docsNoticeShown = false
    /// Set by "Show <app> menu" so the replayed right-click reaches the app instead of opening our menu again.
    private var passNextRightClick = false
    private var element: AXUIElement?
    private var text = ""
    /// The focused field's language; starts afresh in each new field.
    private let language = MacLanguage()
    /// The field `language` belongs to. Kept apart from `element`, which a moment without focus
    /// (another app in front, an Electron field) clears, so a chosen language survives that.
    private var languageField: AXUIElement?
    private var needsReanalysis = false
    /// What is offered: `instant` and `model` combined, without the ignored ones, in reading order.
    private var suggestions: [WritingSuggestion] = []
    /// Harper's and the rules' findings for `text`; made anew on every check.
    private var instant: [WritingSuggestion] = []
    /// Apple Intelligence's findings. They take a second or more, so until the next answer they are carried over an
    /// edit that leaves their words alone (`SuggestionCarry`).
    private var model: [WritingSuggestion] = []
    private var marks: [Mark] = []
    /// A fix the card sent to the app, until the field's text changes; then the card shows the next suggestion.
    private struct PendingFix { let id = UUID(); let suggestion: WritingSuggestion; let element: AXUIElement; let before: String
        /// The field's text once the fix is in.
        var after: String { (before as NSString).replacingCharacters(in: suggestion.range, with: suggestion.replacement ?? suggestion.original) }
    }
    private var pendingFix: PendingFix?
    /// Writes still being watched (`verifyReplacement`). A web editor may put its text back in that time and take the
    /// fix again from a paste, so the card must not close, and the next fix must wait.
    private var verifications = 0
    /// Accept was pressed during that time: the fix is sent as soon as the watching ends.
    private var waitingFix: (suggestion: WritingSuggestion, element: AXUIElement, text: String)?
    /// How long an app gets to take a fix (a paste after a write that did nothing takes about a second).
    static let fixTimeout: TimeInterval = 2.5
    /// The card was opened from the field button, so it stays there from one suggestion to the next.
    private var cardAtButton = false
    /// Drawn on the card last, to redraw it when the suggestions or its word move.
    private var cardContent: (suggestion: WritingSuggestion, text: String, element: AXUIElement?, keys: [String], anchor: SuggestionCardPanel.Anchor, state: SuggestionCardState)?
    /// While a suggestion on the card is being ignored or learned: the card stays for the next one.
    private var holdsCard = false
    private let preferences = AppPreferences()
    private lazy var hotKeys = SuggestionHotKeys { [weak self] in self?.shortcutPressed($0) }
    /// Everywhere mode is off until then ("Pause for 1 Hour").
    private(set) var pausedUntil: Date?
    private var pauseTimer: Timer?
    /// Paragraph children of the focused field and their text, read once per layout pass for the #25 fallback.
    private var paragraphs: (element: AXUIElement, children: [AXUIElement], texts: [String])?
    private var ignored = Set<String>()
    private var proofreadTask: Task<Void, Never>?
    private let overlay = UnderlineOverlay()
    private lazy var fieldButton: FieldButtonPanel = {
        let button = FieldButtonPanel()
        button.onClick = { [weak self] in self?.fieldButtonClicked() }
        button.onMenu = { [weak self] in self?.showFieldMenuAtButton() }
        button.onDragStart = { [weak self] in self?.closeCard() }
        button.onMoved = { [weak self] placement in
            guard let self, let app = self.frontmostBundleID else { return }
            self.preferences.setButtonPlacement(placement, app: app)
            self.layoutMarks()
        }
        return button
    }()
    private let rewritePanel = RewritePanel()
    private lazy var translatePanel = TranslatePanel()
    /// The selection a right-click landed on; `rect` is in Accessibility screen coordinates.
    private struct Selection { let element: AXUIElement; let range: NSRange; let text: String; let rect: CGRect; let location: CGPoint }
    private var menuSelection: Selection?
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var onStateChange: ((String) -> Void)?
    var onOpenApp: (() -> Void)?
    var onOpenSetup: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    var isRunning: Bool { pollTimer != nil }
    var isWaitingForAccessibility: Bool { permissionTimer != nil }

    override init() {
        super.init()
        statusItem.button?.image = JobMark.appMark(template: true)
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.title = ""
        statusItem.button?.toolTip = "Simple"
        statusItem.button?.setAccessibilityLabel("Simple")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        card.onEscape = { [weak self] in self?.closeCard() }
        NotificationCenter.default.addObserver(self, selector: #selector(updateShortcuts), name: AppPreferences.shortcutsDidChange, object: nil)
    }

    func start() {
        guard !isRunning else { return }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        permissionTimer?.invalidate(); permissionTimer = nil
        pauseTimer?.invalidate(); pauseTimer = nil; pausedUntil = nil
        guard AXIsProcessTrustedWithOptions(options) else {
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, AXIsProcessTrusted() else { return }
                    self.start()
                }
            }
            report("Waiting for Accessibility access: System Settings › Privacy & Security › Accessibility. If Simple is already listed, remove it with − and add it again.")
            return
        }
        // Every AX call is a round trip to another app. The default timeout (~6 s) would let one hung app freeze Simple's
        // main thread on each change; set on the system-wide element, this is the timeout for every element.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), Self.messagingTimeout)
        installRightClickTap()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appTerminated), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        clearLeftoverEnhancedUserInterface()
        if let app = NSWorkspace.shared.frontmostApplication {
            frontmostBrowser = Self.browserKind(of: app)
            if !isExcluded(app) { exposeAccessibility(of: app); observe(app) }
        }
        // Scrolling and zooming move the text without any Accessibility notification: hide the marks at once
        // and lay them out again when the page settles.
        scrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel, .magnify, .smartMagnify]) { [weak self] _ in
            MainActor.assumeIsolated { self?.pageMoved() }
        }
        pollTimer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.poll() } }
        report("Simple is checking other apps. Click an underlined word for suggestions.")
    }

    /// Re-checks the focused field on the next poll even if its text has not changed (e.g. once Harper is ready).
    /// `text` stays paired with `suggestions` until then, so a fix applied meanwhile still sees matching ranges.
    func refreshAnalysis() { needsReanalysis = true }

    /// Re-checks the focused field only if it still holds `caughtUp` (a background Harper pass for that text finished).
    func refreshAnalysis(ifShowing caughtUp: String) {
        if HarperEngine.same(text, caughtUp) { needsReanalysis = true }
    }

    func stop() {
        pollTimer?.invalidate(); pollTimer = nil
        permissionTimer?.invalidate(); permissionTimer = nil
        pauseTimer?.invalidate(); pauseTimer = nil; pausedUntil = nil
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: false) }
        if let clickTap { CGEvent.tapEnable(tap: clickTap, enable: false) }
        scrollWork?.cancel(); scrollWork = nil
        pendingCard?.cancel(); pendingCard = nil
        eligibility = nil
        stopObserving()
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
        closeCard()
        rewritePanel.close()
        translatePanel.close()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        releaseEnhancedUserInterface()
        reset()
        report("Simple is paused in other apps.")
    }

    /// Stops checking other apps and starts again an hour later.
    @objc private func pauseForAnHour() {
        stop()
        let until = Date().addingTimeInterval(3_600)
        pausedUntil = until
        pauseTimer = Timer.scheduledTimer(withTimeInterval: 3_600, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.start() }
        }
        report("Simple is paused in other apps until \(until.formatted(date: .omitted, time: .shortened)).")
    }

    // MARK: Apps to leave alone

    private var frontmostBundleID: String? { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }

    private func isExcluded(_ app: NSRunningApplication?) -> Bool {
        app?.bundleIdentifier.map(preferences.excludedApps.contains) ?? false
    }

    /// Stops or resumes checking in one app. An excluded app is not read or observed at all.
    func setExcluded(_ excluded: Bool, app bundleID: String) {
        preferences.setExcluded(excluded, app: bundleID)
        guard isRunning else { return }
        if excluded {
            for (pid, app) in enhancedApps where app.bundleIdentifier == bundleID { releaseEnhancedUserInterface(pid: pid) }
            if frontmostBundleID == bundleID { stopObserving(); reset() }
        } else if let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == bundleID {
            exposeAccessibility(of: app); observe(app); scheduleCheck()
        }
    }

    @objc private func toggleExcluded(_ sender: NSMenuItem) {
        guard let bundleID = sender.representedObject as? String else { return }
        let excluded = preferences.excludedApps.contains(bundleID)
        setExcluded(!excluded, app: bundleID)
        let name = Self.appName(bundleID)
        report(excluded ? "Simple checks \(name) again." : "Simple leaves \(name) alone. Turn it back on from the menu bar or in Settings.")
    }

    /// An app's name for people, or its bundle ID when it is not installed any more.
    static func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    // MARK: Watching the focused field

    /// Electron apps (Slack, Discord, VS Code…) only build their accessibility tree when asked; Grammarly does the same.
    @objc private func appActivated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        frontmostBrowser = Self.browserKind(of: app)
        docsNoticeShown = false
        eligibility = nil
        marks = []
        releaseTimers.removeValue(forKey: app.processIdentifier)?.invalidate()
        for pid in enhancedApps.keys where pid != app.processIdentifier && releaseTimers[pid] == nil {
            releaseTimers[pid] = Timer.scheduledTimer(withTimeInterval: Self.releaseDelay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.releaseEnhancedUserInterface(pid: pid) }
            }
        }
        if isExcluded(app) {
            stopObserving()
        } else {
            exposeAccessibility(of: app)
            observe(app)
        }
        scheduleCheck()
    }

    // MARK: Change notifications

    /// The safety-net poll. Changes normally arrive through the observer first.
    static let pollInterval: TimeInterval = 0.5
    /// Longest Simple waits for one AX answer from another app.
    static let messagingTimeout: Float = 0.5
    /// Change-driven checks run at most this often (about one per display frame), however many notifications arrive.
    static let minCheckInterval: Duration = .milliseconds(16)
    /// A failed observer registration (the app was still building its accessibility tree) is retried this often.
    static let observeRetryInterval: Duration = .seconds(2)
    private var lastChangeCheck: ContinuousClock.Instant?
    private var observeRetryAt: ContinuousClock.Instant?

    /// App-wide notifications: registered on the application element, they arrive for every element in the app.
    private static let appNotifications = [kAXFocusedUIElementChangedNotification, kAXValueChangedNotification,
                                           kAXSelectedTextChangedNotification, kAXWindowMovedNotification,
                                           kAXWindowResizedNotification, kAXUIElementDestroyedNotification]
    /// Some apps (WebKit, Electron) only report a field's own changes to an observer registered on that field.
    private static let fieldNotifications = [kAXValueChangedNotification, kAXSelectedTextChangedNotification]

    /// Watches `app` for changes, replacing the observer of the previous frontmost app.
    private func observe(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard pid != getpid(), pid != observedPID else { return }
        stopObserving()
        var created: AXObserver?
        let callback: AXObserverCallback = { _, element, notification, refcon in
            guard let refcon else { return }
            let assistant = Unmanaged<SystemWritingAssistant>.fromOpaque(refcon).takeUnretainedValue()
            // The observer's run-loop source is on the main run loop, so this runs on the main thread.
            MainActor.assumeIsolated { assistant.accessibilityChanged(notification as String, element: element) }
        }
        observeRetryAt = .now + Self.observeRetryInterval
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, Self.messagingTimeout)
        var registered: Set<String> = []
        for name in Self.appNotifications {
            let result = AXObserverAddNotification(created, appElement, name as CFString, refcon)
            if result == .success || result == .notificationAlreadyRegistered { registered.insert(name) }
            // A hung or still-launching app answers nothing; don't wait on it once per notification.
            if result == .cannotComplete { break }
        }
        // Without focus and value changes the observer adds nothing: leave this app to the poll and retry later
        // (Electron and Chromium apps build their tree only after `exposeAccessibility` asks).
        guard registered.contains(kAXFocusedUIElementChangedNotification), registered.contains(kAXValueChangedNotification) else {
            Self.log.debug("observer registration incomplete for pid \(pid): \(registered.count) of \(Self.appNotifications.count)")
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
        observer = created
        observedPID = pid
        observeRetryAt = nil
    }

    /// Retries the observer for the frontmost app when it is missing (a failed registration, a missed activation).
    private func observeFrontmostIfNeeded() {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid(),
              !isExcluded(app), app.processIdentifier != observedPID, observeRetryAt.map({ ContinuousClock.now >= $0 }) ?? true else { return }
        observe(app)
    }

    /// Also watches the focused field itself (see `fieldNotifications`). Called whenever the poll settles on a field.
    private func observeField(_ field: AXUIElement) {
        guard let observer, observedElement.map({ !CFEqual($0, field) }) ?? true else { return }
        if let previous = observedElement {
            for name in Self.fieldNotifications { AXObserverRemoveNotification(observer, previous, name as CFString) }
        }
        observedElement = nil
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var added = false
        for name in Self.fieldNotifications {
            let result = AXObserverAddNotification(observer, field, name as CFString, refcon)
            if result == .success || result == .notificationAlreadyRegistered { added = true }
        }
        // Only a field that took a registration counts as observed; otherwise the next poll tries again.
        if added { observedElement = field }
    }

    private func stopObserving() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        observedPID = nil
        observedElement = nil
        observeRetryAt = nil
        checkScheduled = false
        changeReportedAt = nil
    }

    private func accessibilityChanged(_ notification: String, element: AXUIElement) {
        guard isRunning else { return }
        switch notification {
        case kAXValueChangedNotification as String, kAXSelectedTextChangedNotification as String:
            // Registered app-wide, these arrive for every element: clocks, progress bars, live web pages. Only the field
            // being checked matters, or any element while none is known yet (the first keystroke in a new field).
            if let current = self.element {
                // A web editor's change can come from the focused part rather than the editable host checked.
                guard CFEqual(current, element) || (eligibility.map { CFEqual($0.focused, element) } ?? false) else { return }
            } else if !(Self.textRoles.contains(attribute(kAXRoleAttribute, of: element) as? String ?? "")
                        || (frontmostBrowser != nil && attribute(kAXRoleAttribute, of: element) as? String == kAXGroupRole as String)) {
                // In browsers a contenteditable host can be a plain AXGroup.
                return
            }
        case kAXUIElementDestroyedNotification as String:
            guard let current = self.element, CFEqual(current, element) else { return }
        default:
            if notification == kAXFocusedUIElementChangedNotification as String { eligibility = nil }
            break // focus moved, a window moved or resized: always look again
        }
        scheduleCheck()
    }

    /// Roles whose value changes are worth a look while no field is being checked yet.
    private static let textRoles: Set<String> = [kAXTextAreaRole as String, kAXTextFieldRole as String, kAXComboBoxRole as String, "AXWebArea"]

    /// Checks on the next run-loop pass, or once `minCheckInterval` has passed since the last change-driven check.
    /// Changes that arrive before it (a burst of keystrokes, the value and selection notifications of one keystroke)
    /// share one check of the latest text.
    private func scheduleCheck() {
        guard isRunning else { return }
        if changeReportedAt == nil { changeReportedAt = .now }
        guard !checkScheduled else { return }
        checkScheduled = true
        let wait = lastChangeCheck.map { Self.minCheckInterval - (ContinuousClock.now - $0) } ?? .zero
        let run: @Sendable () -> Void = { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.checkScheduled = false
                // Everywhere mode may have been paused since: draw nothing.
                guard self.isRunning else { self.changeReportedAt = nil; return }
                self.lastChangeCheck = .now
                self.poll()
            }
        }
        if wait <= .zero {
            DispatchQueue.main.async(execute: run)
        } else {
            let seconds = Double(wait.components.seconds) + Double(wait.components.attoseconds) / 1e18
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: run)
        }
    }

    /// Logs the time from the first unanswered change to the underlines being updated (AX read + check + bounds +
    /// overlay; notification delivery and the display frame come on top). Only for checks that read new
    /// text, so caret and window moves (no re-check) don't flatter the figures.
    private func recordLatency() {
        guard let reported = changeReportedAt else { return }
        changeReportedAt = nil
        let elapsed = ContinuousClock.now - reported
        let ms = Double(elapsed.components.seconds) * 1_000 + Double(elapsed.components.attoseconds) / 1e15
        Self.log.debug("change to underline: \(ms, format: .fixed(precision: 1)) ms")
    }

    private func exposeAccessibility(of app: NSRunningApplication) {
        guard app.processIdentifier != getpid() else { return }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        // Chromium browsers ignore AXManualAccessibility and only build their tree for assistive tech, which they
        // detect through AXEnhancedUserInterface. The call reports kAXErrorNotImplemented but still takes effect,
        // so its result is ignored. The flag has side effects (slower window animations), so it is limited to
        // Chromium browsers and switched off again when everywhere mode stops.
        if Self.needsEnhancedUserInterface(bundleID: app.bundleIdentifier), enhancedApps[app.processIdentifier] == nil {
            // If assistive tech (VoiceOver, another checker) already turned it on, it isn't ours to turn off later.
            var current: AnyObject?
            let alreadyOn = AXUIElementCopyAttributeValue(element, "AXEnhancedUserInterface" as CFString, &current) == .success
                && (current as? Bool) == true
            AXUIElementSetAttributeValue(element, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            if !alreadyOn {
                enhancedApps[app.processIdentifier] = app
                rememberEnhancedApps()
            }
        }
    }

    /// How long a browser keeps AXEnhancedUserInterface after it leaves the front.
    static let releaseDelay: TimeInterval = 60

    private func releaseEnhancedUserInterface(pid: pid_t) {
        releaseTimers.removeValue(forKey: pid)?.invalidate()
        guard let app = enhancedApps.removeValue(forKey: pid) else { return }
        rememberEnhancedApps()
        guard !app.isTerminated, !NSWorkspace.shared.isVoiceOverEnabled else { return }
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
    }

    @objc private func appTerminated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        releaseTimers.removeValue(forKey: app.processIdentifier)?.invalidate()
        if enhancedApps.removeValue(forKey: app.processIdentifier) != nil { rememberEnhancedApps() }
    }

    /// Kept on disk so that after a crash the next launch can switch the flag off again.
    private static let enhancedAppsKey = "enhancedUserInterfaceBundleIDs"

    private func rememberEnhancedApps() {
        UserDefaults.standard.set(enhancedApps.values.compactMap(\.bundleIdentifier), forKey: Self.enhancedAppsKey)
    }

    /// Switches off the flag Simple left on in browsers when it last quit without cleaning up.
    private func clearLeftoverEnhancedUserInterface() {
        let leftovers = Set(UserDefaults.standard.stringArray(forKey: Self.enhancedAppsKey) ?? [])
        UserDefaults.standard.removeObject(forKey: Self.enhancedAppsKey)
        guard !leftovers.isEmpty, !NSWorkspace.shared.isVoiceOverEnabled else { return }
        for app in NSWorkspace.shared.runningApplications where leftovers.contains(app.bundleIdentifier ?? "") {
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(app.processIdentifier), "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
        }
    }

    /// Clears AXEnhancedUserInterface on every browser Simple set it on, so they don't keep paying for it.
    /// Leaves it on while VoiceOver runs, because VoiceOver depends on it.
    func releaseEnhancedUserInterface() {
        defer { enhancedApps.removeAll(); rememberEnhancedApps() }
        for timer in releaseTimers.values { timer.invalidate() }
        releaseTimers.removeAll()
        guard !NSWorkspace.shared.isVoiceOverEnabled else { return }
        for (pid, app) in enhancedApps where !app.isTerminated {
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
        }
    }

    /// Browsers that build their accessibility tree only for assistive tech: Chromium-based ones and Firefox.
    static func needsEnhancedUserInterface(bundleID: String?, bundleURL: URL? = nil) -> Bool {
        switch browserKind(bundleID: bundleID, bundleURL: bundleURL) {
        case .chromium, .gecko: true
        case .webkit, nil: false
        }
    }

    enum BrowserKind: Equatable { case chromium, gecko, webkit }

    private static func browserKind(of app: NSRunningApplication) -> BrowserKind? {
        guard let bundleID = app.bundleIdentifier else { return browserKind(bundleID: nil, bundleURL: app.bundleURL) }
        if let known = browserKinds[bundleID] { return known }
        let kind = browserKind(bundleID: bundleID, bundleURL: app.bundleURL)
        browserKinds[bundleID] = kind
        return kind
    }

    /// Known browsers by bundle ID prefix (so beta, dev and canary channels count too). An unknown app counts as a
    /// Chromium browser when it ships Chromium's renderer helper without being Electron (whose apps need only
    /// AXManualAccessibility).
    static func browserKind(bundleID: String?, bundleURL: URL? = nil) -> BrowserKind? {
        func matches(_ prefixes: [String]) -> Bool {
            guard let bundleID else { return false }
            return prefixes.contains { bundleID == $0 || bundleID.hasPrefix($0 + ".") || ($0.hasSuffix(".") && bundleID.hasPrefix($0)) }
        }
        if matches(["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.kagi.kagimacOS"]) { return .webkit }
        if matches(["org.mozilla.", "app.zen-browser.", "io.gitlab.librewolf-community", "net.waterfox.", "one.ablaze.floorp",
                    "org.torproject.torbrowser"]) { return .gecko }
        if matches(["com.google.Chrome", "org.chromium.Chromium", "org.chromium.Thorium", "com.brave.Browser", "com.microsoft.edgemac",
                    "company.thebrowser.Browser", "company.thebrowser.dia", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
                    "com.operasoftware.OperaGX", "com.openai.atlas", "ai.perplexity.comet", "com.pushplaylabs.sidekick",
                    "ru.yandex.desktop.yandex-browser", "com.naver.Whale", "com.sigmaos.sigmaos.macos"]) { return .chromium }
        guard let frameworks = bundleURL?.appendingPathComponent("Contents/Frameworks"),
              let items = try? FileManager.default.contentsOfDirectory(atPath: frameworks.path) else { return nil }
        // Electron apps and apps built on the Chromium Embedded Framework (Spotify, Steam) are not browsers.
        if items.contains(where: { $0.contains("Electron") || $0.contains("Embedded") }) { return nil }
        let chromium = items.contains { $0.hasSuffix(" Framework.framework") && ($0.contains("Chrom") || $0.contains("Browser")) }
        return chromium ? .chromium : nil
    }

    private func poll() {
        // Read before anything else: an excluded app is never asked for its text.
        guard !isExcluded(NSWorkspace.shared.frontmostApplication) else { reset(); changeReportedAt = nil; return }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier != getpid(),
              let focused = focusedTextElement(), let value = fieldText(of: focused), !value.isEmpty else {
            if isRemakingField { return }
            reset(); changeReportedAt = nil; observeFrontmostIfNeeded(); noticeCanvasEditor(); return
        }
        // A long field is checked a window at a time around the caret; moving the caret out of it checks the next.
        let length = (value as NSString).length
        var caret = 0
        if length > WritingEngine.maxLength {
            // A text-marker field checks the selection against the last snapshot; while typing, keep the last caret.
            caret = selectedRange(of: focused)?.location ?? lastCaret
            lastCaret = caret
            if let checkedWindow, element != nil, CFEqual(element, focused),
               caret < checkedWindow.location || caret > NSMaxRange(checkedWindow) { needsReanalysis = true }
        }
        observeFrontmostIfNeeded()
        observeField(focused)
        var analysed = false
        defer { if analysed { recordLatency() } else { changeReportedAt = nil } }

        // UTF-16 comparison: canonically equivalent text ("é" vs "e\u{301}") still has different offsets.
        if element == nil || !CFEqual(element, focused) || !value.utf16.elementsEqual(text.utf16) || needsReanalysis {
            // Some web editors make their field anew when they take a fix.
            let remade = pendingFix.map { !CFEqual($0.element, focused) && fixReached(focused, value: value, $0) } ?? false
            if languageField == nil || !CFEqual(languageField, focused) {
                if !remade { language.reset() }
                languageField = focused
            }
            let sameField = remade || (element.map { CFEqual($0, focused) } ?? false)
            let previous = (text: text, language: language.current)
            element = focused
            text = value
            needsReanalysis = false
            let window = Self.checkWindow(in: value as NSString, around: caret)
            checkedWindow = window.length < length ? window : nil
            let slice = (value as NSString).substring(with: window)
            let code = language.update(with: slice)
            instant = MacWritingEngine.analyze(slice, language: code).suggestions.map { $0.shifted(by: window.location) }
            model = sameField && code == previous.language ? SuggestionCarry.carried(model, from: previous.text, to: value) : []
            combine()
            scheduleProofread(of: value, window: window, language: code)
            analysed = true
        }
        layoutMarks()
        // The fix landed (or the user typed on): go on to the next suggestion.
        if let fix = pendingFix {
            if fixReached(focused, value: value, fix) {
                pendingFix = nil
                showNextCard(from: fix.suggestion.range.location)
            } else if !CFEqual(fix.element, focused), fieldText(of: fix.element) != nil {
                closeCard()   // the user went to another field: its text says nothing about the fix
            }   // else the field is being made anew, or the fix is on its way: `fixTimeout` ends the wait
        }
    }

    /// Whether the text of the focused field shows that `fix` was taken: it changed, or the field was made anew with
    /// the fix in it.
    private func fixReached(_ focused: AXUIElement, value: String, _ fix: PendingFix) -> Bool {
        if CFEqual(fix.element, focused) { return !value.utf16.elementsEqual(fix.before.utf16) }
        return value.utf16.elementsEqual(fix.after.utf16)
            || (!value.utf16.elementsEqual(fix.before.utf16) && fieldText(of: fix.element) == nil)
    }

    /// Whether the app that is taking a fix is in front without a focused field, as while a web editor makes its
    /// field anew.
    private var isRemakingField: Bool {
        guard let fix = pendingFix, focusedTextElement() == nil else { return false }
        var pid: pid_t = 0
        return AXUIElementGetPid(fix.element, &pid) == .success && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }

    private func combine() {
        suggestions = WritingEngine.merge(instant, model).filter { !ignored.contains($0.ignoreKey) }
    }

    /// The part of a field to check: all of it up to `WritingEngine.maxLength`, otherwise about `size` code units
    /// around the caret, widened to whole paragraphs while that stays under the limit and never splitting a character.
    static func checkWindow(in text: NSString, around caret: Int, size: Int = 8_000) -> NSRange {
        guard text.length > WritingEngine.maxLength else { return NSRange(location: 0, length: text.length) }
        let caret = min(max(caret, 0), text.length)
        let end = min(text.length, max(caret - size / 2, 0) + size)
        var window = NSRange(location: max(0, end - size), length: end - max(0, end - size))
        let start = text.paragraphRange(for: NSRange(location: window.location, length: 0)).location
        let finish = NSMaxRange(text.paragraphRange(for: NSRange(location: max(NSMaxRange(window) - 1, 0), length: 0)))
        if finish - start <= WritingEngine.maxLength {
            window = NSRange(location: start, length: finish - start)
        } else {
            // One huge paragraph: at least never cut a word, or half of it would look misspelt.
            let spaces = CharacterSet.whitespacesAndNewlines
            var from = window.location, to = NSMaxRange(window)
            if from > 0 {
                let next = text.rangeOfCharacter(from: spaces, options: [], range: NSRange(location: from, length: min(64, to - from)))
                if next.location != NSNotFound { from = NSMaxRange(next) }
            }
            if to < text.length {
                let previous = text.rangeOfCharacter(from: spaces, options: .backwards, range: NSRange(location: max(from, to - 64), length: to - max(from, to - 64)))
                if previous.location != NSNotFound { to = previous.location }
            }
            window = NSRange(location: from, length: max(0, to - from))
        }
        return text.rangeOfComposedCharacterSequences(for: window)
    }

    /// Google Docs draws its text itself, so a browser field never appears there; say so once per visit.
    private func noticeCanvasEditor() {
        guard frontmostBrowser != nil, !docsNoticeShown, Date().timeIntervalSince(lastDocsCheck) > 5,
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        lastDocsCheck = Date()
        guard let window = attribute(kAXFocusedWindowAttribute, of: AXUIElementCreateApplication(pid)),
              CFGetTypeID(window) == AXUIElementGetTypeID(),
              let title = attribute(kAXTitleAttribute, of: window as! AXUIElement) as? String,
              title.hasSuffix(" - Google Docs") else { return }
        docsNoticeShown = true
        report("Google Docs draws its own text, so Simple can't see it. In Docs, turn on Tools › Accessibility › Screen reader support, or select text and use Rewrite or Translate from the menu bar.")
    }

    private func focusedTextElement() -> AXUIElement? {
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        // Never a password field, even one that turned secure after it was cached.
        if attribute(kAXSubroleAttribute, of: element) as? String == kAXSecureTextFieldSubrole as String { eligibility = nil; return nil }
        // A "no" may come from an app that was busy; it is asked again after two seconds.
        if let eligibility, CFEqual(eligibility.focused, element),
           eligibility.field != nil || Date().timeIntervalSince(eligibility.at) < 2 { return eligibility.field }
        let field = checkableField(for: element)
        eligibility = (element, field, Date())
        return field
    }

    /// The field Simple checks when `element` has focus: the element itself, or for a part of a web editor
    /// (contenteditable) its editable ancestor. Nil for passwords, address bars and anything read-only.
    private func checkableField(for element: AXUIElement) -> AXUIElement? {
        if let field = checkable(element) { return field }
        guard frontmostBrowser != nil, let ancestor = attribute("AXEditableAncestor", of: element),
              CFGetTypeID(ancestor) == AXUIElementGetTypeID(), !CFEqual(ancestor, element) else { return nil }
        return checkable(ancestor as! AXUIElement)
    }

    private func checkable(_ element: AXUIElement) -> AXUIElement? {
        // Never read password fields.
        let subrole = attribute(kAXSubroleAttribute, of: element) as? String
        if subrole == kAXSecureTextFieldSubrole as String { return nil }
        // Address bars and search fields hold URLs and queries, not prose (#27).
        if Self.isAddressOrSearchField(role: attribute(kAXRoleAttribute, of: element) as? String, subrole: subrole,
                                       inBrowser: frontmostBrowser != nil, ancestorRoles: ancestorRoles(of: element)) { return nil }
        // Editable web views (Mail's compose body, #35) report their text only through text markers.
        if usesTextMarkers(element) { return element }
        // Only editable text: it must report a selection range (static labels and web page text do not)…
        var selection: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &selection) == .success else { return nil }
        // …and accept new text. Read-only text views such as Terminal's scrollback report a selection too.
        guard isSettable(kAXSelectedTextAttribute, of: element) || isSettable(kAXValueAttribute, of: element) else { return nil }
        return element
    }

    /// A search field anywhere, or a single-line field inside a window toolbar (Safari's "Address and search bar" is an
    /// AXTextField six levels under the window's AXToolbar). Text areas and web page content are never skipped.
    /// `ancestorRoles` is only evaluated for single-line fields, since walking parents costs an AX call per level.
    /// In a browser, a single-line field whose ancestors reach the window without meeting the page (a web area) is
    /// browser chrome too: Arc's sidebar address field, command bars, find bars, bookmark dialogs.
    static func isAddressOrSearchField(role: String?, subrole: String?, inBrowser: Bool = false, ancestorRoles: @autoclosure () -> [String]) -> Bool {
        if subrole == kAXSearchFieldSubrole as String { return true }
        guard role == kAXTextFieldRole as String || role == kAXComboBoxRole as String else { return false }
        let roles = ancestorRoles()
        if roles.contains(kAXToolbarRole as String) { return true }
        return inBrowser && roles.last == kAXWindowRole as String
    }

    /// Roles of the element's ancestors, nearest first, up to and including its window. Stops at a web area, so a
    /// text field on a web page is judged by the page, not by the browser chrome around it.
    private func ancestorRoles(of element: AXUIElement) -> [String] {
        Self.ancestorRoles(from: element, parent: { [self] current in
            guard let parent = attribute(kAXParentAttribute, of: current), CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
            return (parent as! AXUIElement)
        }, role: { [self] in attribute(kAXRoleAttribute, of: $0) as? String })
    }

    /// The walk behind `ancestorRoles(of:)`, separated from Accessibility so it can be tested. It runs to the window
    /// and stops early at a web area (page content is not browser chrome) or at an ancestor whose role can't be read,
    /// so an unknown boundary never exposes the toolbar above it. The cap only guards against a cyclic tree.
    static func ancestorRoles<Element>(from element: Element, parent: (Element) -> Element?, role: (Element) -> String?) -> [String] {
        var roles: [String] = []
        var current = element
        for _ in 0..<64 {
            guard let next = parent(current) else { break }
            current = next
            guard let role = role(current), role != "AXWebArea" else { break }
            roles.append(role)
            if role == kAXWindowRole as String { break }
        }
        return roles
    }

    private func isSettable(_ name: String, of element: AXUIElement) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success && settable.boolValue
    }

    /// Debounced on-device model pass; merges its findings behind the instant spelling/style results.
    /// Proofreads `window` of `value` (the whole field unless it is long) with Apple Intelligence.
    private func scheduleProofread(of value: String, window: NSRange, language: String) {
        proofreadTask?.cancel()
        let slice = (value as NSString).substring(with: window)
        proofreadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            let found = await AIWriter.proofread(slice, language: language)
            guard let self, !Task.isCancelled, self.text == value else { return }
            // The answer replaces the carried findings, but not the one being read on the card.
            let onCard = self.model.filter { SuggestionCardPanel.key(for: $0) == self.card.suggestionKey }
            self.model = WritingEngine.merge(onCard, found.map { $0.shifted(by: window.location) })
            self.combine()
            self.layoutMarks()
        }
    }

    private func layoutMarks() {
        guard let element else { return }
        paragraphs = nil
        let frame = visibleFrame(of: element)
        fieldFrame = frame
        marks = suggestions.compactMap { suggestion in
            guard let rect = bounds(of: suggestion.range, in: element), rect.width > 0, rect.height > 0, rect.height < 120,
                  frame?.insetBy(dx: -2, dy: -2).contains(rect) == true else { return nil }
            return Mark(suggestion: suggestion, rect: rect)
        }
        // The card goes when its suggestion does (fixed, edited away or re-checked).
        // A re-check makes new suggestions with new ids; the same finding at the same place keeps the card.
        // While a fix is on its way the card waits for the next suggestion instead.
        if let shown = card.suggestionKey, pendingFix == nil, !holdsCard,
           !suggestions.contains(where: { SuggestionCardPanel.key(for: $0) == shown }) { followCard() }
        showOverlay()
        statusItem.button?.title = suggestions.isEmpty ? "" : " \(suggestions.count)"
        statusItem.button?.setAccessibilityValue(suggestions.isEmpty ? "No suggestions" : "\(suggestions.count) suggestions")
        if let frame {
            fieldButton.show(at: toCocoa(frame), issues: suggestions.count,
                             placement: frontmostBundleID.flatMap(preferences.buttonPlacement) ?? .standard)
        } else { fieldButton.orderOut(nil) }
        refreshCard()
        updateShortcuts()
    }

    /// Draws the underlines; the suggestion on the card stands out.
    private func showOverlay() {
        let shown = card.suggestionKey
        overlay.show(marks.map { (rect: toCocoa($0.rect), job: $0.suggestion.job, active: SuggestionCardPanel.key(for: $0.suggestion) == shown) })
    }

    /// The page scrolled or zoomed: marks would point at the wrong words until the next layout, so hide them now
    /// and look again once scrolling pauses.
    private func pageMoved() {
        guard isRunning, !marks.isEmpty || card.isVisible else { return }
        overlay.orderOut(nil)
        marks = []          // hidden underlines must not catch clicks
        if pendingFix == nil, waitingFix == nil { closeCard() }   // a fix on its way still has to go on to the next suggestion, or fail
        scrollWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning else { return }
            self.poll()
        }
        scrollWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func reset() {
        proofreadTask?.cancel()
        element = nil; text = ""; suggestions = []; instant = []; model = []; marks = []; paragraphs = nil; markerFieldCache = nil
        pendingCard?.cancel(); pendingCard = nil
        checkedWindow = nil
        fieldFrame = nil
        closeCard()
        overlay.orderOut(nil)
        fieldButton.orderOut(nil)
        statusItem.button?.title = ""
        statusItem.button?.setAccessibilityValue(nil)
        updateShortcuts()
    }

    // MARK: Right-click

    private func installRightClickTap() {
        installClickTap()   // first: on a restart the right-click tap already exists and this returns early
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true); return }
        let mask = CGEventMask(1 << CGEventType.rightMouseDown.rawValue) | CGEventMask(1 << CGEventType.rightMouseUp.rawValue)
        let context = Unmanaged.passUnretained(self).toOpaque()
        eventTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let assistant = Unmanaged<SystemWritingAssistant>.fromOpaque(userInfo).takeUnretainedValue()
            // The tap's run-loop source is on the main run loop, so this callback runs on the main thread.
            let clicks = event.getIntegerValueField(.mouseEventClickState)
            let modified = !event.flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl]).isEmpty
            let consumed = MainActor.assumeIsolated {
                assistant.handleTapEvent(type: type, location: event.location, clicks: clicks, modified: modified)
            }
            return consumed ? nil : Unmanaged.passUnretained(event)
        }, userInfo: context)
        guard let eventTap else {
            report("Underlines are on, but the right-click menu could not start. Use Simple's menu-bar icon to apply suggestions.")
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0), .commonModes)
        CGEvent.tapEnable(tap: eventTap, enable: true)
    }

    /// A listen-only tap for left clicks: it observes, never delays or swallows them.
    private func installClickTap() {
        if let clickTap { CGEvent.tapEnable(tap: clickTap, enable: true); return }
        let mask = CGEventMask(1 << CGEventType.leftMouseDown.rawValue) | CGEventMask(1 << CGEventType.leftMouseUp.rawValue)
        let context = Unmanaged.passUnretained(self).toOpaque()
        clickTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask, callback: { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let assistant = Unmanaged<SystemWritingAssistant>.fromOpaque(userInfo).takeUnretainedValue()
            let clicks = event.getIntegerValueField(.mouseEventClickState)
            let modified = !event.flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl]).isEmpty
            let location = event.location
            MainActor.assumeIsolated {
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = assistant.clickTap, assistant.isRunning { CGEvent.tapEnable(tap: tap, enable: true) }
                    return
                }
                _ = assistant.handleTapEvent(type: type, location: location, clicks: clicks, modified: modified)
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: context)
        if let clickTap {
            CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(kCFAllocatorDefault, clickTap, 0), .commonModes)
            CGEvent.tapEnable(tap: clickTap, enable: true)
        }
    }

    /// Whether `location` (Accessibility coordinates) is on the open suggestion card; its own buttons handle it.
    private func isOnCard(_ location: CGPoint) -> Bool { isOn(card, location) }

    private func isOn(_ panel: NSPanel, _ location: CGPoint) -> Bool {
        panel.isVisible && panel.frame.contains(toCocoa(CGRect(origin: location, size: .zero)).origin)
    }

    /// Returns true when the event should be swallowed (only right-clicks that land on an underline).
    /// Left clicks always reach the app (so the caret moves as usual); a plain single click on an
    /// underline then opens the suggestion card next to the word.
    private func handleTapEvent(type: CGEventType, location: CGPoint, clicks: Int64 = 1, modified: Bool = false) -> Bool {
        switch type {
        case .leftMouseDown:
            pendingCard?.cancel(); pendingCard = nil
            // A click on the card is the card's own (an underline may sit beneath it).
            // So is one on the field button, which closes an open card itself.
            if isOnCard(location) || isOn(fieldButton, location) { leftDown = nil; return false }
            closeCard()
            let hit = isRunning && clicks == 1 && !modified ? marks.first(where: { $0.rect.insetBy(dx: -2, dy: -4).contains(location) }) : nil
            leftDown = (location, hit?.suggestion, hit?.rect ?? .zero)
            return false
        case .leftMouseUp:
            defer { leftDown = nil }
            guard let down = leftDown, let suggestion = down.suggestion,
                  hypot(location.x - down.location.x, location.y - down.location.y) < 4 else { return false }
            // A moment later, so a double-click (select the word) cancels it and the app sees its click first.
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.isRunning else { return }
                self.cardAtButton = false
                self.showCard(for: suggestion)
            }
            pendingCard = work
            DispatchQueue.main.asyncAfter(deadline: .now() + min(NSEvent.doubleClickInterval, 0.4), execute: work)
            return false
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let eventTap, isRunning { CGEvent.tapEnable(tap: eventTap, enable: true) }
            return false
        case .rightMouseDown:
            if passNextRightClick { passNextRightClick = false; return false }
            guard isRunning, !isOnCard(location), !isOn(fieldButton, location) else { return false }
            if card.isVisible { DispatchQueue.main.async { [weak self] in self?.closeCard() } }
            if let selection = selection(under: location) {
                swallowNextRightMouseUp = true
                DispatchQueue.main.async { [weak self] in self?.showSelectionMenu(for: selection) }
                return true
            }
            guard let hit = marks.first(where: { $0.rect.insetBy(dx: -2, dy: -4).contains(location) }) else { return false }
            swallowNextRightMouseUp = true
            DispatchQueue.main.async { [weak self] in self?.showMenu(for: hit.suggestion) }
            return true
        case .rightMouseUp:
            defer { swallowNextRightMouseUp = false }
            return swallowNextRightMouseUp
        default:
            return false
        }
    }

    /// The focused field's selection, if a right-click at `location` lands on it.
    private func selection(under location: CGPoint) -> Selection? {
        // Only near the checked field: elsewhere a right-click must not wait on another app's Accessibility.
        guard let fieldFrame, fieldFrame.insetBy(dx: -4, dy: -4).contains(location) else { return nil }
        guard let element, let range = selectedRange(of: element), range.length > 0,
              let rect = bounds(of: range, in: element), rect.insetBy(dx: -2, dy: -4).contains(location),
              let value = fieldText(of: element), NSMaxRange(range) <= (value as NSString).length else { return nil }
        return Selection(element: element, range: range, text: (value as NSString).substring(with: range), rect: rect, location: location)
    }

    /// Right-click on selected text: rewrite it, act on issues inside it, or fall through to the app's own menu.
    private func showSelectionMenu(for selection: Selection) {
        menuSelection = selection
        let menu = NSMenu()
        menu.autoenablesItems = false
        let rewrite = menu.addItem(withTitle: "Rewrite…", action: #selector(rewriteSelectionWithStyle), keyEquivalent: "")
        rewrite.target = self
        let translate = menu.addItem(withTitle: "Translate…", action: #selector(translateMenuSelection), keyEquivalent: "")
        translate.target = self
        translate.image = TranslationMark.image()
        let inside = suggestions.filter { NSIntersectionRange($0.range, selection.range).length > 0 }
        if !inside.isEmpty {
            menu.addItem(.separator())
            addSuggestionSubmenus(inside, to: menu)
        }
        menu.addItem(.separator())
        let copy = menu.addItem(withTitle: "Copy", action: #selector(copySelection), keyEquivalent: "")
        copy.target = self
        let appName = NSWorkspace.shared.frontmostApplication?.localizedName ?? "App"
        let native = menu.addItem(withTitle: "Show \(appName) Menu", action: #selector(showNativeMenu), keyEquivalent: "")
        native.target = self
        popUp(menu)
    }

    @objc private func rewriteSelectionWithStyle() {
        guard let selection = menuSelection else { return }
        presentRewrite(of: selection.text, range: selection.range, in: selection.element, near: selection.rect, tone: nil)
    }

    /// The user chose the field's language (nil: detect again); check the field again in it.
    @objc private func chooseLanguage(_ sender: NSMenuItem) {
        language.pin(sender.representedObject as? String)
        needsReanalysis = true
        poll()
    }

    @objc private func translateMenuSelection() {
        guard let selection = menuSelection else { return }
        presentTranslation(of: selection.text, range: selection.range, in: selection.element, near: selection.rect)
    }

    @objc private func copySelection() {
        guard let selection = menuSelection else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(selection.text, forType: .string)
    }

    /// Replays the right-click so the app shows its usual menu (Look Up, Services and so on).
    @objc private func showNativeMenu() {
        guard let location = menuSelection?.location else { return }
        passNextRightClick = true
        for type in [CGEventType.rightMouseDown, .rightMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: location, mouseButton: .right)?.post(tap: .cghidEventTap)
        }
    }

    // MARK: The card

    /// Opens the card for `suggestion`: under its word, or by the field button when it was opened from there or the
    /// word is not on screen.
    private func showCard(for suggestion: WritingSuggestion, state: SuggestionCardState = .ready) {
        let key = SuggestionCardPanel.key(for: suggestion)
        guard let index = suggestions.firstIndex(where: { SuggestionCardPanel.key(for: $0) == key }) else { return closeCard() }
        let anchor: SuggestionCardPanel.Anchor
        if !cardAtButton, let mark = marks.first(where: { SuggestionCardPanel.key(for: $0.suggestion) == key }) {
            anchor = .word(toCocoa(mark.rect))
        } else if fieldButton.isVisible {
            anchor = .button(fieldButton.frame)
        } else {
            return closeCard()
        }
        func neighbour(_ step: Int) -> (() -> Void)? {
            guard suggestions.indices.contains(index + step) else { return nil }
            let target = suggestions[index + step]
            return { [weak self] in self?.showCard(for: target) }
        }
        cardContent = (suggestion, text, element, suggestions.map(SuggestionCardPanel.key), anchor, state)
        if state != .applying { waitingFix = nil }
        card.show(suggestion, at: anchor, actions: SuggestionCardActions(
            apply: { [weak self] in self?.applyFromCard(suggestion) },
            ignore: { [weak self] in self?.advanceCard(from: suggestion) { $0.ignoreSuggestion(suggestion) } },
            learn: { [weak self] in self?.advanceCard(from: suggestion) { $0.learn(suggestion) } },
            rewrite: { [weak self] tone in self?.closeCard(); self?.rewriteSentence(of: suggestion, tone: tone) },
            close: { [weak self] in self?.closeCard() },
            previous: neighbour(-1),
            next: neighbour(1),
            more: { [weak self] in
                let point = NSEvent.mouseLocation
                // After the click is over: the menu runs its own event loop.
                DispatchQueue.main.async { self?.closeCard(); self?.showFieldMenu(at: point) }
            }
        ), position: SuggestionCardPosition(jobs: suggestions.map(\.job), index: index), state: state)
        showOverlay()
        updateShortcuts()
    }

    private func closeCard() {
        pendingFix = nil
        waitingFix = nil
        cardContent = nil
        guard card.isVisible else { return }
        card.dismiss()
        showOverlay()
        updateShortcuts()
    }

    /// All the shortcuts while the card is open, the one that opens it while there is something to show, else none.
    @objc private func updateShortcuts() {
        let wanted: Set<SuggestionShortcut> = if !isRunning { [] }
            else if card.isVisible { Set(SuggestionShortcut.allCases) }
            else if !suggestions.isEmpty, !marks.isEmpty || fieldButton.isVisible { [.accept] }
            else { [] }
        hotKeys.set(wanted, modifiers: preferences.shortcutModifiers)
    }

    /// The first press opens the first suggestion, under its word; from then on the keys work the card's buttons.
    private func shortcutPressed(_ shortcut: SuggestionShortcut) {
        guard isRunning else { return }
        guard card.isVisible else {
            guard shortcut == .accept, let first = suggestions.first else { return }
            cardAtButton = false
            return showCard(for: first)
        }
        guard let content = cardContent, content.state != .applying, let index = suggestions.firstIndex(where: {
            SuggestionCardPanel.key(for: $0) == card.suggestionKey
        }) else { return }
        let suggestion = suggestions[index]
        func show(_ step: Int) { if suggestions.indices.contains(index + step) { showCard(for: suggestions[index + step]) } }
        switch shortcut {
        case .previous: show(-1)
        case .next: show(1)
        case .ignore: advanceCard(from: suggestion) { $0.ignoreSuggestion(suggestion) }
        case .accept:
            // Without a fix there is nothing to accept: on to the next.
            guard let replacement = suggestion.replacement else { return show(1) }
            if case .failed = content.state, !replacement.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(replacement, forType: .string)
                closeCard()
            } else {
                applyFromCard(suggestion)
            }
        }
    }

    /// The suggestion on the card is no longer where it was. The card goes along when the text before it changed, goes
    /// on to the next one while a fix is still settling, and closes otherwise.
    private func followCard() {
        guard let content = cardContent, let element, content.element.map({ CFEqual($0, element) }) == true else { return closeCard() }
        if let moved = SuggestionCarry.moved(content.suggestion, in: suggestions, from: content.text, to: text) {
            showCard(for: moved, state: content.state)
        } else if verifications > 0 {
            showNextCard(from: content.suggestion.range.location)
        } else {
            closeCard()
        }
    }

    /// Redraws the open card when the list behind "2 of 5" changed or its word or the button moved.
    private func refreshCard() {
        guard card.isVisible, pendingFix == nil, !holdsCard, let content = cardContent, let shown = card.suggestionKey,
              let suggestion = suggestions.first(where: { SuggestionCardPanel.key(for: $0) == shown }) else { return }
        let moved = switch content.anchor {
        case .word(let rect): marks.first { SuggestionCardPanel.key(for: $0.suggestion) == shown }.map { toCocoa($0.rect) != rect } ?? true
        case .button(let rect): fieldButton.frame != rect
        }
        if moved || content.keys != suggestions.map(SuggestionCardPanel.key) { showCard(for: suggestion, state: content.state) }
        else { cardContent?.text = text }
    }

    /// Shows the suggestion after the one at `location`, or closes the card when none are left.
    private func showNextCard(from location: Int) {
        guard card.isVisible else { return }
        if let next = SuggestionCarry.next(in: suggestions, from: location) { showCard(for: next) } else { closeCard() }
    }

    /// Ignore and Add to Dictionary: `change` takes the suggestion away, and the card goes on to the next.
    private func advanceCard(from suggestion: WritingSuggestion, _ change: (SystemWritingAssistant) -> Void) {
        holdsCard = true
        change(self)
        holdsCard = false
        showNextCard(from: suggestion.range.location)
    }

    /// Accept: sends the fix and keeps the card, waiting, until the text changes (see `poll`).
    private func applyFromCard(_ suggestion: WritingSuggestion) {
        guard pendingFix == nil, let element, let before = fieldText(of: element) else {
            if pendingFix == nil { showCard(for: suggestion, state: .failed("Click into the text again, then choose the suggestion.")) }
            return
        }
        // The fix before this one is still settling; writing now could collide with it.
        if verifications > 0 {
            showCard(for: suggestion, state: .applying)
            waitingFix = (suggestion, element, before)
            return
        }
        // The text changed since the last check: look again and go on from there.
        guard NSMaxRange(suggestion.range) <= (before as NSString).length,
              (before as NSString).substring(with: suggestion.range) == suggestion.original else {
            return advanceCard(from: suggestion) { $0.needsReanalysis = true; $0.poll() }
        }
        let fix = PendingFix(suggestion: suggestion, element: element, before: before)
        pendingFix = fix
        showCard(for: suggestion, state: .applying)
        apply(suggestion)
        scheduleCheck()   // for apps that send no notification when their text changes
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.fixTimeout) { [weak self] in
            guard let self, self.pendingFix?.id == fix.id else { return }
            self.fixFailed("This app did not take the change. Copy it and paste it over the words instead.")
        }
    }

    /// A write is settled. Sends the fix that was waiting for it, if it is still the very one the user accepted: the
    /// same field, and the same words rather than the same mistake elsewhere.
    private func verificationEnded() {
        verifications -= 1
        guard verifications == 0, waitingFix != nil, isRunning else { return }
        poll()   // the text as it settled; the card follows its suggestion there, or drops the wait
        guard let waiting = waitingFix, card.isVisible, let suggestion = cardContent?.suggestion else { return }
        waitingFix = nil
        guard let element, CFEqual(element, waiting.element),
              SuggestionCarry.carried([waiting.suggestion], from: waiting.text, to: text).first?.range == suggestion.range else {
            return showCard(for: suggestion)
        }
        applyFromCard(suggestion)
    }

    /// Says on the card that its fix did not land; without a card, in Simple's window. `id` is the fix a late check
    /// was about: by then the card may be on another.
    private func fixFailed(_ message: String, id: UUID? = nil) {
        report(message)
        guard let fix = pendingFix, id == nil || fix.id == id else { return }
        pendingFix = nil
        showCard(for: fix.suggestion, state: .failed(message))
    }

    /// A click on the field button: the first suggestion, or the menu when there is none. A second click closes.
    private func fieldButtonClicked() {
        if card.isVisible { return closeCard() }
        guard let first = suggestions.first else { return showFieldMenuAtButton() }
        cardAtButton = true
        showCard(for: first)
    }

    /// Menus over other apps follow macOS, not the look chosen for Simple's own windows: a light menu over a dark
    /// app is grey on grey.
    private func popUp(_ menu: NSMenu, at point: NSPoint = NSEvent.mouseLocation) {
        menu.appearance = Self.systemAppearance
        menu.popUp(positioning: nil, at: point, in: nil)
    }

    static var systemAppearance: NSAppearance? {
        NSAppearance(named: UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" ? .darkAqua : .aqua)
    }

    private func showMenu(for suggestion: WritingSuggestion) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        addItems(for: suggestion, to: menu)
        popUp(menu)
    }

    private func addItems(for suggestion: WritingSuggestion, to menu: NSMenu) {
        let header = menu.addItem(withTitle: "\(suggestion.job.title): \(suggestion.displayTitle)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        header.image = JobMark.image(suggestion.job)
        if let explanation = suggestion.displayExplanation {
            let detail = menu.addItem(withTitle: explanation, action: nil, keyEquivalent: "")
            detail.isEnabled = false
        }
        menu.addItem(.separator())
        if let replacement = suggestion.replacement {
            addItem(replacement.isEmpty ? "Remove “\(suggestion.original)”" : "Replace with “\(replacement)”", #selector(replace(_:)), suggestion, to: menu)
            if !replacement.isEmpty { addItem("Copy Suggestion", #selector(copySuggestion(_:)), suggestion, to: menu) }
        }
        menu.addItem(toneMenu("Rewrite Sentence", #selector(rewriteSentence(_:)), suggestion))
        menu.addItem(.separator())
        addItem("Ignore", #selector(ignore(_:)), suggestion, to: menu)
        if suggestion.isSpelling { addItem("Add “\(suggestion.original)” to Dictionary", #selector(learnWord(_:)), suggestion, to: menu) }
    }

    private func addItem(_ title: String, _ action: Selector, _ suggestion: WritingSuggestion, to menu: NSMenu) {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = suggestion.id
    }

    private func toneMenu(_ title: String, _ action: Selector, _ suggestion: WritingSuggestion?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for (index, tone) in WritingTone.allCases.enumerated() {
            let toneItem = submenu.addItem(withTitle: tone.rawValue, action: action, keyEquivalent: "")
            toneItem.target = self; toneItem.tag = index; toneItem.representedObject = suggestion?.id
        }
        item.submenu = submenu
        return item
    }

    /// Menu items carry the suggestion id; look it up in the live list so stale menus cannot act on old text.
    private func suggestion(for sender: NSMenuItem) -> WritingSuggestion? {
        guard let id = sender.representedObject as? UUID else { return nil }
        return suggestions.first { $0.id == id }
    }

    // MARK: Status-bar menu (fallback when underlines cannot be drawn, e.g. apps without text bounds)

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        let status: String
        if isWaitingForAccessibility { status = "Waiting for Accessibility permission…" }
        else if let pausedUntil { status = "Paused until \(pausedUntil.formatted(date: .omitted, time: .shortened))" }
        else if !isRunning { status = "Paused in other apps" }
        else if isExcluded(NSWorkspace.shared.frontmostApplication) { status = "Not checking this app" }
        else if element == nil { status = "Watching for a text field…" }
        else { status = "\(suggestions.count) suggestion\(suggestions.count == 1 ? "" : "s") in this field" }
        let state = menu.addItem(withTitle: status, action: nil, keyEquivalent: "")
        state.isEnabled = false
        if !AIWriter.isAvailable {
            let note = menu.addItem(withTitle: "Turn on Apple Intelligence for AI grammar and rewrites", action: nil, keyEquivalent: "")
            note.isEnabled = false
        }
        if isRunning, element != nil {
            menu.addItem(.separator())
            addSuggestionSubmenus(suggestions, to: menu)
            if !suggestions.isEmpty { menu.addItem(.separator()) }
            addFieldItems(to: menu)
        }
        menu.addItem(.separator())
        if isRunning { addAppItems(to: menu) }
        let toggleTitle = isWaitingForAccessibility ? "Stop Waiting for Accessibility" : (isRunning ? "Pause in Other Apps" : "Check in Other Apps")
        let toggle = menu.addItem(withTitle: toggleTitle, action: #selector(toggleEverywhereMode), keyEquivalent: "")
        toggle.target = self
        let login = menu.addItem(withTitle: "Open at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        login.target = self; login.state = LaunchAtLogin.isEnabled ? .on : .off
        let open = menu.addItem(withTitle: "Open Simple", action: #selector(openApp), keyEquivalent: "")
        open.target = self
        let settings = menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        let setup = menu.addItem(withTitle: "Setup Guide…", action: #selector(openSetup), keyEquivalent: "")
        setup.target = self
        let quit = menu.addItem(withTitle: "Quit Simple", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
    }

    /// Leave this app alone, pause for an hour, put the field button back; shared by the field button and the menu-bar icon.
    private func addAppItems(to menu: NSMenu) {
        if let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid(), let bundleID = app.bundleIdentifier {
            let name = app.localizedName ?? "This App"
            let title = isExcluded(app) ? "Check in \(name) Again" : "Don't Check in \(name)"
            let exclude = menu.addItem(withTitle: title, action: #selector(toggleExcluded(_:)), keyEquivalent: "")
            exclude.target = self; exclude.representedObject = bundleID
            if preferences.buttonPlacement(app: bundleID) != nil {
                let reset = menu.addItem(withTitle: "Reset Button Position", action: #selector(resetButtonPosition), keyEquivalent: "")
                reset.target = self
            }
        }
        let pause = menu.addItem(withTitle: "Pause for 1 Hour", action: #selector(pauseForAnHour), keyEquivalent: "")
        pause.target = self
    }

    @objc private func resetButtonPosition() {
        guard let app = frontmostBundleID else { return }
        preferences.setButtonPlacement(nil, app: app)
        layoutMarks()
    }

    /// The field's language, rewrite and translate; shared by the field button and the menu-bar icon.
    private func addFieldItems(to menu: NSMenu) {
        menu.addItem(language.menuItem(target: self, action: #selector(chooseLanguage(_:))))
        menu.addItem(.separator())
        if let element, let selection = selectedRange(of: element), selection.length > 0 {
            menu.addItem(toneMenu("Rewrite Selection", #selector(rewriteSelection(_:)), nil))
        }
        menu.addItem(toneMenu("Rewrite All", #selector(rewriteAll(_:)), nil))
        menu.addItem(.separator())
        if let element, let selection = selectedRange(of: element), selection.length > 0 {
            let item = menu.addItem(withTitle: "Translate Selection…", action: #selector(translateSelection), keyEquivalent: "")
            item.target = self
            item.image = TranslationMark.image()
        }
        let all = menu.addItem(withTitle: "Translate All…", action: #selector(translateAll), keyEquivalent: "")
        all.target = self
        all.image = TranslationMark.image()
    }

    private func addSuggestionSubmenus(_ suggestions: [WritingSuggestion], to menu: NSMenu) {
        for suggestion in suggestions.prefix(15) {
            let item = NSMenuItem(title: Self.menuTitle(suggestion), action: nil, keyEquivalent: "")
            item.image = JobMark.image(suggestion.job)
            let submenu = NSMenu()
            submenu.autoenablesItems = false
            addItems(for: suggestion, to: submenu)
            item.submenu = submenu
            menu.addItem(item)
        }
    }

    /// "teh → the", or the words and what is wrong with them when there is no fix.
    static func menuTitle(_ suggestion: WritingSuggestion) -> String {
        let original = suggestion.original.prefix(40)
        return switch suggestion.replacement {
        case nil: "\(original): \(suggestion.displayTitle)"
        case ""?: "Remove “\(original)”"
        case let fix?: "\(original) → \(fix.prefix(40))"
        }
    }

    /// Under the button, so the menu does not cover it.
    private func showFieldMenuAtButton() {
        closeCard()
        showFieldMenu(at: NSPoint(x: fieldButton.frame.minX, y: fieldButton.frame.minY - 4))
    }

    /// Everything but the suggestions, which are on the card.
    private func showFieldMenu(at point: NSPoint) {
        guard element != nil else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        if suggestions.isEmpty {
            let header = menu.addItem(withTitle: "No suggestions", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(.separator())
        }
        addFieldItems(to: menu)
        menu.addItem(.separator())
        addAppItems(to: menu)
        let settings = menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        popUp(menu, at: point)
    }

    @objc func toggleEverywhereMode() {
        if isRunning || isWaitingForAccessibility { stop() }
        else { start() }
    }
    @objc private func openApp() { onOpenApp?() }
    @objc private func openSettings() { onOpenSettings?() }
    @objc private func toggleLaunchAtLogin() { if let message = LaunchAtLogin.toggle() { report(message) } }
    @objc private func openSetup() { onOpenSetup?() }

    // MARK: Actions

    @objc private func replace(_ sender: NSMenuItem) {
        guard let suggestion = suggestion(for: sender) else { return }
        apply(suggestion)
    }

    private func apply(_ suggestion: WritingSuggestion) {
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"
        guard let element, let replacement = suggestion.replacement else {
            Self.replaceLog.notice("apply: no field (\(self.element == nil ? "none focused" : "no replacement", privacy: .public)) in \(app, privacy: .public)")
            report("Click into the text again, then choose the suggestion.")
            return
        }
        Self.replaceLog.notice("apply: range \(suggestion.range.location, privacy: .public)+\(suggestion.range.length, privacy: .public) in \(app, privacy: .public)")
        replaceText(in: element, range: suggestion.range, expected: suggestion.original, with: replacement)
    }

    @objc private func copySuggestion(_ sender: NSMenuItem) {
        guard let replacement = suggestion(for: sender)?.replacement else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(replacement, forType: .string)
    }

    @objc private func ignore(_ sender: NSMenuItem) {
        guard let suggestion = suggestion(for: sender) else { return }
        ignoreSuggestion(suggestion)
    }

    private func ignoreSuggestion(_ suggestion: WritingSuggestion) {
        ignored.insert(suggestion.ignoreKey)
        combine()
        layoutMarks()
    }

    @objc private func learnWord(_ sender: NSMenuItem) {
        guard let suggestion = suggestion(for: sender) else { return }
        learn(suggestion)
    }

    private func learn(_ suggestion: WritingSuggestion) {
        NSSpellChecker.shared.learnWord(suggestion.original)
        if let harper = Harper.shared { DispatchQueue.global(qos: .utility).async { harper.addToDictionary(suggestion.original) } }
        instant.removeAll { $0.isSpelling && $0.original == suggestion.original }
        model.removeAll { $0.isSpelling && $0.original == suggestion.original }
        combine()
        layoutMarks()
    }

    @objc private func rewriteSentence(_ sender: NSMenuItem) {
        guard let suggestion = suggestion(for: sender) else { return }
        rewriteSentence(of: suggestion, tone: WritingTone.allCases[sender.tag])
    }

    private func rewriteSentence(of suggestion: WritingSuggestion, tone: WritingTone) {
        guard let element else { return }
        let range = WritingEngine.sentenceRange(containing: suggestion.range, in: text)
        rewrite(range: range, in: element, tone: tone)
    }

    @objc private func rewriteSelection(_ sender: NSMenuItem) {
        guard let element, let selection = selectedRange(of: element), selection.length > 0, NSMaxRange(selection) <= (text as NSString).length else { return }
        rewrite(range: selection, in: element, tone: WritingTone.allCases[sender.tag])
    }

    @objc private func rewriteAll(_ sender: NSMenuItem) {
        guard let element else { return }
        rewrite(range: NSRange(location: 0, length: (text as NSString).length), in: element, tone: WritingTone.allCases[sender.tag])
    }

    private func rewrite(range: NSRange, in element: AXUIElement, tone: WritingTone) {
        presentRewrite(of: (text as NSString).substring(with: range), range: range, in: element, near: anchor(for: range, in: element), tone: tone)
    }

    @objc private func translateSelection() {
        guard let element, let selection = selectedRange(of: element), selection.length > 0, NSMaxRange(selection) <= (text as NSString).length else { return }
        translate(range: selection, in: element)
    }

    @objc private func translateAll() {
        guard let element, !text.isEmpty else { return }
        translate(range: NSRange(location: 0, length: (text as NSString).length), in: element)
    }

    private func translate(range: NSRange, in element: AXUIElement) {
        presentTranslation(of: (text as NSString).substring(with: range), range: range, in: element, near: anchor(for: range, in: element))
    }

    /// Like a rewrite, a translation is previewed and replaces nothing until the user chooses Replace.
    private func presentTranslation(of original: String, range: NSRange, in element: AXUIElement, near rect: CGRect) {
        rewritePanel.close()
        translatePanel.present(original: original, near: toCocoa(rect)) { [weak self] translated in
            self?.replaceText(in: element, range: range, expected: original, with: translated)
            self?.layoutMarks()
        }
    }

    /// The visible part of `range` on screen, else the field, else the mouse (Accessibility coordinates).
    private func anchor(for range: NSRange, in element: AXUIElement) -> CGRect {
        bounds(of: range, in: element).flatMap { rect in visibleFrame(of: element)?.intersection(rect) }.flatMap { $0.isEmpty ? nil : $0 }
            ?? visibleFrame(of: element) ?? CGRect(origin: NSEvent.mouseLocation, size: .zero)
    }

    /// Every rewrite is previewed first; nothing is replaced until the user accepts it.
    private func presentRewrite(of original: String, range: NSRange, in element: AXUIElement, near rect: CGRect, tone: WritingTone?) {
        translatePanel.close()
        rewritePanel.present(original: original, near: toCocoa(rect), tone: tone) { [weak self] rewritten in
            self?.replaceText(in: element, range: range, expected: original, with: rewritten)
            self?.layoutMarks()
        }
    }

    /// Replaces `range` only if it still contains `expected`, so a stale suggestion can never overwrite newer typing.
    /// Prefers setting the selected text (keeps the app's undo and formatting); falls back to pasting over the selection.
    private func replaceText(in element: AXUIElement, range: NSRange, expected: String, with replacement: String) {
        guard let current = fieldText(of: element), NSMaxRange(range) <= (current as NSString).length,
              (current as NSString).substring(with: range) == expected else {
            Self.replaceLog.notice("replace: the text at the range no longer matches; skipped")
            fixFailed("The text changed, so that suggestion was skipped.")
            return
        }
        guard select(range, expected: expected, in: element) else {
            fixFailed("This app did not let Simple select the words. Copy the fix and paste it over them instead.")
            return
        }
        let set = AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, replacement as CFTypeRef)
        Self.replaceLog.notice("replace: AXSelectedText set -> \(set.rawValue, privacy: .public)")
        if set != .success {
            paste(replacement)
            return
        }
        // Some apps (notably Electron) report success without changing anything, and some web editors (React,
        // ProseMirror, Lexical) take the change and then put their own model back. Check twice; paste only when
        // the text is exactly as it was before, so the fix can never land twice.
        verifications += 1
        verifyReplacement(in: element, range: range, expected: expected, replacement: replacement, before: current, checks: 0, changed: false,
                          fix: pendingFix?.id ?? UUID())
    }

    /// Looks every 0.1 s for up to a second. A change that never comes (Electron) or that is put back (a web
    /// editor reverting to its own model) ends in a paste, but only once the text has been unchanged on two
    /// looks 0.3 s apart and the field still has focus, so a late change can't be doubled.
    private func verifyReplacement(in element: AXUIElement, range: NSRange, expected: String, replacement: String,
                                   before: String, checks: Int, changed: Bool, sameSince: Int? = nil, fix: UUID) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            guard self.isRunning else { return self.verificationEnded() }
            // No text: the field is gone or was made anew. `poll` sees what became of the fix.
            guard let now = self.fieldText(of: element) else { return self.verificationEnded() }
            let unchanged = now == before
            if !unchanged && !changed {
                // It took. Keep watching a little in case the editor puts its text back.
                return self.verifyReplacement(in: element, range: range, expected: expected, replacement: replacement,
                                              before: before, checks: checks + 1, changed: true, fix: fix)
            }
            let since = unchanged ? (sameSince ?? checks) : nil
            if unchanged, let since, checks - since >= 3 {
                Self.replaceLog.notice("verify: no change after the write; pasting")
                guard self.stillFocused(element), self.select(range, expected: expected, in: element) else {
                    self.fixFailed("This app did not take the change. Copy it and paste it over the words instead.", id: fix)
                    return self.verificationEnded()
                }
                self.paste(replacement)
                return self.awaitPaste(in: element, before: before)
            }
            guard checks < 10, !(changed && !unchanged && checks >= 6) else { return self.verificationEnded() }
            self.verifyReplacement(in: element, range: range, expected: expected, replacement: replacement,
                                   before: before, checks: checks + 1, changed: changed, sameSince: since, fix: fix)
        }
    }

    /// A paste arrives when the app gets to it; until then nothing else may be selected or written. One that has not
    /// come after 1.5 s drops the fix that was waiting, which the user can accept again.
    private func awaitPaste(in element: AXUIElement, before: String, checks: Int = 0) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            if self.isRunning, self.fieldText(of: element) == before {
                guard checks >= 15 else { return self.awaitPaste(in: element, before: before, checks: checks + 1) }
                if self.waitingFix != nil, let suggestion = self.cardContent?.suggestion { self.showCard(for: suggestion) }
            }
            self.verificationEnded()
        }
    }

    /// Whether `element` is still the focused field of the app in front (so a paste lands where intended).
    private func stillFocused(_ element: AXUIElement) -> Bool {
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        guard let current = self.element else { return false }
        return CFEqual(current, element)
    }

    /// Pastes over the current selection, restoring the user's clipboard afterwards.
    private func paste(_ string: String) {
        let pasteboard = NSPasteboard.general
        // While an earlier paste is still pending, the user's clipboard is the one saved then, not our fix.
        let saved = pendingClipboard?.saved
            ?? pasteboard.pasteboardItems?.map { item in item.types.compactMap { type in item.data(forType: type).map { (type, $0) } } } ?? []
        clipboardRestore?.cancel()
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
        // Clipboard managers skip transient items, so the fix does not end up in their history.
        pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        let source = CGEventSource(stateID: .combinedSessionState)
        pendingClipboard = (saved, pasteboard.changeCount)
        let v = Self.keyCode(producing: "v") ?? CGKeyCode(kVK_ANSI_V)
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: keyDown)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
        // A second later (a busy browser can take a while to read it), unless the user copied something since.
        let restore = DispatchWorkItem { [weak self] in
            guard let self, let pending = self.pendingClipboard else { return }
            self.pendingClipboard = nil
            guard pasteboard.changeCount == pending.changeCount else { return }
            pasteboard.clearContents()
            let items = pending.saved.map { pairs -> NSPasteboardItem in
                let item = NSPasteboardItem()
                for (type, data) in pairs { item.setData(data, forType: type) }
                return item
            }
            if !items.isEmpty { pasteboard.writeObjects(items) }
        }
        clipboardRestore = restore
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: restore)
    }

    /// The key that types `character` in the current keyboard layout (⌘V is "the key that types v": on Dvorak
    /// it is not the QWERTY V key). Nil when the layout can't be read.
    static func keyCode(producing character: Character) -> CGKeyCode? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return data.withUnsafeBytes { buffer -> CGKeyCode? in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            for code in 0..<128 {
                var deadKeys: UInt32 = 0
                var length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                // With Command held, as for ⌘V: "Dvorak - QWERTY ⌘" layouts switch to QWERTY then.
                let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), UInt32((cmdKey >> 8) & 0xFF),
                                            UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                            &deadKeys, chars.count, &length, &chars)
                if status == noErr, length == 1, String(utf16CodeUnits: chars, count: 1) == String(character) { return CGKeyCode(code) }
            }
            return nil
        }
    }

    // MARK: Accessibility helpers

    private func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private func stringValue(of element: AXUIElement) -> String? { attribute(kAXValueAttribute, of: element) as? String }

    private func parameterized(_ name: String, _ parameter: CFTypeRef, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyParameterizedAttributeValue(element, name as CFString, parameter, &value) == .success ? value : nil
    }

    private func rect(_ value: CFTypeRef?) -> CGRect? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        return AXValueGetValue(value as! AXValue, .cgRect, &rect) ? rect : nil
    }

    // MARK: Text-marker fields (#35)
    //
    // WebKit's editable web views (Mail's compose body) have no AXValue text and no AXSelectedTextRange. Their text,
    // selection and positions are reachable only through text markers. Offsets are converted with
    // AXTextMarkerForIndex, and every converted range is read back and compared with the text it should hold, so a
    // mapping that disagrees draws or replaces nothing rather than the wrong words.

    private var markerFieldCache: (element: AXUIElement, usesMarkers: Bool)?

    private func usesTextMarkers(_ element: AXUIElement) -> Bool {
        if let cached = markerFieldCache, CFEqual(cached.element, element) { return cached.usesMarkers }
        func supportsMarkerQueries() -> Bool {
            var names: CFArray?
            AXUIElementCopyParameterizedAttributeNames(element, &names)
            let available = (names as? [String]) ?? []
            return ["AXTextMarkerForIndex", "AXIndexForTextMarker", "AXStringForTextMarkerRange", "AXBoundsForTextMarkerRange",
                    "AXTextMarkerRangeForUnorderedTextMarkers"]
                .allSatisfy(available.contains)
        }
        // Ordinary text fields fail the first check, so they cost one extra AX call, once per focused element.
        let usesMarkers = attribute(kAXSelectedTextRangeAttribute, of: element) == nil
            && attribute("AXSelectedTextMarkerRange", of: element) != nil
            && isSettable(kAXValueAttribute, of: element)   // editable; a read-only page can't take a value
            && supportsMarkerQueries()
        markerFieldCache = (element, usesMarkers)
        return usesMarkers
    }

    /// The field's text: AXValue, or for a text-marker field the string between its start and end markers.
    private func fieldText(of element: AXUIElement) -> String? {
        guard usesTextMarkers(element) else { return stringValue(of: element) }
        guard let start = attribute("AXStartTextMarker", of: element), let end = attribute("AXEndTextMarker", of: element),
              let all = parameterized("AXTextMarkerRangeForUnorderedTextMarkers", [start, end] as CFArray, of: element) else { return nil }
        return parameterized("AXStringForTextMarkerRange", all, of: element) as? String
    }

    /// The marker range for `range`, only if its start maps back to the same offset (so repeated text elsewhere
    /// can't stand in for it) and it reads back as exactly `expected`, compared as UTF-16.
    private func markerRange(_ range: NSRange, expected: String, in element: AXUIElement) -> CFTypeRef? {
        guard let from = parameterized("AXTextMarkerForIndex", range.location as CFNumber, of: element),
              let to = parameterized("AXTextMarkerForIndex", NSMaxRange(range) as CFNumber, of: element),
              (parameterized("AXIndexForTextMarker", from, of: element) as? NSNumber)?.intValue == range.location,
              let markers = parameterized("AXTextMarkerRangeForUnorderedTextMarkers", [from, to] as CFArray, of: element),
              let actual = parameterized("AXStringForTextMarkerRange", markers, of: element) as? String,
              actual.utf16.elementsEqual(expected.utf16) else { return nil }
        return markers
    }

    /// Selects `range`, which must currently hold `expected`.
    private func select(_ range: NSRange, expected: String, in element: AXUIElement) -> Bool {
        if usesTextMarkers(element) {
            guard let markers = markerRange(range, expected: expected, in: element),
                  AXUIElementSetAttributeValue(element, "AXSelectedTextMarkerRange" as CFString, markers) == .success else { return false }
            // A setter can report success without moving the selection; never paste over whatever was selected before.
            return selectedRange(of: element) == range
        }
        var cfRange = CFRange(location: range.location, length: range.length)
        guard let rangeValue = AXValueCreate(.cfRange, &cfRange) else { return false }
        let set = AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, rangeValue)
        guard set == .success else {
            Self.replaceLog.notice("select: AXSelectedTextRange set failed \(set.rawValue, privacy: .public)")
            return false
        }
        // Read the selection back: in a web editor an offset that is off by a few would otherwise replace the wrong
        // words. Electron and web editors move the selection a moment later, so keep looking for up to ~0.3 s.
        var last: NSRange?
        for attempt in 0..<8 {
            if attempt > 0 { usleep(40_000) }
            // The place decides (the same word may occur twice); the text is the fallback where the place can't be read.
            if let actual = selectedRange(of: element) {
                last = actual
                if actual == range { return true }
            } else if let selected = attribute(kAXSelectedTextAttribute, of: element) as? String, !selected.isEmpty,
                      selected.utf16.elementsEqual(expected.utf16) {
                return true
            }
        }
        Self.replaceLog.notice("select: read back \(last.map { "\($0.location)+\($0.length)" } ?? "nothing", privacy: .public), wanted \(range.location, privacy: .public)+\(range.length, privacy: .public)")
        return false
    }

    private func selectedRange(of element: AXUIElement) -> NSRange? {
        if usesTextMarkers(element) {
            // Mail's web area has no AXStartTextMarkerForTextMarkerRange; the HIServices accessors split the range locally.
            guard let selection = attribute("AXSelectedTextMarkerRange", of: element),
                  CFGetTypeID(selection) == AXTextMarkerRangeGetTypeID() else { return nil }
            let start = AXTextMarkerRangeCopyStartMarker(selection as! AXTextMarkerRange)
            let end = AXTextMarkerRangeCopyEndMarker(selection as! AXTextMarkerRange)
            guard let from = (parameterized("AXIndexForTextMarker", start, of: element) as? NSNumber)?.intValue,
                  let to = (parameterized("AXIndexForTextMarker", end, of: element) as? NSNumber)?.intValue, to >= from else { return nil }
            // Trust the offsets only if the selected text sits at them in the snapshot the suggestions came from.
            let range = NSRange(location: from, length: to - from), snapshot = text as NSString
            guard NSMaxRange(range) <= snapshot.length,
                  let selected = parameterized("AXStringForTextMarkerRange", selection, of: element) as? String,
                  selected.utf16.elementsEqual(snapshot.substring(with: range).utf16) else { return nil }
            return range
        }
        guard let value = attribute(kAXSelectedTextRangeAttribute, of: element), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    private func bounds(of range: NSRange, in element: AXUIElement) -> CGRect? {
        if usesTextMarkers(element) {
            guard NSMaxRange(range) <= (text as NSString).length,
                  let markers = markerRange(range, expected: (text as NSString).substring(with: range), in: element),
                  let rect = rect(parameterized("AXBoundsForTextMarkerRange", markers, of: element)), !rect.isEmpty else { return nil }
            return rect
        }
        if let rect = rangeBounds(range, in: element), !rect.isEmpty { return rect }
        // Some Electron fields (Slack 4.53, #25) answer AXBoundsForRange on the field with an empty rect, while each
        // paragraph's AXStaticText child answers correctly for its own text. Map the range onto that child.
        // Read the children once per layout pass, not once per suggestion. Map against `text`, the snapshot the
        // suggestions were computed from: if the field has changed since, its paragraphs won't match and nothing is drawn.
        if paragraphs.map({ !CFEqual($0.element, element) }) ?? true {
            let children = staticTextDescendants(of: element)
            paragraphs = (element, children, children.map { stringValue(of: $0) ?? "" })
        }
        guard let paragraphs, !paragraphs.children.isEmpty,
              let (index, childRange) = Self.childRange(of: range, in: text, childTexts: paragraphs.texts),
              let rect = rangeBounds(childRange, in: paragraphs.children[index]), !rect.isEmpty else { return nil }
        return rect
    }

    private func rangeBounds(_ range: NSRange, in element: AXUIElement) -> CGRect? {
        var cfRange = CFRange(location: range.location, length: range.length)
        guard let rangeValue = AXValueCreate(.cfRange, &cfRange) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString, rangeValue, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        return AXValueGetValue(value as! AXValue, .cgRect, &rect) ? rect : nil
    }

    /// AXStaticText descendants in document order, bounded so a huge field can't stall the overlay.
    private func staticTextDescendants(of element: AXUIElement) -> [AXUIElement] {
        var found: [AXUIElement] = []
        var visited = 0
        func walk(_ node: AXUIElement, depth: Int) {
            guard depth < 6, found.count < 200, visited < 600,
                  let children = attribute(kAXChildrenAttribute, of: node) as? [AXUIElement] else { return }
            for child in children where found.count < 200 && visited < 600 {
                visited += 1
                if attribute(kAXRoleAttribute, of: child) as? String == kAXStaticTextRole as String { found.append(child) }
                else { walk(child, depth: depth + 1) }
            }
        }
        walk(element, depth: 0)
        return found
    }

    /// Finds the child whose text contains `range` of the field's `value`, and the range relative to that child.
    /// Children are located in order (each search starts where the previous child ended), so repeated text maps to
    /// the right paragraph. Returns nil when the range spans children or a child's text isn't found in the value.
    nonisolated static func childRange(of range: NSRange, in value: String, childTexts: [String]) -> (index: Int, range: NSRange)? {
        let ns = value as NSString
        var cursor = 0
        for (index, text) in childTexts.enumerated() where !text.isEmpty {
            let found = ns.range(of: text, range: NSRange(location: cursor, length: ns.length - cursor))
            guard found.location != NSNotFound else { return nil }
            if range.location >= found.location, NSMaxRange(range) <= NSMaxRange(found) {
                return (index, NSRange(location: range.location - found.location, length: range.length))
            }
            cursor = NSMaxRange(found)
        }
        return nil
    }

    private func elementFrame(_ element: AXUIElement) -> CGRect? {
        guard let positionValue = attribute(kAXPositionAttribute, of: element), let sizeValue = attribute(kAXSizeAttribute, of: element),
              CFGetTypeID(positionValue) == AXValueGetTypeID(), CFGetTypeID(sizeValue) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &origin), AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// The on-screen part of a field. A scrolling text view reports its whole document as its frame, so clip it to the
    /// enclosing scroll areas and window; otherwise text scrolled out of view gets underlined over other windows.
    private func visibleFrame(of element: AXUIElement) -> CGRect? {
        guard var visible = elementFrame(element) else { return nil }
        var current = element
        // Up to the window, clipping to scroll areas and to the page (a web area), so marks never sit over browser
        // chrome or text scrolled out of a page's own scrolling box.
        for _ in 0..<64 {
            guard let parent = attribute(kAXParentAttribute, of: current), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            current = parent as! AXUIElement
            let role = attribute(kAXRoleAttribute, of: current) as? String
            guard role == kAXScrollAreaRole as String || role == kAXWindowRole as String || role == "AXWebArea",
                  let clip = elementFrame(current) else { continue }
            visible = visible.intersection(clip)
            if role == kAXWindowRole as String { break }
        }
        return visible.isNull || visible.isEmpty ? nil : visible
    }

    /// Accessibility uses a top-left origin on the primary display; AppKit windows use bottom-left.
    private func toCocoa(_ rect: CGRect) -> NSRect {
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        return NSRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    private func report(_ message: String) { onStateChange?(message) }
}

/// The round button by the field being edited (`FieldButtonView`): in the bottom-right corner until the user drags
/// it elsewhere. It never takes focus, so the other app keeps its cursor and selection while the card or menu is open.
private final class FieldButtonPanel: NSPanel {
    var onClick: () -> Void = {}
    /// Right-click or Control-click.
    var onMenu: () -> Void = {}
    var onDragStart: () -> Void = {}
    /// Dropped after a drag, with its new place by the field.
    var onMoved: (ButtonPlacement) -> Void = { _ in }

    private static let size: CGFloat = 26
    /// Movement below this is still a click.
    private static let dragThreshold: CGFloat = 3
    private var shownIssues: Int?
    private var field = NSRect.zero
    private var press: (mouse: NSPoint, origin: NSPoint, dragging: Bool)?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.size, height: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        level = .floating; collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        becomesKeyOnlyIfNeeded = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// `field` is in AppKit screen coordinates.
    func show(at field: NSRect, issues: Int, placement: ButtonPlacement) {
        self.field = field
        // Over another app, the button looks like macOS does, whatever look Simple's windows have.
        let system = SystemWritingAssistant.systemAppearance
        if appearance?.name != system?.name { appearance = system }
        if shownIssues != issues {
            shownIssues = issues
            let host = FirstClickHostingView(rootView: FieldButtonView(issues: issues) { [weak self] in self?.onClick() })
            host.frame = NSRect(x: 0, y: 0, width: Self.size, height: Self.size)
            contentView = host
        }
        // Checks go on while the user drags; they must not pull the button back.
        if press?.dragging != true {
            let screens = NSScreen.screens.map { (frame: $0.frame, visible: $0.visibleFrame) }
            setFrameOrigin(placement.origin(in: field, size: Self.size, screens: screens))
        }
        orderFrontRegardless()
    }

    override func orderOut(_ sender: Any?) {
        press = nil
        super.orderOut(sender)
    }

    /// The mouse is handled here, so one press can be a click or a drag. The SwiftUI button inside still answers
    /// VoiceOver.
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown where event.modifierFlags.contains(.control), .rightMouseDown:
            press = nil
            onMenu()
        case .leftMouseDown:
            press = (NSEvent.mouseLocation, frame.origin, false)
        case .leftMouseDragged:
            guard let press else { return }
            let mouse = NSEvent.mouseLocation
            let moved = NSPoint(x: mouse.x - press.mouse.x, y: mouse.y - press.mouse.y)
            if !press.dragging {
                guard hypot(moved.x, moved.y) >= Self.dragThreshold else { return }
                self.press?.dragging = true
                onDragStart()
            }
            setFrameOrigin(NSPoint(x: press.origin.x + moved.x, y: press.origin.y + moved.y))
        case .leftMouseUp:
            guard let press else { return }
            self.press = nil
            if press.dragging { onMoved(ButtonPlacement(button: frame, in: field)) } else { onClick() }
        case .rightMouseUp, .rightMouseDragged:
            break
        default:
            super.sendEvent(event)
        }
    }
}

/// Lets the first click reach SwiftUI buttons in a panel that never becomes key.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Transparent, click-through window that draws coloured underlines over another app's text.
private final class UnderlineOverlay: NSPanel {
    private let canvas = UnderlineView()

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false; backgroundColor = .clear; hasShadow = false; ignoresMouseEvents = true
        level = .floating; collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = canvas
    }

    func show(_ marks: [(rect: NSRect, job: Job, active: Bool)]) {
        guard let first = marks.first else { orderOut(nil); return }
        let area = marks.dropFirst().reduce(first.rect) { $0.union($1.rect) }.insetBy(dx: -4, dy: -4)
        setFrame(area, display: false)
        canvas.marks = marks.map { (NSRect(x: $0.rect.minX - area.minX, y: $0.rect.minY - area.minY, width: $0.rect.width, height: $0.rect.height), $0.job, $0.active) }
        canvas.needsDisplay = true
        orderFrontRegardless()
    }
}

/// Each job has its own line, so colour is never the only cue: a wave for spelling (red), a solid line for
/// grammar (blue), dots for style (green). A faint flat tint marks the words themselves, a stronger one the words
/// the card is about.
private final class UnderlineView: NSView {
    var marks: [(rect: NSRect, job: Job, active: Bool)] = []

    override func draw(_ dirtyRect: NSRect) {
        for mark in marks {
            let color = mark.job.color
            color.withAlphaComponent(mark.active ? 0.28 : 0.10).setFill()
            mark.rect.fill()
            JobUnderline.draw(mark.job, from: mark.rect.minX, to: mark.rect.maxX, y: mark.rect.minY + 1.5)
        }
    }
}
#endif

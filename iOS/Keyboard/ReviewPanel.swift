import UIKit
import SimpleCore

/// What one card shows for one issue.
struct ReviewCard {
    var id: UUID
    /// Stable across re-checks (position and text), so the strip stays on the same card when new results arrive.
    var key: String
    var kind: IssueKind
    var context: IssueContext
    var replacement: String?
    /// Other fixes, best first; the card offers the first two as one-tap choices.
    var alternatives: [String] = []
    var reason: String
    /// Set when a fix could not be applied; the card stays so the user can ignore it.
    var failure: String?
    var canFixAll: Bool
}

/// The reviewer. It is the first thing the keyboard shows and sizes the keyboard to its content.
/// Top to bottom: a header (which card of how many, or a status; "Check all"; Keys), a strip of cards, one per issue,
/// that the user swipes sideways (the next card peeks in at the edge), and a footer naming the engines that ran.
/// Each card has its own Accept, Ignore and Fix all.
final class ReviewPanel: UIView, UIScrollViewDelegate {
    var onKeys: (() -> Void)?
    var onAccept: ((UUID) -> Void)?
    /// Called with the card's issue and the alternative fix the user picked.
    var onAlternative: ((UUID, String) -> Void)?
    var onIgnore: ((UUID) -> Void)?
    var onFixAll: (() -> Void)?
    var onWholeMessage: (() -> Void)?
    /// Called when the cards' height changed outside a `fittingHeight` call (results shown after a swipe, a text
    /// size change), so the keyboard can be resized to fit.
    var onContentSizeChange: (() -> Void)?

    static let cardRadius: CGFloat = 12
    /// Gap between cards, and how much of the next card shows at the edge so the strip reads as swipeable.
    private static let cardGap: CGFloat = 8
    private static let peek: CGFloat = 24
    private static let margin: CGFloat = 12
    /// Most cards built at once; the header still counts every issue.
    static let maxCards = 40

    // Header
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let statusLabel = UILabel()
    private let wholeButton = CapsuleButton.filled(title: "Check all", background: .tertiarySystemFill, foreground: .simpleAccentText, style: .footnote)
    private let keysButton = CapsuleButton.filled(title: "Keys", background: .tertiarySystemFill, foreground: .label, style: .footnote)

    // Cards
    private let strip = UIScrollView()
    private var stripHeight: NSLayoutConstraint?
    private var cardViews: [IssueCardView] = []
    private var cards: [ReviewCard] = []
    /// Cards that arrived while the user was swiping; shown when the strip comes to rest.
    private var pendingCards: (cards: [ReviewCard], stillChecking: String?)?
    /// While a slower check is still running, a last page says so ("More issues may appear here"), so the first
    /// cards never read as the whole result.
    private let checkingCard = CheckingCardView()
    private var stillChecking: String?
    /// Cards plus the checking page, if shown.
    private var pageCount: Int { cards.count + (stillChecking == nil ? 0 : 1) }
    private var currentIndex = 0
    /// Whether the user has moved the strip (swipe, tap on a peeking card, VoiceOver) since this review opened. Until
    /// then every new result shows the first issue in reading order: results arrive in layers, and an earlier issue
    /// found later (Harper's "wi" after the speller's "Thursda") must not leave the strip on the last card.
    private var userMoved = false
    private var applying = false
    private var laidOutWidth: CGFloat = 0
    /// True inside `fittingHeight`, whose caller resizes the keyboard itself.
    private var isFitting = false

    // All clear
    private let clearView = UIStackView()
    private let clearDetail = UILabel()

    private let footerLabel = UILabel()
    private let languageChip = LanguageChip()
    /// The row of languages the chip opens, inside the panel: a menu would not fit in a keyboard.
    private let languagePicker = UIScrollView()
    private let languageButtons = UIStackView()
    private var languageCode: String?
    private var languageChoices: [String] = []
    private var languagePinned = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        let header = buildHeader()
        buildStrip()
        buildClear()
        footerLabel.font = .preferredFont(forTextStyle: .caption1)
        footerLabel.adjustsFontForContentSizeCategory = true
        footerLabel.textColor = .secondaryLabel
        footerLabel.numberOfLines = 2
        footerLabel.lineBreakMode = .byTruncatingTail

        // The strip runs edge to edge so cards slide out of view at both sides; the rest keeps a 12 pt margin.
        buildLanguagePicker()
        let root = UIStackView(arrangedSubviews: [Self.padded(header), languagePicker, strip, Self.padded(clearView), Self.padded(footerLabel)])
        root.axis = .vertical
        root.spacing = 8
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: leadingAnchor),
            root.trailingAnchor.constraint(equalTo: trailingAnchor),
            root.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            // Top-aligned: the keyboard height is set from `fittingHeight`, so the block never stretches.
            root.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8)
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (panel: ReviewPanel, _) in
            panel.laidOutWidth = 0
            panel.setNeedsLayout()
            panel.onContentSizeChange?()
        }
        showBusy("Checking")
    }

    required init?(coder: NSCoder) { nil }

    /// The height the panel needs at `width`, used to size the keyboard as tightly as possible.
    func fittingHeight(width: CGFloat) -> CGFloat {
        isFitting = true
        defer { isFitting = false }
        layoutCards(width: width)
        let size = systemLayoutSizeFitting(CGSize(width: width, height: 0),
                                           withHorizontalFittingPriority: .required,
                                           verticalFittingPriority: .fittingSizeLevel)
        return ceil(size.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width > 0, bounds.width != laidOutWidth { layoutCards(width: bounds.width) }
    }

    // MARK: States

    /// Shows one card per issue, from the first. Once the user has moved the strip it stays on the card it showed
    /// before (matched by `key`); when that card is gone (fixed or ignored), it shows the card that took its place.
    func show(_ newCards: [ReviewCard], stillChecking: String? = nil) {
        guard !newCards.isEmpty else { return }
        if strip.isDragging || strip.isDecelerating {
            pendingCards = (newCards, stillChecking)
            return
        }
        self.stillChecking = stillChecking
        checkingCard.isHidden = stillChecking == nil
        checkingCard.text = stillChecking ?? ""
        let previousKey = cards.indices.contains(currentIndex) ? cards[currentIndex].key : nil
        let wasShowingCards = !strip.isHidden && !cards.isEmpty
        cards = Array(newCards.prefix(Self.maxCards))
        strip.isHidden = false
        clearView.superview?.isHidden = true

        while cardViews.count < cards.count {
            let view = IssueCardView()
            view.onAccept = { [weak self, weak view] in if let id = view?.issueID { self?.onAccept?(id) } }
            view.onIgnore = { [weak self, weak view] in if let id = view?.issueID { self?.onIgnore?(id) } }
            view.onFixAll = { [weak self] in self?.onFixAll?() }
            view.onAlternative = { [weak self, weak view] word in if let id = view?.issueID { self?.onAlternative?(id, word) } }
            strip.addSubview(view)
            cardViews.append(view)
        }
        for (index, view) in cardViews.enumerated() {
            view.isHidden = index >= cards.count
            if index < cards.count { view.configure(cards[index], applying: applying) }
        }
        if userMoved {
            let kept = previousKey.flatMap { key in cards.firstIndex { $0.key == key } }
            // On the checking page when new cards came in, the first new card takes its place.
            currentIndex = min(kept ?? (wasShowingCards ? currentIndex : 0), pageCount - 1)
        } else {
            currentIndex = 0
        }
        layoutCards(width: bounds.width > 0 ? bounds.width : 390)
        updateProgress(total: newCards.count)
        updateAccessibility()
    }

    /// Nothing found. `stillChecking` true while a slower check runs: the header then says so, never "Looks good".
    func showAllClear(detail: String, stillChecking: Bool = false) {
        hideCards()
        setStatus(stillChecking ? "Checking…" : "Looks good", busy: stillChecking)
        clearView.superview?.isHidden = false
        clearDetail.text = detail
    }

    /// Nothing could check the message's language: say so, never "Looks good", and open the
    /// language row, since the guess may be wrong.
    func showCannotCheck(language name: String) {
        hideCards()
        setStatus("Can't check \(name)", busy: false)
        clearView.superview?.isHidden = false
        clearDetail.text = "This device has no \(name) dictionary, so nothing was checked. If the message is in another language, choose it here."
        showLanguagePicker(true)
    }

    func showBusy(_ text: String) {
        hideCards()
        setStatus(text, busy: true)
        clearView.superview?.isHidden = true
    }

    /// While a fix is being applied the buttons are off, so a second tap cannot start another.
    func setApplying(_ applying: Bool) {
        self.applying = applying
        for view in cardViews { view.setApplying(applying) }
        wholeButton.isEnabled = !applying
        keysButton.isEnabled = !applying
    }

    /// Called with the language the user picked from the label, or `nil` for "Detect Automatically".
    var onChooseLanguage: ((String?) -> Void)?

    /// The language the message is checked in, as a chip in the header. Tapping it opens a row of
    /// `choices` under the header. `nil` hides both.
    func setLanguage(_ code: String?, choices: [String] = [], pinned: Bool = false) {
        let name = code.flatMap { LanguageHysteresis.displayName(of: $0) }
        languageCode = code; languageChoices = choices; languagePinned = pinned
        languageChip.text = name
        languageChip.isHidden = name == nil
        languageChip.accessibilityLabel = name.map { "Checking in \($0)" }
        languageChip.accessibilityHint = "Shows the languages to choose from."
        if name == nil { showLanguagePicker(false) } else if !languagePicker.isHidden { fillLanguagePicker() }
    }

    private func buildLanguagePicker() {
        languagePicker.showsHorizontalScrollIndicator = false
        languagePicker.isHidden = true
        languagePicker.accessibilityLabel = "Languages"
        languageButtons.axis = .horizontal
        languageButtons.spacing = 8
        languageButtons.translatesAutoresizingMaskIntoConstraints = false
        languagePicker.addSubview(languageButtons)
        NSLayoutConstraint.activate([
            languageButtons.leadingAnchor.constraint(equalTo: languagePicker.contentLayoutGuide.leadingAnchor, constant: 12),
            languageButtons.trailingAnchor.constraint(equalTo: languagePicker.contentLayoutGuide.trailingAnchor, constant: -12),
            languageButtons.topAnchor.constraint(equalTo: languagePicker.contentLayoutGuide.topAnchor),
            languageButtons.bottomAnchor.constraint(equalTo: languagePicker.contentLayoutGuide.bottomAnchor),
            languageButtons.heightAnchor.constraint(equalTo: languagePicker.frameLayoutGuide.heightAnchor),
            languagePicker.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        languageChip.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.showLanguagePicker(self.languagePicker.isHidden)
        }, for: .touchUpInside)
    }

    private func showLanguagePicker(_ show: Bool) {
        guard languagePicker.isHidden == show else { return }
        if show { fillLanguagePicker() }
        languagePicker.isHidden = !show
        languageChip.accessibilityValue = show ? "Languages shown" : nil
        onContentSizeChange?()
        if show, let first = languageButtons.arrangedSubviews.first {
            UIAccessibility.post(notification: .layoutChanged, argument: first)
        }
    }

    /// One capsule per language; the current one in the accent colour, then "Detect" when the
    /// user chose the language themselves.
    private func fillLanguagePicker() {
        languageButtons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var options: [(title: String, code: String?, current: Bool)] = languageChoices.compactMap { code in
            LanguageHysteresis.displayName(of: code).map { ($0, code, code == languageCode) }
        }
        if languagePinned { options.append(("Detect automatically", nil, false)) }
        for option in options {
            let button = CapsuleButton.filled(title: option.title, background: .tertiarySystemFill,
                                              foreground: option.current ? .simpleAccentText : .label, style: .footnote)
            button.accessibilityTraits = option.current ? [.button, .selected] : .button
            button.addAction(UIAction { [weak self] _ in
                self?.showLanguagePicker(false)
                if !option.current { self?.onChooseLanguage?(option.code) }
            }, for: .touchUpInside)
            languageButtons.addArrangedSubview(button)
        }
    }

    func setFooter(_ text: String) {
        footerLabel.text = text
        footerLabel.isHidden = text.isEmpty
    }

    // MARK: Strip

    private var cardWidth: CGFloat {
        let width = laidOutWidth > 0 ? laidOutWidth : 390
        return max(44, width - 2 * Self.margin - (pageCount > 1 ? Self.peek : 0))
    }

    private func offset(for index: Int) -> CGFloat { CGFloat(index) * (cardWidth + Self.cardGap) }

    /// Places the cards side by side at `width` and makes them all as tall as the tallest, so swiping never
    /// changes the keyboard's height and the buttons line up from card to card.
    private func layoutCards(width: CGFloat) {
        let before = stripHeight?.constant ?? 0
        defer { if !isFitting, stripHeight?.constant != before { onContentSizeChange?() } }
        laidOutWidth = width
        guard !cards.isEmpty else { stripHeight?.constant = 0; return }
        let cardWidth = self.cardWidth
        var height: CGFloat = 0
        for view in cardViews.prefix(cards.count) {
            let size = view.systemLayoutSizeFitting(CGSize(width: cardWidth, height: 0),
                                                    withHorizontalFittingPriority: .required,
                                                    verticalFittingPriority: .fittingSizeLevel)
            height = max(height, ceil(size.height))
        }
        if stillChecking != nil {
            let size = checkingCard.systemLayoutSizeFitting(CGSize(width: cardWidth, height: 0),
                                                            withHorizontalFittingPriority: .required,
                                                            verticalFittingPriority: .fittingSizeLevel)
            height = max(height, ceil(size.height))
        }
        for (index, view) in cardViews.prefix(cards.count).enumerated() {
            view.frame = CGRect(x: Self.margin + offset(for: index), y: 0, width: cardWidth, height: height)
        }
        checkingCard.frame = CGRect(x: Self.margin + offset(for: cards.count), y: 0, width: cardWidth, height: height)
        // Room after the last page for the margin and the peek, so the last page can come to rest at the left edge.
        let trailing = pageCount > 1 ? Self.margin + Self.peek : Self.margin
        strip.contentSize = CGSize(width: Self.margin + offset(for: pageCount - 1) + cardWidth + trailing, height: height)
        stripHeight?.constant = height
        if !strip.isDragging, !strip.isDecelerating {
            strip.contentOffset = CGPoint(x: offset(for: currentIndex), y: 0)
        }
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        let step = cardWidth + Self.cardGap
        guard step > 0, !cards.isEmpty else { return }
        let position = scrollView.contentOffset.x / step
        var index: Int
        if velocity.x > 0.2 {
            index = Int(position.rounded(.up))
        } else if velocity.x < -0.2 {
            index = Int(position.rounded(.down))
        } else {
            index = Int(position.rounded())
        }
        // One card per swipe, like turning a page.
        index = max(currentIndex - 1, min(currentIndex + 1, index))
        index = max(0, min(pageCount - 1, index))
        targetContentOffset.pointee = CGPoint(x: offset(for: index), y: 0)
        if index != currentIndex { userMoved = true }
        currentIndex = index
        updateProgress(total: nil)
        updateAccessibility()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { settle() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle() }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { settle() }

    /// The strip came to rest: show results that arrived during the swipe.
    private func settle() {
        updateAccessibility()
        if let pending = pendingCards {
            pendingCards = nil
            show(pending.cards, stillChecking: pending.stillChecking)
        }
    }

    /// Moves to the next or previous card (VoiceOver three-finger swipe).
    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        guard !strip.isHidden, !cards.isEmpty else { return false }
        let next: Int
        switch direction {
        case .left, .next: next = currentIndex + 1
        case .right, .previous: next = currentIndex - 1
        default: return false
        }
        guard next >= 0, next < pageCount else { return false }
        userMoved = true
        scroll(to: next)
        UIAccessibility.post(notification: .pageScrolled, argument: statusLabel.text)
        return true
    }

    private var totalIssues = 0

    private func updateProgress(total: Int?) {
        if let total { totalIssues = total }
        if currentIndex >= cards.count {
            setStatus("Checking…", busy: true)
            return
        }
        let progress = totalIssues > 1 ? "\(currentIndex + 1) of \(totalIssues)" : "1 issue"
        // The spinner and "checking" stay in the header while more may come, on every card.
        setStatus(stillChecking == nil ? progress : progress + " · checking", busy: stillChecking != nil)
        if stillChecking != nil { statusLabel.textColor = .label }
    }

    /// Only the card in view is read by VoiceOver and takes taps; the others are off screen or only peek in, so a tap
    /// on the peeking edge brings that card into view (`tappedStrip`) instead of pressing its buttons.
    private func updateAccessibility() {
        for (index, view) in cardViews.enumerated() {
            view.accessibilityElementsHidden = index != currentIndex
            view.isUserInteractionEnabled = index == currentIndex
        }
        checkingCard.accessibilityElementsHidden = currentIndex != cards.count
    }

    @objc private func tappedStrip(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: strip)
        let hit = cardViews.prefix(cards.count).firstIndex { $0.frame.contains(point) }
            ?? (stillChecking != nil && checkingCard.frame.contains(point) ? cards.count : nil)
        guard let index = hit, index != currentIndex else { return }
        userMoved = true
        scroll(to: index)
    }

    private func scroll(to index: Int) {
        guard index >= 0, index < pageCount else { return }
        currentIndex = index
        strip.setContentOffset(CGPoint(x: offset(for: index), y: 0), animated: !UIAccessibility.isReduceMotionEnabled)
        updateProgress(total: nil)
        updateAccessibility()
    }

    private func hideCards() {
        strip.isHidden = true
        cards = []
        pendingCards = nil
        stillChecking = nil
        checkingCard.isHidden = true
        currentIndex = 0
        userMoved = false
        stripHeight?.constant = 0
        for view in cardViews { view.isHidden = true }
    }

    private func setStatus(_ text: String, busy: Bool) {
        statusLabel.text = text
        statusLabel.textColor = busy ? .secondaryLabel : .label
        if busy {
            spinner.isHidden = false
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
    }

    // MARK: Building

    private static func padded(_ view: UIView) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: [view])
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: margin, bottom: 0, trailing: margin)
        return stack
    }

    private func buildHeader() -> UIStackView {
        statusLabel.font = .preferredFont(forTextStyle: .headline)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        spinner.hidesWhenStopped = true

        wholeButton.accessibilityLabel = "Check whole message"
        wholeButton.accessibilityHint = "Reads the whole message by moving the cursor, then puts it back."
        wholeButton.addAction(UIAction { [weak self] _ in self?.onWholeMessage?() }, for: .touchUpInside)
        keysButton.accessibilityLabel = "Show the keyboard"
        keysButton.addAction(UIAction { [weak self] _ in self?.onKeys?() }, for: .touchUpInside)
        for button in [wholeButton, keysButton] {
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        }

        let lead = UIStackView(arrangedSubviews: [spinner, statusLabel])
        lead.spacing = 8
        lead.alignment = .center
        let spacer = UIView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        // The status gives way first, then the language; the buttons never do.
        languageChip.setContentCompressionResistancePriority(.defaultLow + 1, for: .horizontal)
        let header = UIStackView(arrangedSubviews: [lead, languageChip, spacer, wholeButton, keysButton])
        header.spacing = 8
        header.alignment = .center
        return header
    }

    private func buildStrip() {
        strip.delegate = self
        strip.showsHorizontalScrollIndicator = false
        strip.showsVerticalScrollIndicator = false
        strip.alwaysBounceVertical = false
        strip.decelerationRate = .fast
        strip.clipsToBounds = true
        strip.isHidden = true
        checkingCard.isHidden = true
        strip.addSubview(checkingCard)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tappedStrip(_:)))
        tap.cancelsTouchesInView = false
        strip.addGestureRecognizer(tap)
        let height = strip.heightAnchor.constraint(equalToConstant: 0)
        height.isActive = true
        stripHeight = height
    }

    private func buildClear() {
        let shapes = UIStackView(arrangedSubviews: [IssueKind.spelling, .grammar, .style].map { ShapeMarkView(kind: $0, side: 16) })
        shapes.spacing = 8
        shapes.isAccessibilityElement = false
        clearDetail.font = .preferredFont(forTextStyle: .footnote)
        clearDetail.adjustsFontForContentSizeCategory = true
        clearDetail.textColor = .label
        clearDetail.numberOfLines = 2
        clearView.addArrangedSubview(shapes)
        clearView.addArrangedSubview(clearDetail)
        clearView.axis = .horizontal
        clearView.alignment = .center
        clearView.spacing = 12
        clearView.isLayoutMarginsRelativeArrangement = true
        clearView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
        clearView.backgroundColor = .secondarySystemBackground
        clearView.layer.cornerRadius = Self.cardRadius
        clearView.isAccessibilityElement = true
        clearView.accessibilityLabel = "Looks good. No spelling, grammar or style issues found."
    }
}

/// The last page of the strip while a slower check runs: the three shapes and what is still checking. No spinner here
/// (the header has one), so nothing animates continuously in the card row.
final class CheckingCardView: UIView {
    private let label = UILabel()

    var text: String {
        get { label.text ?? "" }
        set { label.text = newValue; accessibilityLabel = newValue }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemBackground
        layer.cornerRadius = ReviewPanel.cardRadius
        translatesAutoresizingMaskIntoConstraints = true
        isAccessibilityElement = true
        let shapes = UIStackView(arrangedSubviews: [IssueKind.spelling, .grammar, .style].map { ShapeMarkView(kind: $0, side: 16) })
        shapes.spacing = 8
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [shapes, label])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 12),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }
}

/// One issue as a card: its kind, the sentence with the fix, other fixes, and Accept, Ignore and Fix all.
final class IssueCardView: UIView {
    var onAccept: (() -> Void)?
    var onIgnore: (() -> Void)?
    var onFixAll: (() -> Void)?
    var onAlternative: ((String) -> Void)?
    private(set) var issueID: UUID?

    private let chip = JobChipView()
    private let contextLabel = UILabel()
    private let reasonLabel = UILabel()
    private let failureLabel = UILabel()
    private let alternativesRow = UIStackView()
    private let orLabel = UILabel()
    private let alternativeButtons = (0..<2).map { _ in CapsuleButton.filled(title: " ", background: .tertiarySystemFill, foreground: .label, style: .footnote) }
    private var shownAlternatives: [String] = []
    private let actions = UIStackView()
    private let acceptButton = CapsuleButton.filled(title: "Accept", background: IssueStyle.fill(.grammar), foreground: IssueStyle.onButton)
    private let ignoreButton = CapsuleButton.filled(title: "Ignore", background: .tertiarySystemFill, foreground: .label)
    private let fixAllButton = CapsuleButton.filled(title: "Accept All", background: IssueStyle.accentFill, foreground: IssueStyle.onButton)
    private var hasFix = false
    private var hasFailure = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemBackground
        layer.cornerRadius = ReviewPanel.cardRadius
        translatesAutoresizingMaskIntoConstraints = true

        contextLabel.font = .preferredFont(forTextStyle: .body)
        contextLabel.numberOfLines = 3
        contextLabel.lineBreakMode = .byTruncatingHead
        reasonLabel.font = .preferredFont(forTextStyle: .footnote)
        // Label colour, as on the app's cards: secondary grey on this fill is about 3:1.
        reasonLabel.textColor = .label
        reasonLabel.numberOfLines = 2
        failureLabel.font = .preferredFont(forTextStyle: .footnote)
        failureLabel.textColor = IssueStyle.ink(.spelling)
        failureLabel.numberOfLines = 2
        for label in [contextLabel, reasonLabel, failureLabel] { label.adjustsFontForContentSizeCategory = true }
        // VoiceOver reads kind, sentence, fix and reason as one element (the sentence); the buttons stay reachable.
        reasonLabel.isAccessibilityElement = false

        // The chip keeps its own width; the spacer takes the rest of the row.
        let chipSpacer = UIView()
        chipSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let title = UIStackView(arrangedSubviews: [chip, chipSpacer])
        title.alignment = .center
        buildAlternatives()

        let text = UIStackView(arrangedSubviews: [title, contextLabel, alternativesRow, reasonLabel, failureLabel])
        text.axis = .vertical
        text.spacing = 4
        text.setCustomSpacing(8, after: title)

        acceptButton.addAction(UIAction { [weak self] _ in self?.onAccept?() }, for: .touchUpInside)
        ignoreButton.accessibilityLabel = "Ignore this issue"
        ignoreButton.addAction(UIAction { [weak self] _ in self?.onIgnore?() }, for: .touchUpInside)
        fixAllButton.accessibilityLabel = "Accept all fixes"
        fixAllButton.addAction(UIAction { [weak self] _ in self?.onFixAll?() }, for: .touchUpInside)
        for button in [acceptButton, ignoreButton, fixAllButton] {
            // 44 pt tall for real: a parent stack's bounds would cut off CapsuleButton's grown hit area.
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            // Little padding of their own: the row stretches them, each by its title, so "Accept All" fits beside two more.
            button.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4)
            actions.addArrangedSubview(button)
        }
        actions.spacing = 8
        actions.distribution = .fillProportionally

        // Buttons sit at the bottom, so they line up across cards of different text lengths.
        let spacer = UIView()
        spacer.setContentHuggingPriority(.init(1), for: .vertical)
        let stack = UIStackView(arrangedSubviews: [text, spacer, actions])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)
        ])
        applySizeCategory()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (card: IssueCardView, _) in card.applySizeCategory() }
    }

    required init?(coder: NSCoder) { nil }

    func configure(_ card: ReviewCard, applying: Bool) {
        issueID = card.id
        chip.kind = card.kind
        contextLabel.attributedText = Self.attributed(card)

        // Other fixes take the reason's line for spelling: "Did you mean to spell …?" adds nothing to a list of words.
        shownAlternatives = card.failure == nil && card.replacement != nil ? Array(card.alternatives.prefix(alternativeButtons.count)) : []
        for (index, button) in alternativeButtons.enumerated() {
            guard index < shownAlternatives.count else { button.isHidden = true; continue }
            let word = shownAlternatives[index]
            button.isHidden = false
            var configuration = button.configuration
            configuration?.attributedTitle = AttributedString(word, attributes: AttributeContainer([.font: UIFont.preferredFont(forTextStyle: .footnote)]))
            button.configuration = configuration
            button.accessibilityLabel = "Change “\(card.context.wrong)” to “\(word)” instead"
        }
        alternativesRow.isHidden = shownAlternatives.isEmpty
        reasonLabel.text = card.reason
        reasonLabel.isHidden = card.reason.isEmpty || (card.kind == .spelling && !shownAlternatives.isEmpty)
        failureLabel.text = card.failure
        failureLabel.isHidden = card.failure == nil

        hasFix = card.replacement != nil
        hasFailure = card.failure != nil
        acceptButton.isHidden = !hasFix
        fixAllButton.isHidden = !card.canFixAll
        var configuration = acceptButton.configuration
        configuration?.baseBackgroundColor = IssueStyle.fill(card.kind)
        configuration?.attributedTitle = AttributedString(card.replacement == "" ? "Remove" : "Accept", attributes: AttributeContainer([.font: UIFont.preferredFont(forTextStyle: .callout)]))
        acceptButton.configuration = configuration
        setApplying(applying)

        let fix = card.replacement.map { $0.isEmpty ? "remove “\(card.context.wrong)”" : "change “\(card.context.wrong)” to “\($0)”" } ?? "no fix offered"
        contextLabel.accessibilityLabel = "\(IssueStyle.spoken(card.kind)). \(fix). \(card.reason)"
        acceptButton.accessibilityLabel = "Accept: \(fix)"
    }

    func setApplying(_ applying: Bool) {
        acceptButton.isEnabled = !applying && hasFix && !hasFailure
        ignoreButton.isEnabled = !applying
        fixAllButton.isEnabled = !applying
        for button in alternativeButtons { button.isEnabled = !applying }
    }

    /// At the accessibility text sizes the rows stack vertically, so long words and big text never overflow the card.
    private func applySizeCategory() {
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        alternativesRow.axis = large ? .vertical : .horizontal
        alternativesRow.alignment = large ? .leading : .center
        orLabel.isHidden = large
        actions.axis = large ? .vertical : .horizontal
    }

    /// "Or [win] [wig]": compact capsules. The row is 44 pt tall, so each capsule answers touches across its full
    /// 44 pt target (`CapsuleButton` grows its hit area, and the row's bounds no longer cut it off).
    private func buildAlternatives() {
        orLabel.text = "Or"
        orLabel.font = .preferredFont(forTextStyle: .footnote)
        orLabel.adjustsFontForContentSizeCategory = true
        orLabel.textColor = .label
        orLabel.isAccessibilityElement = false
        orLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        alternativesRow.addArrangedSubview(orLabel)
        for (index, button) in alternativeButtons.enumerated() {
            var configuration = button.configuration
            configuration?.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12)
            configuration?.titleLineBreakMode = .byTruncatingTail
            button.configuration = configuration
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true
            button.addAction(UIAction { [weak self] _ in
                guard let self, index < self.shownAlternatives.count else { return }
                self.onAlternative?(self.shownAlternatives[index])
            }, for: .touchUpInside)
            alternativesRow.addArrangedSubview(button)
        }
        let spacer = UIView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        alternativesRow.addArrangedSubview(spacer)
        alternativesRow.spacing = 8
        alternativesRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        alternativesRow.isHidden = true
    }

    private static func attributed(_ card: ReviewCard) -> NSAttributedString {
        let body = UIFont.preferredFont(forTextStyle: .body)
        let bold = UIFont.preferredFont(forTextStyle: .headline)
        let result = NSMutableAttributedString(string: card.context.lead, attributes: [.font: body, .foregroundColor: UIColor.label])
        let ink = IssueStyle.ink(card.kind)
        if let replacement = card.replacement {
            result.append(NSAttributedString(string: card.context.wrong, attributes: [.font: body, .foregroundColor: ink, .strikethroughStyle: NSUnderlineStyle.single.rawValue]))
            if !replacement.isEmpty {
                // The fix on a soft fill of the kind's colour, thin spaces inside so the fill doesn't hug the glyphs.
                result.append(NSAttributedString(string: " ", attributes: [.font: body]))
                result.append(NSAttributedString(string: "\u{2009}" + replacement + "\u{2009}", attributes: [
                    .font: bold, .foregroundColor: UIColor.label, .backgroundColor: IssueStyle.tint(card.kind)
                ]))
            }
        } else {
            result.append(NSAttributedString(string: card.context.wrong, attributes: [.font: bold, .foregroundColor: ink, .underlineStyle: NSUnderlineStyle.single.rawValue]))
        }
        result.append(NSAttributedString(string: card.context.tail, attributes: [.font: body, .foregroundColor: UIColor.label]))
        return result
    }
}

/// A small capsule naming the message's language ("Spanish ▾"), so the user can see what the
/// checks assume; tapping it shows the languages to choose from. Flat fill, no border. The capsule is
/// drawn small but the button keeps a 44 pt touch target.
final class LanguageChip: UIButton {
    var text: String? {
        didSet { updateTitle() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        var config = UIButton.Configuration.gray()
        config.cornerStyle = .capsule
        config.baseForegroundColor = .label
        config.baseBackgroundColor = .tertiarySystemFill
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)
        configuration = config
        isHidden = true
        heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    }

    required init?(coder: NSCoder) { nil }

    private func updateTitle() {
        var title = AttributedString(text.map { $0 + " ▾" } ?? "")
        title.font = UIFont.preferredFont(forTextStyle: .footnote)
        configuration?.attributedTitle = title
    }
}

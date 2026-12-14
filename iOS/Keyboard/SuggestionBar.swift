import UIKit
import SimpleCore

/// The strip above the keys: a rewrite button, the top fix as a chip, and a capsule with the issue count
/// whose shapes show which kinds of issue there are. The capsule opens review mode.
final class SuggestionBar: UIView {
    var onRewrite: (() -> Void)?
    var onTopFix: ((ReviewIssue) -> Void)?
    var onIgnore: ((ReviewIssue) -> Void)?
    var onIssues: (() -> Void)?

    private let rewriteButton = UIButton(configuration: .plain())
    private let fixHolder = UIView()
    private let status = UILabel()
    private let issuesButton = CapsuleButton(configuration: .filled())
    private var fixButton: CapsuleButton?

    override init(frame: CGRect) {
        super.init(frame: frame)
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "sparkles")
        configuration.baseForegroundColor = .simpleAccentText
        rewriteButton.configuration = configuration
        rewriteButton.accessibilityLabel = "Rewrite"
        rewriteButton.addAction(UIAction { [weak self] _ in self?.onRewrite?() }, for: .touchUpInside)

        status.font = .preferredFont(forTextStyle: .footnote)
        status.adjustsFontForContentSizeCategory = true
        status.textColor = .secondaryLabel
        issuesButton.addAction(UIAction { [weak self] _ in self?.onIssues?() }, for: .touchUpInside)
        issuesButton.setContentHuggingPriority(.required, for: .horizontal)
        issuesButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        fixHolder.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [rewriteButton, fixHolder, status, issuesButton])
        stack.axis = .horizontal
        stack.spacing = 8
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            rewriteButton.widthAnchor.constraint(equalToConstant: 44),
            rewriteButton.heightAnchor.constraint(equalToConstant: 44)
        ])
        showStatus("Simple", canRewrite: false)
    }

    required init?(coder: NSCoder) { nil }

    /// `topFix` is the issue offered as a chip; `issues` is everything found.
    func show(topFix: ReviewIssue?, issues: [ReviewIssue], hasText: Bool) {
        rewriteButton.isEnabled = hasText
        fixButton?.removeFromSuperview()
        fixButton = nil
        if let topFix, topFix.replacement != nil {
            let button = chip(for: topFix)
            fixHolder.addSubview(button)
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.leadingAnchor.constraint(equalTo: fixHolder.leadingAnchor),
                button.trailingAnchor.constraint(lessThanOrEqualTo: fixHolder.trailingAnchor),
                button.centerYAnchor.constraint(equalTo: fixHolder.centerYAnchor)
            ])
            fixButton = button
        }
        fixHolder.isHidden = fixButton == nil
        status.isHidden = fixButton != nil || !issues.isEmpty
        status.text = hasText ? "Looks good" : "Simple"
        updateIssuesButton(issues)
    }

    /// Shown in place of the chip while a panel is open, or while the check runs.
    func showStatus(_ text: String, canRewrite: Bool = true) {
        fixButton?.removeFromSuperview()
        fixButton = nil
        fixHolder.isHidden = true
        status.isHidden = false
        status.text = text
        rewriteButton.isEnabled = canRewrite
        issuesButton.isHidden = true
    }

    private func updateIssuesButton(_ issues: [ReviewIssue]) {
        issuesButton.isHidden = issues.isEmpty
        guard !issues.isEmpty else { return }
        let kinds = IssueKind.allCases.filter { kind in issues.contains { $0.kind == kind } }
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = .tertiarySystemFill
        configuration.baseForegroundColor = .label
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
        configuration.image = IssueStyle.markers(kinds)
        configuration.imagePadding = 8
        let title = issues.count == 1 ? "1 issue" : "\(issues.count) issues"
        configuration.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: UIFont.preferredFont(forTextStyle: .footnote)]))
        issuesButton.configuration = configuration
        issuesButton.titleLabel?.adjustsFontForContentSizeCategory = true
        let spoken = kinds.map { IssueStyle.spoken($0) }.joined(separator: ", ")
        issuesButton.accessibilityLabel = "\(title): \(spoken)"
        issuesButton.accessibilityHint = "Opens review mode."
    }

    private func chip(for issue: ReviewIssue) -> CapsuleButton {
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = IssueStyle.shape(issue.kind).withAlphaComponent(0.18)
        configuration.baseForegroundColor = .label
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
        configuration.image = IssueStyle.marker(issue.kind, side: 10)
        configuration.imagePadding = 8
        let replacement = issue.replacement ?? ""
        let text = replacement.isEmpty ? "Delete \(issue.original)" : "\(issue.original) → \(replacement)"
        configuration.attributedTitle = AttributedString(text, attributes: AttributeContainer([.font: UIFont.preferredFont(forTextStyle: .callout)]))
        configuration.titleLineBreakMode = .byTruncatingTail
        let button = CapsuleButton(configuration: configuration)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.accessibilityLabel = replacement.isEmpty ? "Delete \(issue.original)" : "Change \(issue.original) to \(replacement)"
        button.accessibilityHint = "Press and hold to ignore."
        button.addAction(UIAction { [weak self] _ in self?.onTopFix?(issue) }, for: .touchUpInside)
        button.onHold = { [weak self] in self?.onIgnore?(issue) }
        return button
    }
}

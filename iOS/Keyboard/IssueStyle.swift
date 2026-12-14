import UIKit
import SimpleCore

/// The shape and colours of each kind of issue: spelling is a red circle, grammar a blue square,
/// style a green triangle. Flat fills only.
enum IssueStyle {
    private static func hex(_ value: Int) -> UIColor {
        UIColor(red: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    /// The colour of the shape itself.
    static func shape(_ kind: IssueKind) -> UIColor {
        switch kind {
        case .spelling: hex(0xFF3B30)
        case .grammar: hex(0x007AFF)
        case .style: hex(0x34C759)
        }
    }

    /// Dark variant for button fills with white text and for text in light mode.
    static func dark(_ kind: IssueKind) -> UIColor {
        switch kind {
        case .spelling: hex(0xD70015)
        case .grammar: hex(0x0040DD)
        case .style: hex(0x248A3D)
        }
    }

    /// Text in the kind's colour: the dark variant on light backgrounds, the shape colour on dark ones.
    static func ink(_ kind: IssueKind) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? shape(kind) : dark(kind) }
    }

    static let onButton = UIColor(white: 1, alpha: 1)

    static func title(_ kind: IssueKind) -> String { kind.rawValue }

    static func spoken(_ kind: IssueKind) -> String {
        switch kind {
        case .spelling: "spelling, red circle"
        case .grammar: "grammar, blue square"
        case .style: "style, green triangle"
        }
    }

    /// The shape drawn in the kind's colour, for use in a button configuration.
    static func marker(_ kind: IssueKind, side: CGFloat = 10) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            shape(kind).setFill()
            path(kind, in: CGRect(x: 0, y: 0, width: side, height: side)).fill()
        }.withRenderingMode(.alwaysOriginal)
    }

    /// Up to three markers side by side, one per kind present.
    static func markers(_ kinds: [IssueKind], side: CGFloat = 10, spacing: CGFloat = 4) -> UIImage? {
        guard !kinds.isEmpty else { return nil }
        let width = CGFloat(kinds.count) * side + CGFloat(kinds.count - 1) * spacing
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: side)).image { _ in
            for (index, kind) in kinds.enumerated() {
                shape(kind).setFill()
                path(kind, in: CGRect(x: CGFloat(index) * (side + spacing), y: 0, width: side, height: side)).fill()
            }
        }.withRenderingMode(.alwaysOriginal)
    }

    static func path(_ kind: IssueKind, in rect: CGRect) -> UIBezierPath {
        switch kind {
        case .spelling:
            return UIBezierPath(ovalIn: rect)
        case .grammar:
            return UIBezierPath(rect: rect.insetBy(dx: rect.width * 0.08, dy: rect.height * 0.08))
        case .style:
            let path = UIBezierPath()
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.close()
            return path
        }
    }
}

/// A plain shape in an issue colour.
final class ShapeMarkView: UIView {
    var kind: IssueKind { didSet { setNeedsDisplay() } }

    init(kind: IssueKind, side: CGFloat) {
        self.kind = kind
        super.init(frame: CGRect(x: 0, y: 0, width: side, height: side))
        backgroundColor = .clear
        isOpaque = false
        isAccessibilityElement = false
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: side).isActive = true
        heightAnchor.constraint(equalToConstant: side).isActive = true
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ rect: CGRect) {
        IssueStyle.shape(kind).setFill()
        IssueStyle.path(kind, in: bounds).fill()
    }
}

/// A button whose touch area is at least 44 pt tall even when it is drawn smaller.
final class CapsuleButton: UIButton {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let grow = max(0, 44 - bounds.height) / 2
        return bounds.insetBy(dx: 0, dy: -grow).contains(point)
    }

    var onHold: (() -> Void)? {
        didSet {
            guard onHold != nil, gestureRecognizers?.isEmpty ?? true else { return }
            addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(held(_:))))
        }
    }

    @objc private func held(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began { onHold?() }
    }

    /// A filled capsule with a text style font.
    static func filled(title: String, background: UIColor, foreground: UIColor, style: UIFont.TextStyle = .callout) -> CapsuleButton {
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = background
        configuration.baseForegroundColor = foreground
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
        configuration.attributedTitle = AttributedString(title, attributes: AttributeContainer([.font: UIFont.preferredFont(forTextStyle: style)]))
        let button = CapsuleButton(configuration: configuration)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.titleLabel?.numberOfLines = 1
        return button
    }
}

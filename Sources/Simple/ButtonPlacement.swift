import CoreGraphics
import Foundation

/// Where the field button sits: its distance from the nearest corner of the field, so it keeps its place when the
/// field grows, moves or is another size. The user drags it; the place is remembered for each app.
struct ButtonPlacement: Codable, Equatable {
    /// Which edges the distances are measured from.
    var fromRight: Bool
    var fromTop: Bool
    /// From that edge inwards to the button's own edge, in points; negative is outside the field.
    var x: CGFloat
    var y: CGFloat

    /// The bottom-right corner, just inside the field.
    static let standard = ButtonPlacement(fromRight: true, fromTop: false, x: 6, y: 6)

    init(fromRight: Bool, fromTop: Bool, x: CGFloat, y: CGFloat) {
        self.fromRight = fromRight; self.fromTop = fromTop; self.x = x; self.y = y
    }

    /// The placement that puts the button where `button` is now. Both rects are in AppKit screen coordinates.
    init(button: CGRect, in field: CGRect) {
        fromRight = button.midX >= field.midX
        fromTop = button.midY >= field.midY
        x = fromRight ? field.maxX - button.maxX : button.minX - field.minX
        y = fromTop ? field.maxY - button.maxY : button.minY - field.minY
    }

    /// The button's origin for `field`, on the screen it falls on: a field can span two. Off every screen, the one
    /// showing most of the field.
    func origin(in field: CGRect, size: CGFloat, screens: [(frame: CGRect, visible: CGRect)]) -> CGPoint {
        let free = CGPoint(x: fromRight ? field.maxX - x - size : field.minX + x, y: fromTop ? field.maxY - y - size : field.minY + y)
        let centre = CGPoint(x: free.x + size / 2, y: free.y + size / 2)
        func shared(_ frame: CGRect) -> CGFloat {
            let common = frame.intersection(field)
            return common.isNull ? 0 : common.width * common.height
        }
        let screen = screens.first { $0.frame.contains(centre) } ?? screens.max { shared($0.frame) < shared($1.frame) }
        return origin(in: field, size: size, visible: screen?.visible ?? field)
    }

    /// The button's origin for `field`, kept whole on the screen's `visible` part.
    func origin(in field: CGRect, size: CGFloat, visible: CGRect) -> CGPoint {
        let left = fromRight ? field.maxX - x - size : field.minX + x
        let bottom = fromTop ? field.maxY - y - size : field.minY + y
        return CGPoint(x: min(max(left, visible.minX), max(visible.minX, visible.maxX - size)),
                       y: min(max(bottom, visible.minY), max(visible.minY, visible.maxY - size)))
    }
}

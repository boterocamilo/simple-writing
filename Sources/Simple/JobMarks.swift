import AppKit
import SwiftUI
import SimpleCore

/// The job shapes as small images for AppKit menus and the menu bar (CLAUDE.md, "Visual language").
enum JobMark {
    /// A flat red circle, blue square or green triangle.
    static func image(_ job: Job, side: CGFloat = 10) -> NSImage {
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            job.color.setFill()
            path(job, in: rect).fill()
            return true
        }
        image.accessibilityDescription = job.title
        return image
    }

    /// The app mark: circle, square and triangle side by side. As a template it follows the menu bar's colours.
    static func appMark(height: CGFloat = 12, template: Bool) -> NSImage {
        let gap = height * 0.25
        let size = NSSize(width: height * 3 + gap * 2, height: height)
        let image = NSImage(size: size, flipped: false) { _ in
            for (index, job) in [Job.spelling, .grammar, .style].enumerated() {
                let rect = NSRect(x: CGFloat(index) * (height + gap), y: 0, width: height, height: height)
                (template ? NSColor.labelColor : job.color).setFill()
                path(job, in: rect.insetBy(dx: job == .grammar ? height * 0.06 : 0, dy: job == .grammar ? height * 0.06 : 0)).fill()
            }
            return true
        }
        image.isTemplate = template
        image.accessibilityDescription = "Simple"
        return image
    }

    private static func path(_ job: Job, in rect: NSRect) -> NSBezierPath {
        switch job {
        case .spelling:
            return NSBezierPath(ovalIn: rect)
        case .grammar:
            return NSBezierPath(rect: rect)
        case .style:
            let path = NSBezierPath()
            path.move(to: NSPoint(x: rect.midX, y: rect.maxY))
            path.line(to: NSPoint(x: rect.maxX, y: rect.minY))
            path.line(to: NSPoint(x: rect.minX, y: rect.minY))
            path.close()
            return path
        }
    }
}

/// The app mark in SwiftUI, compact enough for the field button.
struct AppMarkView: View {
    var side: CGFloat = 5

    var body: some View {
        HStack(spacing: side * 0.3) {
            KindMark(job: .spelling, side: side)
            KindMark(job: .grammar, side: side)
            KindMark(job: .style, side: side)
        }
        .accessibilityHidden(true)
    }
}

/// The round button at the corner of the field being checked: the app mark when all is clear, the number of
/// suggestions on an accent badge otherwise. Flat material, no shadow.
struct FieldButtonView: View {
    let issues: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(.regularMaterial)
                if issues == 0 {
                    AppMarkView(side: 5)
                } else {
                    Text("\(min(issues, 99))")
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(Color(nsColor: .alternateSelectedControlTextColor))
                        .padding(.horizontal, 4)
                        .frame(minWidth: 20, minHeight: 20)
                        .background(Capsule().fill(Color(nsColor: .simpleAccent)))
                }
            }
            .frame(width: 26, height: 26)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Simple: suggestions, rewrite and translate")
        .accessibilityLabel(issues == 0 ? "Simple, no suggestions" : "Simple, \(issues) suggestion\(issues == 1 ? "" : "s")")
    }
}

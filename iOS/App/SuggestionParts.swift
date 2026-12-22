import SwiftUI
import UIKit
import SimpleCore

// The suggestion pieces of the Mac app, for the iOS editor: the job as a soft chip, the change as
// before → after with the fix on a soft fill, and the fix on a button in the job's colour.

/// The job's shape and name on a soft capsule of its colour. The name stays in full-contrast label colour
/// (the accessibility audit failed red caption text); the shape carries the colour.
struct JobChip: View {
    let job: WritingSuggestion.Job

    var body: some View {
        HStack(spacing: 4) {
            JobShape(job: job)
                .frame(width: 8, height: 8)
            Text(job.rawValue).font(.footnote.weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color(uiColor: job.tint), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// Red circle, blue square or green triangle, flat.
struct JobShape: View {
    let job: WritingSuggestion.Job

    var body: some View {
        Group {
            switch job {
            case .spelling: Circle().fill(Color(job.color))
            case .grammar: Rectangle().fill(Color(job.color))
            case .style: JobTriangle().fill(Color(job.color))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct JobTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// The three shapes, for "nothing found".
struct JobShapes: View {
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 12

    var body: some View {
        HStack(spacing: 4) {
            ForEach([WritingSuggestion.Job.spelling, .grammar, .style], id: \.self) { JobShape(job: $0).frame(width: side, height: side) }
        }
        .accessibilityHidden(true)
    }
}

/// Before and after: the words as they are, struck through, then the fix on a soft fill of the job's colour.
/// Side by side when they fit, stacked when they don't (always at the accessibility text sizes).
struct SwapLine: View {
    let suggestion: WritingSuggestion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let replacement = suggestion.replacement {
            ViewThatFits(in: .horizontal) {
                if !typeSize.isAccessibilitySize {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { parts(replacement, stacked: false) }
                }
                VStack(alignment: .leading, spacing: 4) { parts(replacement, stacked: true) }
            }
            .font(.callout)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(replacement.isEmpty
                ? "Remove “\(suggestion.original)”"
                : "“\(suggestion.original)” becomes “\(replacement)”")
        }
    }

    @ViewBuilder private func parts(_ replacement: String, stacked: Bool) -> some View {
        // Label colour, not secondary grey (the contrast audit); the strike line says it is the old text.
        Text(suggestion.original)
            .strikethrough()
            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
        if !replacement.isEmpty {
            if !stacked {
                Image(systemName: "arrow.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Text(replacement)
                .fontWeight(.semibold)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(uiColor: suggestion.job.tint), in: RoundedRectangle(cornerRadius: SimpleRadius.control))
        }
    }
}

/// A flat capsule in `color`, darkened only as far as its white label needs to pass 4.5:1. 44 pt tall.
struct FilledButtonStyle: ButtonStyle {
    let color: UIColor
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let fill = color.readableUnderWhiteText(dark: scheme == .dark)
        return configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(Color(uiColor: UIColor(white: 1, alpha: 1)))
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(Capsule().fill(Color(uiColor: fill)))
            .opacity(configuration.isPressed ? 0.8 : (isEnabled ? 1 : 0.5))
            .contentShape(Capsule())
    }
}

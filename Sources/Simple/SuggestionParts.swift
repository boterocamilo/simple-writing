import AppKit
import SwiftUI
import SimpleCore

// Pieces shared by the floating suggestion card and the window's suggestion list, so a suggestion reads the
// same everywhere: its job as a soft chip, the change as before → after, and the fix on a button in the
// job's colour.

/// The job's shape and name on a soft capsule of its colour.
struct JobChip: View {
    let job: Job
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 4) {
            KindMark(job: job, side: 8)
            Text(job.title).font(.footnote.weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(job.swiftUIColor.opacity(Job.tintOpacity(dark: scheme == .dark)), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// Before and after: the words as they are, struck through, then the fix on a soft fill of the job's colour.
/// Side by side when they fit, stacked when they don't. Nothing is drawn for a suggestion with no fix.
struct SwapLine: View {
    let suggestion: WritingSuggestion
    var font: Font = .title3
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let replacement = suggestion.replacement {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { parts(replacement, stacked: false) }
                VStack(alignment: .leading, spacing: 4) { parts(replacement, stacked: true) }
            }
            .font(font)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(replacement.isEmpty
                ? "Remove “\(suggestion.original)”"
                : "“\(suggestion.original)” becomes “\(replacement)”")
        }
    }

    @ViewBuilder private func parts(_ replacement: String, stacked: Bool) -> some View {
        Text(suggestion.original)
            .strikethrough()
            .foregroundStyle(.secondary)
            .lineLimit(2)
        if !replacement.isEmpty {
            if !stacked {
                Image(systemName: "arrow.right")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Text(replacement)
                .fontWeight(.semibold)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(suggestion.job.swiftUIColor.opacity(Job.tintOpacity(dark: scheme == .dark)), in: RoundedRectangle(cornerRadius: SimpleRadius.control))
        }
    }
}

/// Where this suggestion sits among those on screen: one small shape per suggestion in its job's colour (this
/// one larger and full strength, the others faint), then "2 of 5". Past eight the shapes go and the count stays.
struct SuggestionDots: View {
    let jobs: [Job]
    let index: Int

    var body: some View {
        HStack(spacing: 8) {
            if jobs.count <= 8 {
                HStack(spacing: 4) {
                    ForEach(Array(jobs.enumerated()), id: \.offset) { offset, job in
                        KindMark(job: job, side: offset == index ? 8 : 6)
                            .opacity(offset == index ? 1 : 0.35)
                    }
                }
            }
            Text("\(index + 1) of \(jobs.count)")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Suggestion \(index + 1) of \(jobs.count)")
    }
}

/// The privacy half-disc and "Checked on this Mac": everything Simple checks stays on the device.
struct OnDeviceLine: View {
    var body: some View {
        HStack(spacing: 4) {
            PrivacyMark()
            Text("Checked on this Mac")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

/// The fix, on a button in the job's colour: "Accept", or "Remove" when the fix is to delete the words. Nothing for
/// a suggestion with no fix.
struct AcceptButton: View {
    let suggestion: WritingSuggestion
    var tip = "Put this into your text"
    let action: () -> Void

    var body: some View {
        if let replacement = suggestion.replacement {
            Button(replacement.isEmpty ? "Remove" : "Accept", action: action)
                .buttonStyle(FilledButtonStyle(color: suggestion.job.color))
                .help(tip)
                .accessibilityLabel(replacement.isEmpty ? "Remove “\(suggestion.original)”" : "Accept: replace “\(suggestion.original)” with “\(replacement)”")
        }
    }
}

/// The round close button of every card and notice.
struct CloseButton: View {
    var label = "Close"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.footnote.weight(.bold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .background(.fill.tertiary, in: Circle())
                .contentShape(Circle())
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// A flat capsule in `color`, darkened only as far as its white label needs to pass 4.5:1, so each colour
/// keeps as much of itself as it can. Drawn by hand, so it keeps its colour in the card's panel, which is
/// never the key window (a standard prominent button would dim).
struct FilledButtonStyle: ButtonStyle {
    let color: NSColor
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let base = color.readableUnderWhiteText(dark: scheme == .dark)
        let fill = configuration.isPressed ? (base.blended(withFraction: 0.15, of: .shadowColor) ?? base) : base
        return configuration.label
            .font(.callout.weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(Color(nsColor: .alternateSelectedControlTextColor))
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color(nsColor: fill)))
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Capsule())
    }
}

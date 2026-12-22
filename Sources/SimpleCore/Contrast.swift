#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// Contrast for filled buttons with a white label: how far a colour must be darkened for its label to pass
/// WCAG AA (4.5:1), so every job colour keeps as much of itself as it can and none is darkened by a flat amount.
public enum Contrast {
    /// The contrast AA asks of body text.
    public static let minimum = 4.5

    /// WCAG contrast of white against an sRGB colour (components 0…1).
    public static func againstWhite(red: Double, green: Double, blue: Double) -> Double {
        func linear(_ c: Double) -> Double {
            let c = min(max(c, 0), 1)
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        return 1.05 / (luminance + 0.05)
    }

    /// How far to blend the colour toward black (0…1, in steps of 5 %) for white text on it to reach 4.5:1.
    public static func darkening(red: Double, green: Double, blue: Double) -> Double {
        for step in 0...20 {
            let keep = 1 - Double(step) * 0.05
            if againstWhite(red: red * keep, green: green * keep, blue: blue * keep) >= minimum { return Double(step) * 0.05 }
        }
        return 1
    }
}

public extension PlatformColor {
    /// This colour as drawn in the light or dark appearance, darkened only as far as a white label on it needs
    /// to pass 4.5:1.
    func readableUnderWhiteText(dark: Bool) -> PlatformColor {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        #if canImport(AppKit)
        var resolved: NSColor?
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            resolved = self.usingColorSpace(.sRGB)
        }
        guard let resolved else { return self }
        resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        #else
        let resolved = resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        guard resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return self }
        #endif
        let (r, g, b) = (min(max(red, 0), 1), min(max(green, 0), 1), min(max(blue, 0), 1))
        let keep = 1 - CGFloat(Contrast.darkening(red: Double(r), green: Double(g), blue: Double(b)))
        return PlatformColor(red: r * keep, green: g * keep, blue: b * keep, alpha: alpha)
    }
}

#if canImport(UIKit)
public extension WritingSuggestion.Job {
    /// The soft fill behind the job's name and its fix, the same in the app and on the keyboard.
    var tint: UIColor {
        let color = color
        return UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            return color.resolvedColor(with: traits).withAlphaComponent(Self.tintOpacity(dark: dark))
        }
    }
}
#endif

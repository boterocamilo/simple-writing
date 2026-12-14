import Foundation

/// Which languages the Firefox Translations catalogue can translate, ported from Plain's
/// `languages.js` (catalogue read 2026-11-27). Every pair goes through English. Only pairs with
/// one shared vocabulary are listed, because that is what the engine loads, so translating
/// into Japanese or Chinese is not offered. `LanguagePackManager` still checks the live
/// catalogue before downloading anything.
public enum BergamotLanguages {

    /// Languages text can be translated into.
    public static let targets: [String] = [
        "en", "af", "ar", "az", "be", "bg", "bn", "bs", "ca", "cs", "da", "de", "el", "es", "et", "eu",
        "fa", "fi", "fr", "gl", "gu", "he", "hi", "hr", "hu", "id", "is", "it", "kn", "ko", "lt", "lv",
        "ml", "mr", "ms", "nb", "nl", "pl", "pt", "ro", "ru", "sk", "sl", "sq", "sr", "sv", "ta", "te",
        "th", "tl", "tr", "ug", "uk", "ur", "vi"
    ]

    /// Languages text can be translated from. `ja`, `mt`, `nn` and `zh-Hans` are sources only;
    /// `zh-Hans` doesn't fit the 4-character pair keys yet, so `legs` refuses it.
    public static let sources: [String] = targets + ["ja", "mt", "nn", "zh-Hans"]

    /// Maps what language detection reports onto catalogue codes: `no` → `nb`, `iw` → `he`,
    /// `in` → `id`, `fil` → `tl`, regional variants to their base, Chinese to `zh-Hans`/`zh-Hant`.
    public static func normalize(_ code: String?) -> String? {
        guard let code else { return nil }
        let lower = code.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "_", with: "-").lowercased()
        guard !lower.isEmpty else { return nil }
        if lower.hasPrefix("zh") {
            return ["hant", "-tw", "-hk", "-mo"].contains { lower.contains($0) } ? "zh-Hant" : "zh-Hans"
        }
        let base = String(lower.split(separator: "-").first ?? Substring(lower))
        let aliases = ["no": "nb", "iw": "he", "in": "id", "fil": "tl", "jw": "jv"]
        return aliases[base] ?? base
    }

    /// The pair keys to chain for `from` → `to`, or `nil` when the catalogue can't do it.
    public static func legs(from: String, to: String) -> [String]? {
        guard sources.contains(from), targets.contains(to) else { return nil }
        return BergamotModelCatalog.legs(from: from, to: to)
    }

    /// The language's name in `locale`, such as "Danish", or the code when it has none.
    public static func name(of code: String, in locale: Locale = .current) -> String {
        locale.localizedString(forIdentifier: code) ?? code
    }
}

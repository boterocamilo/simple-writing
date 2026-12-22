import Foundation

/// Keeping suggestions through an edit. The on-device model answers a second or more after the text changes, so
/// without this, accepting one fix would drop every other finding of its until the next answer.
public enum SuggestionCarry {
    /// The one span in which `old` and `new` differ: its range in `old`, and its length in `new` (UTF-16).
    public static func edit(from old: String, to new: String) -> (range: NSRange, newLength: Int) {
        let before = Array(old.utf16), after = Array(new.utf16)
        let shortest = min(before.count, after.count)
        var prefix = 0
        while prefix < shortest, before[prefix] == after[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < shortest - prefix, before[before.count - 1 - suffix] == after[after.count - 1 - suffix] { suffix += 1 }
        return (NSRange(location: prefix, length: before.count - prefix - suffix), after.count - prefix - suffix)
    }

    /// The suggestions made for `old` that still hold in `new`: those the edit did not touch, moved along with their
    /// text. One whose words were edited, or typed right up against, is dropped, as is any whose text no longer matches.
    public static func carried(_ suggestions: [WritingSuggestion], from old: String, to new: String) -> [WritingSuggestion] {
        guard !suggestions.isEmpty else { return [] }
        let change = edit(from: old, to: new)
        if change.range.length == 0, change.newLength == 0 { return suggestions }
        let text = new as NSString
        return suggestions.compactMap { suggestion in
            let moved: WritingSuggestion
            if NSMaxRange(suggestion.range) < change.range.location {
                moved = suggestion
            } else if suggestion.range.location > NSMaxRange(change.range) {
                moved = suggestion.shifted(by: change.newLength - change.range.length)
            } else {
                return nil
            }
            guard NSMaxRange(moved.range) <= text.length,
                  (text.substring(with: moved.range) as NSString).isEqual(to: moved.original) else { return nil }
            return moved
        }
    }

    /// The suggestion to show after the one at `location` was dealt with: the first at or after it, else the first
    /// in the text, nil when none are left.
    public static func next(in suggestions: [WritingSuggestion], from location: Int) -> WritingSuggestion? {
        let ordered = suggestions.sorted { $0.range.location < $1.range.location }
        return ordered.first { $0.range.location >= location } ?? ordered.first
    }

    /// The same finding once `old` became `new`: the one with its words and its fix, nearest to where the edit took it.
    public static func moved(_ suggestion: WritingSuggestion, in suggestions: [WritingSuggestion], from old: String, to new: String) -> WritingSuggestion? {
        let change = edit(from: old, to: new)
        var place = suggestion.range.location
        if place >= NSMaxRange(change.range) { place += change.newLength - change.range.length }
        return suggestions.filter { $0.title == suggestion.title && $0.original == suggestion.original && $0.replacement == suggestion.replacement }
            .min { abs($0.range.location - place) < abs($1.range.location - place) }
    }

    /// `text` with every fix put in, last first so the earlier ranges stay valid. A fix whose words changed,
    /// or that overlaps one already made, is left out.
    public static func applyingAll(_ suggestions: [WritingSuggestion], to text: String) -> String {
        let edited = NSMutableString(string: text)
        var limit = edited.length
        for suggestion in suggestions.sorted(by: { $0.range.location > $1.range.location }) {
            guard let replacement = suggestion.replacement, NSMaxRange(suggestion.range) <= limit,
                  edited.substring(with: suggestion.range) == suggestion.original else { continue }
            edited.replaceCharacters(in: suggestion.range, with: replacement)
            limit = suggestion.range.location
        }
        return edited as String
    }
}

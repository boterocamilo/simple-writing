import Foundation

/// Splits text into the lines a translator should see and everything it shouldn't: line breaks,
/// indentation, list markers, and lines without letters. Joining the translations back keeps
/// the original layout, so a translated list is still a list.
public struct TranslationLayout: Equatable, Sendable {

    public enum Piece: Equatable, Sendable {
        /// Words to translate.
        case text(String)
        /// Kept as is: whitespace, line breaks, list markers, numbers-only lines.
        case literal(String)
    }

    public let pieces: [Piece]

    public init(_ text: String) {
        var pieces: [Piece] = []
        func literal(_ string: Substring) {
            guard !string.isEmpty else { return }
            if case .literal(let previous)? = pieces.last {
                pieces[pieces.count - 1] = .literal(previous + string)
            } else {
                pieces.append(.literal(String(string)))
            }
        }
        var rest = Substring(text)
        while !rest.isEmpty {
            let lineEnd = rest.firstIndex(where: \.isNewline) ?? rest.endIndex
            var line = rest[rest.startIndex..<lineEnd]
            let breakEnd = rest[lineEnd...].prefix(while: \.isNewline).endIndex
            let lineBreaks = rest[lineEnd..<breakEnd]
            rest = rest[breakEnd...]

            let marker = Self.leadingMarker(of: line)
            literal(line[line.startIndex..<marker])
            line = line[marker...]
            let coreEnd = line.lastIndex(where: { !$0.isWhitespace }).map(line.index(after:)) ?? line.startIndex
            let core = line[line.startIndex..<coreEnd]
            if core.rangeOfCharacter(from: .letters) != nil {
                pieces.append(.text(String(core)))
            } else {
                literal(core)
            }
            literal(line[coreEnd...])
            literal(lineBreaks)
        }
        self.pieces = pieces
    }

    /// The lines to translate, in order. Repeats are kept; translators deduplicate.
    public var segments: [String] {
        pieces.compactMap { if case .text(let text) = $0 { text } else { nil } }
    }

    /// The text rebuilt with each line replaced by its translation; untranslated lines stay.
    public func joined(with translations: [String: String]) -> String {
        pieces.map { piece in
            switch piece {
            case .text(let text): translations[text] ?? text
            case .literal(let literal): literal
            }
        }.joined()
    }

    /// End of the indentation and list marker at the start of `line` ("  - ", "1. ", "• ").
    private static func leadingMarker(of line: Substring) -> Substring.Index {
        var index = line.firstIndex(where: { !$0.isWhitespace || $0.isNewline }) ?? line.endIndex
        let afterIndent = index
        if index < line.endIndex, "-*•‣◦–".contains(line[index]) {
            index = line.index(after: index)
        } else {
            let digits = line[index...].prefix(while: \.isASCII).prefix(while: \.isNumber)
            if !digits.isEmpty, digits.count <= 3, digits.endIndex < line.endIndex, ".)".contains(line[digits.endIndex]) {
                index = line.index(after: digits.endIndex)
            } else {
                return afterIndent
            }
        }
        // A marker only counts when whitespace follows it ("-5 °C" is not a list item).
        guard index < line.endIndex, line[index].isWhitespace else { return afterIndent }
        return line[index...].firstIndex(where: { !$0.isWhitespace }) ?? line.endIndex
    }
}

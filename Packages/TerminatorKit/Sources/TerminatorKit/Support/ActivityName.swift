import Foundation

/// An activity's new name, tidied as the server tidies it (`services/names.tidy`) and checked as
/// it checks it (blank is refused, and so is more than 255 characters). Every rename goes
/// through it before it's queued, whether typed in the app, typed into a notification or picked
/// from the presets, so nothing the server would refuse waits in the outbox, and the name shown
/// here is the name the server keeps.
///
/// It works on Unicode scalars, as the server's Python works on code points: Swift's characters
/// would join a zero-width joiner or a flag's tag characters onto the letter before them.
public enum ActivityName {
    /// The server's `max_length`, counted as Python counts: Unicode scalars.
    public static let maxLength = 255

    /// Begins a subdivision flag (Scotland's, Wales's), which tag characters then finish.
    private static let blackFlag: Unicode.Scalar = "\u{1F3F4}"
    /// "Show as emoji": some keyboards put one between the black flag and its tags.
    private static let variationSelector: Unicode.Scalar = "\u{FE0F}"

    /// As Python's `str.isspace`: Unicode's whitespace, plus the information separators
    /// U+001C to U+001F, which Python counts and Unicode doesn't.
    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || (0x1C...0x1F).contains(scalar.value)
    }

    /// A control character other than whitespace (NUL, BEL, DEL...): dropped wherever it is.
    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        !isSpace(scalar) && scalar.properties.generalCategory == .control
    }

    /// Whitespace or a format character (zero-width spaces, joiners, byte-order marks, bidi
    /// marks): nothing a reader sees. Trimmed from the ends, kept inside.
    private static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        isSpace(scalar) || scalar.properties.generalCategory == .format
    }

    /// A tag character (U+E0020 to U+E007F), which ends a subdivision flag.
    private static func isTag(_ scalar: Unicode.Scalar) -> Bool {
        (0xE0020...0xE007F).contains(scalar.value)
    }

    /// Runs of whitespace become one space, none at the ends (Python's `" ".join(s.split())`).
    private static func singleSpaced(_ scalars: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var words: [[Unicode.Scalar]] = [[]]
        for scalar in scalars {
            if isSpace(scalar) {
                if !(words.last?.isEmpty ?? true) { words.append([]) }
            } else {
                words[words.count - 1].append(scalar)
            }
        }
        if words.last?.isEmpty == true { words.removeLast() }
        return Array(words.joined(separator: [" "]))
    }

    /// Single spaces, no line breaks, no control characters, and nothing invisible at either
    /// end, so a name with nothing visible comes out "". Inside, invisible characters are kept:
    /// a zero-width joiner holds an emoji such as a family together, and a flag keeps its tags
    /// (with or without a variation selector between).
    public static func tidy(_ name: String) -> String {
        let tidied = singleSpaced(name.unicodeScalars.filter { !isControl($0) })

        var start = 0
        var end = tidied.count
        while start < end, isInvisible(tidied[start]) { start += 1 }
        while end > start {
            if isTag(tidied[end - 1]) {
                var run = end
                while run > start, isTag(tidied[run - 1]) { run -= 1 }
                var flag = run - 1
                if flag > start, tidied[flag] == variationSelector { flag -= 1 }
                if flag >= start, tidied[flag] == blackFlag { break }  // a flag's own tags
                end = run  // tags with no flag: invisible
            } else if isInvisible(tidied[end - 1]) {
                end -= 1
            } else {
                break
            }
        }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: tidied[start..<end])
        return String(view)
    }

    /// The tidied name, or why it can't be one.
    public static func validated(_ name: String) throws(ActivityNameError) -> String {
        let tidied = tidy(name)
        if tidied.isEmpty { throw .blank }
        if tidied.unicodeScalars.count > maxLength { throw .tooLong }
        return tidied
    }

    /// Whether the name can be used as it's typed (for a Save button).
    public static func isValid(_ name: String) -> Bool {
        (try? validated(name)) != nil
    }
}

public enum ActivityNameError: Error, LocalizedError, Equatable {
    case blank
    case tooLong

    public var errorDescription: String? {
        switch self {
        case .blank: "Type a name: it can't be blank."
        case .tooLong: "That name is too long: keep it under \(ActivityName.maxLength) characters."
        }
    }
}

import Foundation

/// An activity's new name, tidied as the server tidies it (`strava.tidy_name`: single spaces, no
/// line breaks, no padding) and checked as it checks it (blank is refused, and so is more than
/// 255 characters). Every rename goes through it before it's queued, whether typed in the app,
/// typed into a notification or picked from the presets, so nothing the server would refuse
/// waits in the outbox, and the name shown here is the name the server keeps.
public enum ActivityName {
    /// The server's `max_length`, counted as Python counts: Unicode scalars.
    public static let maxLength = 255

    /// Runs of spaces, tabs and line breaks become one space; none at either end.
    public static func tidy(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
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

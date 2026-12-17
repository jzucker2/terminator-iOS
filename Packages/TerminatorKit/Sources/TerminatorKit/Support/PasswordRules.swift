import Foundation

/// What the server takes as a new password (its `PasswordChange`: 8 to 128 characters), checked
/// here first so the screen can say what's wrong before sending.
public enum PasswordRules {
    public static let minLength = 8
    public static let maxLength = 128

    /// What's wrong with the new password and its confirmation, or nil when it can be sent.
    /// Lengths count as the server does (Python's `len`: Unicode scalars, not what shows as one
    /// character).
    public static func problem(current: String, new: String, confirmation: String) -> String? {
        let length = new.unicodeScalars.count
        if length < minLength { return "The new password needs at least \(minLength) characters." }
        if length > maxLength { return "The new password can have at most \(maxLength) characters." }
        if new != confirmation { return "The two new passwords don't match." }
        if new == current { return "The new password is the same as the current one." }
        return nil
    }
}

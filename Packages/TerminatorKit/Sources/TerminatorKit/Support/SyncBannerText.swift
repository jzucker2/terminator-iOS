import Foundation

/// What the banner at the bottom of the tabs says about the changes still to send.
public enum SyncBannerText {
    /// `pending`: how many changes are queued. `nextTry`: when the oldest may be tried again, if
    /// the server failed it (``PendingOperation/nextAttemptAt``); the rest wait behind it.
    public static func message(pending: Int, offline: Bool, nextTry: Date?, now: Date = .now) -> String {
        let changes = pending == 1 ? "1 change" : "\(pending) changes"
        if offline {
            return pending > 0 ? "Offline. \(changes) will be sent when you're back online." : "Offline. Showing saved data."
        }
        if let nextTry, nextTry > now {
            let time = nextTry.formatted(date: .omitted, time: .shortened)
            let verb = pending == 1 ? "isn't" : "aren't"
            return "The server had a problem: \(changes) \(verb) sent yet. Trying again at \(time)."
        }
        return "Sending \(changes)…"
    }

    /// The oldest queued change's next try: the one the rest wait behind.
    public static func nextTry(of pending: [PendingOperation]) -> Date? {
        pending.min { $0.createdAt < $1.createdAt }?.nextAttemptAt
    }
}

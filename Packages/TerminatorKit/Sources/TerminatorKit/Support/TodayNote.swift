import Foundation

/// What Home says when today has nothing from a source, and why, so an empty day reads as
/// either fine (nothing yet) or something to fix (not connected, failing, not heard from).
public enum TodayNote {
    /// Why today has no Apple Health data, the first that applies.
    public enum Health: Equatable, Sendable {
        /// This device has no Health (some iPads).
        case unavailable
        /// The user hasn't been asked to share Health data yet.
        case notConnected
        /// Health sync is switched off (Settings › Developer).
        case syncOff
        /// The last upload failed, with its reason.
        case uploadFailed(String)
        /// The last upload found nothing to send for the whole last week. HealthKit never says
        /// whether reading was refused (it answers as if there were no data), so this is the
        /// only sign of it the app can give.
        case uploadSentNothing
        /// Nothing wrong that the app can see: today just has nothing yet.
        case nothingYet
    }

    /// The last Health upload this launch, as far as Home needs it.
    public struct HealthUpload: Equatable, Sendable {
        public var error: String?
        /// Whether it sent any sample or day. Each upload sends the last week's daily totals
        /// again, so this is false only when Health had nothing for a whole week.
        public var sentAnything: Bool

        public init(error: String?, sentAnything: Bool) {
            self.error = error
            self.sentAnything = sentAnything
        }
    }

    public static func health(
        isAvailable: Bool, isConnected: Bool, syncEnabled: Bool, lastUpload: HealthUpload?
    ) -> Health {
        guard isAvailable else { return .unavailable }
        guard isConnected else { return .notConnected }
        guard syncEnabled else { return .syncOff }
        if let lastUpload {
            if let error = lastUpload.error { return .uploadFailed(error) }
            if !lastUpload.sentAnything { return .uploadSentNothing }
        }
        return .nothingYet
    }

    /// Why today has no activity, the first that applies. Activities come only from Strava,
    /// through the server.
    public enum Activities: Equatable, Sendable {
        /// The server has no Strava account for the user.
        case stravaNotLinked
        /// The server hasn't heard from Strava in over ``stravaQuietAfter`` (nil: never).
        case stravaQuiet(since: Date?)
        /// The server has no webhook, so new activities arrive only with its next sync.
        case noWebhook(lastHeard: Date)
        /// Nothing wrong that the app can see: no activity today yet.
        case nothingYet
    }

    /// How long without word from Strava before Home says so: a day, since without a webhook
    /// the server only checks every so often, and an ordinary rest day has nothing to hear.
    public static let stravaQuietAfter: TimeInterval = 24 * 3600

    /// From what `GET /home` said of the Strava account (``CachedHome``); `stravaLinked` nil
    /// when there's no answer to go by (none yet, or a server without `/home`).
    public static func activities(
        stravaLinked: Bool?, lastHeard: Date?, webhook: Bool, now: Date
    ) -> Activities {
        guard let stravaLinked else { return .nothingYet }
        guard stravaLinked else { return .stravaNotLinked }
        guard let lastHeard, now.timeIntervalSince(lastHeard) <= stravaQuietAfter else {
            return .stravaQuiet(since: lastHeard)
        }
        return webhook ? .nothingYet : .noWebhook(lastHeard: lastHeard)
    }

    /// Whether any of these starts is on `now`'s day, in the phone's calendar.
    public static func hasActivityToday(starts: [Date?], now: Date, calendar: Calendar = .current) -> Bool {
        starts.contains { $0.map { calendar.isDate($0, inSameDayAs: now) } ?? false }
    }

    /// A sync that failed: why and when. Not one that was offline (the banner at the bottom
    /// says so), cancelled (a log out) or unauthorized (which logs out).
    public struct SyncFailure: Equatable, Sendable {
        public var reason: String
        public var at: Date
    }

    public static func syncFailure(_ report: SyncReport?) -> SyncFailure? {
        guard let report, case .failed(let reason) = report.outcome else { return nil }
        return SyncFailure(reason: reason, at: report.finishedAt)
    }
}

public extension SyncReport {
    /// The one that finished later, `new` on a tie: refreshes can overlap and finish out of
    /// order, and an older result mustn't replace a newer one.
    static func newest(_ current: SyncReport?, _ new: SyncReport) -> SyncReport {
        guard let current, current.finishedAt > new.finishedAt else { return new }
        return current
    }
}

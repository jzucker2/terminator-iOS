import Foundation

/// `POST /bug-reports` (the server's 0.54.0): a bug report for the server's superusers to read
/// on Admin › Bug reports.
public struct BugReportUpload: Codable, Sendable, Equatable {
    /// What the user wrote (it's in `report` too, but Admin's list shows it). May be empty.
    public var summary: String
    /// The report as shared (``BugReport/serverText(includingLogs:maxBytes:)``), redacted here.
    public var report: String
    /// "0.12.0 (20)".
    public var appVersion: String?
    /// The same on every try of the same report (``SendAttempt``), so one whose answer was lost
    /// and is sent again is stored once.
    public var clientID: String?
    /// Who wrote it: left out for a person's (the server's default, `user`), `crash_report` for
    /// one "Send crash reports" sends by itself, which the server counts apart, with limits of
    /// their own.
    public var source: Source?
    /// Which crash it is (``AppDiagnostic/signature(appBinary:)``), on crash reports only, so the
    /// server's 0.86.0 shows repeats as one. At most 100 of letters, digits and `._:-`; an older
    /// server ignores it.
    public var signature: String?

    public enum Source: String, Codable, Sendable {
        case user
        case crashReport = "crash_report"
    }

    /// In Unicode scalars, as the server counts (Python's `len`): an emoji with a skin tone is two.
    public static let summaryMax = 4000

    /// Whether `summary`, trimmed as it's sent, is within ``summaryMax``.
    public static func summaryFits(_ summary: String) -> Bool {
        summary.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count <= summaryMax
    }
    public static let reportMaxBytes = 400_000
    public static let appVersionMax = 50

    public init(
        summary: String, report: String, appVersion: String?, clientID: String?, source: Source? = nil, signature: String? = nil
    ) {
        self.summary = summary
        self.report = report
        self.appVersion = appVersion
        self.clientID = clientID
        self.source = source
        self.signature = signature
    }

    private enum CodingKeys: String, CodingKey {
        case summary, report
        case appVersion = "app_version"
        case clientID = "client_id"
        case source, signature
    }
}

/// The server's answer: `201` stored, or `200` stored before with this `client_id`. The report
/// itself isn't sent back.
public struct BugReportReceipt: Codable, Sendable, Equatable {
    public var id: UUID
    public var createdAt: Date
    public var clientID: String?

    public init(id: UUID, createdAt: Date, clientID: String?) {
        self.id = id
        self.createdAt = createdAt
        self.clientID = clientID
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
        case clientID = "client_id"
    }
}

public extension API {
    /// Refused with the server's `detail`: `429` over 10 a day, `409` with 20 waiting to be read,
    /// `422` when something doesn't fit.
    static func sendBugReport(_ upload: BugReportUpload) -> Endpoint<BugReportReceipt> {
        Endpoint(.post, "bug-reports", json: upload)
    }
}

public extension BugReport {
    /// The report as shared, made to fit the server's limit (counted in UTF-8 bytes): if it's
    /// over, the launch before's logs are left out first, then this launch's oldest lines, each
    /// saying so. The facts always go (what the user wrote is at most ``BugReportUpload/summaryMax``).
    func serverText(includingLogs: Bool, maxBytes: Int = BugReportUpload.reportMaxBytes) -> String {
        let facts = factsText
        guard includingLogs else { return facts + Self.logsLeftOut }
        // Redacted once (the slow part), then cut down if it doesn't fit.
        let logs = redactedLogs
        let whole = facts + Self.logsText(recent: logs.recent, count: recentLogs.count, earlier: logs.earlier)
        guard whole.utf8.count > maxBytes else { return whole }
        let earlierNote = logs.earlier == nil ? "" : "\n(The launch before's logs left out, to fit the server's limit.)\n"
        let lines = logs.recent.split(separator: "\n", omittingEmptySubsequences: false)
        var budget = maxBytes - facts.utf8.count - earlierNote.utf8.count - 200  // the heading, with room
        var kept: [Substring] = []
        for line in lines.reversed() {
            let size = line.utf8.count + 1
            guard size <= budget else { break }
            budget -= size
            kept.append(line)
        }
        let left = lines.count - kept.count
        var heading = "\n## Logs, this launch (\(kept.count) lines, oldest first"
        if left > 0 { heading += "; the \(left) oldest left out, to fit the server's limit" }
        heading += ")\n\n"
        return facts + heading + kept.reversed().joined(separator: "\n") + "\n" + earlierNote
    }
}

/// The `client_id` for sending something again: the same id while what's sent is the same, so
/// a retry after a lost answer is stored once, and a new one once it changes, so an edit sent
/// after a lost answer isn't taken for the copy the server already has.
public struct SendAttempt<Content: Equatable & Sendable>: Sendable {
    private var last: (content: Content, id: UUID)?

    public init() {}

    public mutating func id(for content: Content) -> UUID {
        if let last, last.content == content { return last.id }
        let id = UUID()
        last = (content, id)
        return id
    }
}

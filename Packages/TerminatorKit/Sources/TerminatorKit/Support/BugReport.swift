import Foundation

/// A bug report for the user to share: what they wrote, facts about the app (versions, the
/// server, the sync state, settings), and its recent logs, as plain text.
///
/// The app's logs never hold passwords, tokens or health values (see `Log`), but everything
/// except what the user wrote goes through ``Redaction`` too, in case one slipped in.
public struct BugReport: Sendable {
    public struct Row: Sendable, Equatable {
        public var label: String
        public var value: String

        public init(_ label: String, _ value: String) {
            self.label = label
            self.value = value
        }
    }

    public struct Section: Sendable, Equatable {
        public var title: String
        public var rows: [Row]

        public init(_ title: String, _ rows: [Row]) {
            self.title = title
            self.rows = rows
        }
    }

    /// At most this many of this launch's log lines, the newest.
    public static let logLimit = 1500

    /// What the user wrote: what happened, and what they expected.
    public var summary: String
    public var sections: [Section]
    /// Text after the facts and before the logs, with its own heading: the latest crash's call
    /// stack, from MetricKit (``MetricKitReport/appendix(diagnostics:)``). Redacted like the facts.
    public var appendix: String?
    /// This launch's logs, oldest first.
    public var logs: [LogLine]
    /// The launch before's logs, as saved when it last went to the background.
    public var earlierLogs: String?
    public var createdAt: Date

    public init(
        summary: String = "", sections: [Section], appendix: String? = nil, logs: [LogLine] = [], earlierLogs: String? = nil,
        createdAt: Date = .now
    ) {
        self.summary = summary
        self.sections = sections
        self.appendix = appendix
        self.logs = logs
        self.earlierLogs = earlierLogs
        self.createdAt = createdAt
    }

    /// What stands in for the logs when they're left out.
    public static let logsLeftOut = "\n(Logs not included.)\n"

    /// The report as shared. Without logs when `includingLogs` is off.
    public func text(includingLogs: Bool) -> String {
        factsText + (includingLogs ? logsText : Self.logsLeftOut)
    }

    /// The logs as shared, redacted. The slow part of the report (thousands of lines): a screen
    /// that shows the report as it's edited works this out once, not on every change.
    public var logsText: String {
        let logs = redactedLogs
        return Self.logsText(recent: logs.recent, count: recentLogs.count, earlier: logs.earlier)
    }

    /// This launch's logs and the launch before's, redacted: the slow part. Redacted in one go
    /// rather than line by line, since the rules are made for each call.
    var redactedLogs: (recent: String, earlier: String?) {
        let earlier = earlierLogs.flatMap { $0.isEmpty ? nil : Redaction.redact($0) }
        return (Redaction.redact(recentLogs.map(\.formatted).joined(separator: "\n")), earlier)
    }

    static func logsText(recent: String, count: Int, earlier: String?) -> String {
        var out = "\n## Logs, this launch (\(count) lines, oldest first)\n\n" + recent + "\n"
        if let earlier {
            out += "\n## Logs, the launch before\n\n" + earlier + "\n"
        }
        return out
    }

    /// Everything but the logs: the title, what the user wrote, and the facts. As shared.
    public var factsText: String {
        var out = "# Terminator bug report\n\n"
        out += "Made \(createdAt.formatted(.iso8601)).\n\n"
        out += "## What happened\n\n"
        let summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        out += (summary.isEmpty ? "(Not filled in.)" : summary) + "\n"
        for section in sections {
            out += "\n## \(section.title)\n\n"
            for row in section.rows {
                out += "- \(row.label): \(Redaction.redact(row.value))\n"
            }
        }
        if let appendix {
            out += Redaction.redact(appendix)
        }
        return out
    }

    /// This launch's logs that go in: the newest ``logLimit``.
    public var recentLogs: ArraySlice<LogLine> {
        logs.suffix(Self.logLimit)
    }
}

/// One line of the app's log.
public struct LogLine: Sendable, Equatable {
    public var date: Date
    public var category: String
    public var level: String
    public var message: String

    public init(date: Date, category: String, level: String, message: String) {
        self.date = date
        self.category = category
        self.level = level
        self.message = message
    }

    /// `2026-12-14T18:24:56.543Z [sync] notice: message`
    public var formatted: String {
        let time = date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))
        return "\(time) [\(category)] \(level): \(message)"
    }
}

/// Hides what must never leave the phone in a report: email addresses, login and push tokens,
/// and the server's API keys.
public enum Redaction {
    public static func redact(_ text: String) -> String {
        var text = text
        for (pattern, replacement) in rules {
            text = text.replacing(pattern) { _ in replacement }
        }
        return text
    }

    /// Hides what a change was about in a message the app wrote about it: a quoted name
    /// (“Morning Run”), a day (2026-12-14) and a measurement's value. What went wrong stays. For sync problems and
    /// errors in bug reports, which say what failed, not what it was.
    public static func hideDetails(_ text: String) -> String {
        var text = text
        // swiftlint:disable:next force_try
        text = text.replacing(try! Regex(#"“[^”]*”|"[^"]*""#)) { _ in "“…”" }
        // swiftlint:disable:next force_try
        text = text.replacing(try! Regex(#"\b\d{4}-\d{2}-\d{2}\b"#)) { _ in "<day>" }
        // A refused measurement's message quotes its value ("Weight of 700 kg is outside…"):
        // health information, so every number in it goes.
        if text.contains("Couldn't add a measurement") {
            // swiftlint:disable:next force_try
            text = text.replacing(try! Regex(#"\d+([.,]\d+)*"#)) { _ in "<number>" }
        }
        return text
    }

    // Made for each call: a Regex isn't Sendable, so it can't be a shared static.
    private static var rules: [(Regex<AnyRegexOutput>, String)] { [
        // The server's API keys: tk_<12 hex>_<43 chars>.
        (try! Regex(#"tk_[0-9a-f]{12}_[A-Za-z0-9_-]{43}"#), "<api key>"),  // swiftlint:disable:this force_try
        // A login token (a JWT): three base64url parts, the first starting {" (eyJ).
        (try! Regex(#"eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#), "<token>"),  // swiftlint:disable:this force_try
        (try! Regex(#"(?i)bearer\s+[A-Za-z0-9._~+/=-]+"#), "Bearer <token>"),  // swiftlint:disable:this force_try
        // An APNs device token, as the app sends it: 64 hex digits.
        (try! Regex(#"\b[0-9a-fA-F]{64}\b"#), "<push token>"),  // swiftlint:disable:this force_try
        (try! Regex(#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#), "<email>")  // swiftlint:disable:this force_try
    ] }
}

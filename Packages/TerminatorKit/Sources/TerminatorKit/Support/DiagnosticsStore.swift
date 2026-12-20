import Foundation

/// MetricKit's reports, kept on the phone for bug reports and for "Send crash reports": the
/// newest ``diagnosticsKept`` diagnostics and ``daysKept`` days of figures, and which have been
/// sent. One JSON file, read at start and written on each change: it's small (tens of KB), and
/// iOS hands reports over about once a day.
///
/// Not the SwiftData cache: these are about the app, not the account, so logging out keeps them,
/// and the cache can be rebuilt from the server, which these can't.
public actor DiagnosticsStore {
    public static let diagnosticsKept = 20
    public static let daysKept = 14
    /// "Send crash reports" sends at most this many a day, so the server's 10 bug reports a day
    /// are left for what people write.
    public static let sentPerDay = 3
    /// Older than this, a diagnostic isn't sent: by then it's old news.
    public static let sentWithin: TimeInterval = 7 * 86_400

    struct Saved: Codable {
        var diagnostics: [AppDiagnostic] = []
        var metrics: [DailyMetrics] = []
        /// Sent, or refused for good: never sent again.
        var handled: [String] = []
        /// When each of the last day's was sent, for ``sentPerDay``.
        var sentAt: [Date] = []
        /// Settings' "Send crash reports": off until the user turns it on.
        var sendsAutomatically = false

        init() {}

        // Each key optional, so a file from before a key was added still opens.
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            diagnostics = try container.decodeIfPresent([AppDiagnostic].self, forKey: .diagnostics) ?? []
            metrics = try container.decodeIfPresent([DailyMetrics].self, forKey: .metrics) ?? []
            handled = try container.decodeIfPresent([String].self, forKey: .handled) ?? []
            sentAt = try container.decodeIfPresent([Date].self, forKey: .sentAt) ?? []
            sendsAutomatically = try container.decodeIfPresent(Bool.self, forKey: .sendsAutomatically) ?? false
        }
    }

    private let file: URL
    private var saved: Saved
    private var sending = false

    public init(folder: URL) {
        file = folder.appending(path: "metrickit.json")
        let data = try? Data(contentsOf: file)
        saved = data.flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    /// Newest first.
    public var diagnostics: [AppDiagnostic] { saved.diagnostics }
    /// Newest first.
    public var metrics: [DailyMetrics] { saved.metrics }

    /// Settings' "Send crash reports".
    public var sendsAutomatically: Bool { saved.sendsAutomatically }

    public func setSendsAutomatically(_ on: Bool) {
        saved.sendsAutomatically = on
        save()
    }

    /// Keeps the ones not seen before, and says which they were.
    @discardableResult
    public func add(_ new: [AppDiagnostic]) -> [AppDiagnostic] {
        let known = Set(saved.diagnostics.map(\.id))
        var added: [AppDiagnostic] = []
        for diagnostic in new where !known.contains(diagnostic.id) && !added.contains(where: { $0.id == diagnostic.id }) {
            added.append(diagnostic)
        }
        guard !added.isEmpty else { return [] }
        saved.diagnostics = Array((saved.diagnostics + added).sorted { $0.end > $1.end }.prefix(Self.diagnosticsKept))
        // What's no longer kept can't come back to be sent, so its id needn't be either.
        let kept = Set(saved.diagnostics.map(\.id))
        saved.handled.removeAll { !kept.contains($0) }
        save()
        return added.filter { kept.contains($0.id) }
    }

    /// Keeps a day's figures, replacing the same day's.
    public func add(_ day: DailyMetrics) {
        saved.metrics.removeAll { $0.start == day.start }
        saved.metrics = Array((saved.metrics + [day]).sorted { $0.start > $1.start }.prefix(Self.daysKept))
        save()
    }

    /// The crashes and hangs to send now, newest first: not sent before, recent, and within
    /// today's ``sentPerDay``. Nil while another call's are being sent (finish with
    /// ``finishSending()``), so two can't send the same one at once.
    public func claimToSend(now: Date = .now) -> [AppDiagnostic]? {
        guard !sending else { return nil }
        saved.sentAt.removeAll { now.timeIntervalSince($0) >= 86_400 }
        let room = max(0, Self.sentPerDay - saved.sentAt.count)
        let handled = Set(saved.handled)
        let due = saved.diagnostics.filter {
            $0.kind.isSentAutomatically && !handled.contains($0.id) && now.timeIntervalSince($0.end) < Self.sentWithin
        }
        sending = true
        return Array(due.prefix(room))
    }

    /// Sent (or found stored before, a retry whose answer was lost): never sent again.
    public func markSent(_ id: String, at date: Date = .now) {
        saved.handled.append(id)
        saved.sentAt.append(date)
        save()
    }

    /// Refused for good (it doesn't fit): not tried again.
    public func markRefused(_ id: String) {
        saved.handled.append(id)
        save()
    }

    public func finishSending() {
        sending = false
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(saved).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // Kept in memory for this launch; the next report saves again.
        }
    }
}

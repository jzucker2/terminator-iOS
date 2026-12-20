import Foundation

/// MetricKit's reports, kept on the phone for bug reports and for "Send crash reports": the
/// newest ``diagnosticsKept`` diagnostics and ``daysKept`` days of figures, and which have been
/// sent. One JSON file, read at start and written on each change: it's small (tens of KB), and
/// iOS hands reports over about once a day.
///
/// The file is protected until the first unlock after a restart, and iOS can launch the app in the
/// background before that (for Health's updates). Then it can't be read yet, so nothing is
/// written over it: what comes meanwhile is kept in memory, and merged into the file's once it
/// can be read, at the next use after the unlock.
///
/// Not the SwiftData cache: these are about the app, not the account, so logging out keeps them,
/// and the cache can be rebuilt from the server, which these can't.
public actor DiagnosticsStore {
    public static let diagnosticsKept = 20
    public static let daysKept = 14
    /// "Send crash reports" sends at most this many a day. From the server's 0.85.0 they have
    /// limits of their own (10 a day), but an older one, which the app still supports, counts them
    /// against the 10 a day people have for what they write, so a few leave room for those.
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
    /// False while the file is there but can't be read yet: then ``saved`` is only what came since.
    private var loaded: Bool
    /// The switch, when it was set before the file could be read: it wins over the file's.
    private var switchSetMeanwhile: Bool?
    private var sending = false
    /// Another call asked to send while one was sending: it sends again when done.
    private var askedAgain = false

    public init(folder: URL) {
        file = folder.appending(path: "metrickit.json")
        let read = Self.read(file)
        saved = read ?? Saved()
        loaded = read != nil
    }

    /// What the file holds; nil when it's there but can't be read (protected, before the unlock).
    private static func read(_ file: URL) -> Saved? {
        guard FileManager.default.fileExists(atPath: file.path) else { return Saved() }
        guard let data = try? Data(contentsOf: file) else { return nil }
        // Read but spoiled: start over, as there's nothing else to do with it.
        return (try? JSONDecoder().decode(Saved.self, from: data)) ?? Saved()
    }

    /// Reads the file if it couldn't be read before, keeping what came meanwhile.
    private func load() {
        guard !loaded, let onDisk = Self.read(file) else { return }
        let meanwhile = saved
        saved = onDisk
        loaded = true
        saved.handled += meanwhile.handled
        saved.sentAt += meanwhile.sentAt
        if let on = switchSetMeanwhile { saved.sendsAutomatically = on }
        switchSetMeanwhile = nil
        add(meanwhile.diagnostics)
        for day in meanwhile.metrics.reversed() { add(day) }
        save()
    }

    /// Newest first.
    public var diagnostics: [AppDiagnostic] {
        load()
        return saved.diagnostics
    }
    /// Newest first.
    public var metrics: [DailyMetrics] {
        load()
        return saved.metrics
    }

    /// Settings' "Send crash reports".
    public var sendsAutomatically: Bool {
        load()
        return saved.sendsAutomatically
    }

    public func setSendsAutomatically(_ on: Bool) {
        load()
        saved.sendsAutomatically = on
        if !loaded { switchSetMeanwhile = on }
        save()
    }

    /// Keeps the ones not seen before, and says which they were.
    @discardableResult
    public func add(_ new: [AppDiagnostic]) -> [AppDiagnostic] {
        load()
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
        load()
        saved.metrics.removeAll { $0.start == day.start }
        saved.metrics = Array((saved.metrics + [day]).sorted { $0.start > $1.start }.prefix(Self.daysKept))
        save()
    }

    /// The crashes and hangs to send now, newest first: not sent before, recent, and within
    /// today's ``sentPerDay``. Nil while another call's are being sent (finish with
    /// ``finishSending()``), so two can't send the same one at once.
    public func claimToSend(now: Date = .now) -> [AppDiagnostic]? {
        guard !sending else {
            askedAgain = true
            return nil
        }
        load()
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
        load()
        saved.handled.append(id)
        saved.sentAt.append(date)
        save()
    }

    /// Refused for good (it doesn't fit): not tried again.
    public func markRefused(_ id: String) {
        load()
        saved.handled.append(id)
        save()
    }

    /// Done sending. True when another call asked to send meanwhile (and was refused), so the
    /// one that sent claims again: what came meanwhile isn't left until the next launch.
    @discardableResult
    public func finishSending() -> Bool {
        sending = false
        defer { askedAgain = false }
        return askedAgain
    }

    private func save() {
        guard loaded else { return }  // never over a file that hasn't been read
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(saved).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // Kept in memory for this launch; the next change saves again.
        }
    }
}

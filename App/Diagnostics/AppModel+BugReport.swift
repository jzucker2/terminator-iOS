import Foundation
import TerminatorKit
import UserNotifications

extension AppModel {
    /// The server's version (`GET /version`), or nil if it can't be reached. With `server`,
    /// that server's (one being logged in to); otherwise the login's.
    func serverVersion(at server: URL? = nil) async -> String? {
        if let server {
            return try? await api.send(API.serverVersion(), to: server).version
        }
        return try? await api.send(API.serverVersion()).version
    }

    /// The time zone the server uses for this account, for About: the account's own (Settings ›
    /// Preferences, the server's 0.69.0), or else the server's. The one thing only `GET /home`
    /// asked without `tz` says (the sync always sends the phone's). Nil offline, or logged out.
    func serverTimeZone() async -> String? {
        try? await api.send(API.home(timeZone: nil)).timeZone
    }

    /// Sends the report to the server for its admins to read (`POST /bug-reports`, its 0.54.0):
    /// online and logged in only, so not through the outbox. `shared` is the text as the screen
    /// would share it, already redacted: sent as it is when it fits the server's limit, otherwise
    /// made again to fit (off the main thread: redacting the logs is slow). `clientID` is the
    /// screen's, the same on every try of the same report, so one whose answer was lost is stored
    /// once. Every supported server has bug reports (from 0.54.0; the oldest supported is 0.66.0).
    func sendBugReport(_ report: BugReport, shared: String, includingLogs: Bool, clientID: UUID) async throws {
        let text = shared.utf8.count <= BugReportUpload.reportMaxBytes
            ? shared
            : await Task.detached(priority: .userInitiated) { report.serverText(includingLogs: includingLogs) }.value
        let upload = BugReportUpload(
            summary: report.summary.trimmingCharacters(in: .whitespacesAndNewlines),
            report: text,
            appVersion: String("\(AppInfo.version) (\(AppInfo.build))".prefix(BugReportUpload.appVersionMax)),
            clientID: clientID.uuidString
        )
        _ = try await api.send(API.sendBugReport(upload))
        Log.app.notice("Bug report sent to the server")
    }

    /// Everything a bug report carries but what the user writes. Nothing here is a secret or
    /// health data: versions, the server's address, counts, states, what iOS reported about
    /// crashes and performance (MetricKit), and the app's logs.
    ///
    /// From the login screen, `login` is what it shows: the server typed in (asked for its
    /// version) and the last error.
    func collectBugReport(login: LoginAttempt? = nil) async -> BugReport {
        let store = engine?.store
        let attempted = serverURL == nil ? login.flatMap { ServerPreset.normalizedURL($0.server) } : nil
        // Asked first and awaited last, so its wait (at most a few seconds) overlaps the rest.
        async let askedVersion = serverVersion(at: attempted)
        let outbox = (try? await store?.outboxDiagnostics()) ?? []
        let issues = (try? await store?.issueMessages()) ?? []
        let logs = await LogArchive.shared.currentLines()
        let earlier = await LogArchive.shared.earlierLaunch()
        let reported = await diagnostics.diagnostics
        let days = await diagnostics.metrics
        let serverVersion = await askedVersion

        var sync = [
            BugReport.Row("Network", isOffline ? "offline" : "online"),
            BugReport.Row("Last sync", lastReport.map(Self.describe) ?? "none yet"),
            BugReport.Row("Changes waiting", "\(outbox.count)"),
            BugReport.Row("Saved data", savedDataState)
        ]
        sync += outbox.enumerated().map { BugReport.Row("Waiting \($0.offset + 1)", $0.element) }
        sync += issues.map { BugReport.Row("Problem", $0) }

        return BugReport(
            sections: [
                BugReport.Section("App", [
                    BugReport.Row("Version", "\(AppInfo.version) (\(AppInfo.build))"),
                    BugReport.Row("Commit", AppInfo.commit),
                    BugReport.Row("Build", AppInfo.configuration)
                ]),
                BugReport.Section("Phone", [
                    BugReport.Row("System", AppInfo.system),
                    BugReport.Row("Model", AppInfo.deviceModel),
                    BugReport.Row("Language and region", Locale.current.identifier),
                    BugReport.Row("Time zone", TimeZone.current.identifier)
                ]),
                BugReport.Section("Server", serverRows(attempted: attempted, login: login, version: serverVersion)),
                BugReport.Section("Sync", sync),
                BugReport.Section("Apple Health", healthRows()),
                BugReport.Section("Notifications", await notificationRows()),
                BugReport.Section("Feature switches", FeatureFlag.allCases.map {
                    BugReport.Row($0.title, ($0.isEnabled() ? "on" : "off") + featureSourceNote($0.source()))
                }),
                MetricKitReport.section(diagnostics: reported, metrics: days)
            ],
            appendix: MetricKitReport.appendix(diagnostics: reported),
            logs: logs,
            earlierLogs: earlier
        )
    }

    /// The cache's state: whether it opened, and whether a copy that couldn't be read was set
    /// aside (its contents never go in a report: they hold health data).
    private var savedDataState: String {
        let state = switch storeProblem {
        case .matchesNoVersion: "matches no schema version: running from memory"
        case .unreadable where waitsForUnlock: "can't be read yet: waiting for the phone to be unlocked"
        case .unreadable: "couldn't be opened: running from memory"
        case nil: "opened"
        }
        let aside = TerminatorStore.setAsideURL(for: storeURL).path(percentEncoded: false)
        return FileManager.default.fileExists(atPath: aside) ? state + "; an unreadable copy is set aside" : state
    }

    private func serverRows(attempted: URL?, login: LoginAttempt?, version: String?) -> [BugReport.Row] {
        var rows: [BugReport.Row] = []
        if let serverURL {
            rows.append(BugReport.Row("Address", serverURL.absoluteString))
        } else if let attempted {
            rows.append(BugReport.Row("Address", "\(attempted.absoluteString) (logging in; not logged in yet)"))
        } else {
            let typed = login?.server ?? ""
            rows.append(BugReport.Row("Address", typed.isEmpty ? "not logged in" : "“\(typed)” (not a server address)"))
        }
        let reachable = serverURL != nil || attempted != nil
        rows.append(BugReport.Row("Version", version ?? (reachable ? "couldn't reach it" : "not logged in")))
        if let error = login?.error {
            rows.append(BugReport.Row("Login screen says", Redaction.hideDetails(error)))
        }
        return rows
    }

    private static func describe(_ report: SyncReport) -> String {
        "\(report.outcome), sent \(report.sent), \(report.pending) waiting, at \(report.finishedAt.formatted(.iso8601))"
    }

    private func healthRows() -> [BugReport.Row] {
        guard let health else { return [BugReport.Row("Apple Health", "not available")] }
        var rows = [BugReport.Row("Connected", health.isConnected ? "yes" : "no")]
        if let upload = lastHealthUpload {
            let counts = "\(upload.samples) samples, \(upload.days) days, \(upload.deleted) deleted, \(upload.refused) refused"
            let result = upload.error ?? counts
            rows.append(BugReport.Row("Last upload", "\(result), at \(upload.finishedAt.formatted(.iso8601))"))
        }
        let choices = healthChoices
        rows.append(BugReport.Row("Sync", choices.isOn ? "on" : "off"))
        rows.append(BugReport.Row("Kinds sent", "\(choices.sendingKinds.count) of \(HealthSyncKind.allCases.count)"))
        let uploads = !choices.uploadsAutomatically ? "only when asked"
            : choices.uploadsInBackground ? "automatic, background" : "automatic"
        rows.append(BugReport.Row("Uploads", uploads))
        if let backfill = healthBackfill {
            let state = isBackfillingHealth ? "running" : backfill.isDone ? "done" : "stopped"
            let days = "\(backfill.daysDone) of \(backfill.totalDays) days"
            rows.append(BugReport.Row("Older data", "\(backfill.range.rawValue): \(state), \(days)"))
        }
        return rows
    }

    private func notificationRows() async -> [BugReport.Row] {
        guard usesPush else { return [BugReport.Row("Notifications", "not used (testing)")] }
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        let permission = switch status {
        case .authorized: "allowed"
        case .denied: "denied"
        case .notDetermined: "not asked yet"
        case .provisional: "provisional"
        case .ephemeral: "ephemeral"
        @unknown default: "unknown"
        }
        return [
            BugReport.Row("Permission", permission),
            BugReport.Row("Push token", PushRegistrar.lastToken == nil ? "none" : "registered")
        ]
    }
}

/// What the login screen shows, for a bug report made from it.
struct LoginAttempt: Equatable {
    var server: String
    /// The message the screen shows: the login's error, or why the last session ended.
    var error: String?
}

/// Where a switch's value came from, for a bug report.
private func featureSourceNote(_ source: FeatureFlag.Source) -> String {
    switch source {
    case .phone: " (set on this phone)"
    case .server: " (from the server)"
    case .appDefault: ""
    }
}

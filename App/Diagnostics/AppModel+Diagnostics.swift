import Foundation
import TerminatorKit

/// MetricKit's reports (``MetricKitReceiver``): kept on the phone for bug reports, and with
/// Settings' "Send crash reports" on, each new crash or hang sent to the server's admins
/// (`POST /bug-reports` with `source: "crash_report"`, which the server's 0.85.0 counts apart from
/// a person's reports; an older one takes them as the person's).
extension AppModel {
    var diagnostics: DiagnosticsStore { configuration.diagnostics }

    /// The app's executable, as MetricKit names its frames: a crash's signature is built from them.
    nonisolated static var appBinary: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleExecutable") as? String ?? "Terminator"
    }

    func received(_ diagnostic: AppDiagnostic) async {
        let added = await diagnostics.add([diagnostic])
        guard !added.isEmpty else { return }
        Log.app.notice("iOS reported a \(diagnostic.kind.rawValue, privacy: .public) in \(diagnostic.appVersion, privacy: .public)")
        await sendCrashReports()
    }

    func received(_ day: DailyMetrics) async {
        await diagnostics.add(day)
        if Log.isVerbose {
            Log.app.notice("iOS reported a day's figures: \(day.summaryLine, privacy: .public)")
        }
    }

    /// Settings' switch: on, it sends what's waiting at once. Settings saves the switch and sends
    /// apart (``saveSendsCrashReports(_:)``, then ``sendCrashReports()``), so turning it off isn't
    /// left waiting behind a send.
    func setSendsCrashReports(_ on: Bool) async {
        await saveSendsCrashReports(on)
        if on { await sendCrashReports() }
    }

    func saveSendsCrashReports(_ on: Bool) async {
        await diagnostics.setSendsAutomatically(on)
    }

    /// Sends the crashes and hangs not sent yet (at most a few a day), when the switch is on,
    /// logged in and online. Online only, like a bug report the user sends, so not through the
    /// outbox: what isn't sent now is tried after the next sync (each sync ends by calling this,
    /// so a login, a return to the app and a pull to refresh all do). Each sends the diagnostic's
    /// own `client_id`, so one whose answer was lost is stored once when it's sent again.
    func sendCrashReports() async {
        await start()  // a report comes at launch, before the saved login is read: wait for it
        while phase == .loggedIn, !isOffline, await diagnostics.sendsAutomatically {
            // Nil: another call is sending, and claims again for this one when it's done (unless
            // its send failed: then the next sync tries).
            guard let due = await diagnostics.claimToSend() else { return }
            let sentAll = due.isEmpty ? true : await send(due)
            let askedAgain = await diagnostics.finishSending()
            // After a failure (offline, a limit reached), the next sync tries, not this one again.
            guard askedAgain, sentAll else { return }
        }
    }

    /// False when it stopped before the end: a failure, or the switch turned off meanwhile.
    private func send(_ due: [AppDiagnostic]) async -> Bool {
        // The facts once for all of them (the server's version, the sync's state), without logs:
        // they'd be of this launch, not the one that crashed.
        var facts = await collectBugReport()
        facts.logs = []
        facts.earlierLogs = nil
        for diagnostic in due {
            guard await diagnostics.sendsAutomatically else { return false }  // turned off meanwhile
            let upload = AutomaticCrashReport.upload(for: diagnostic, facts: facts, appBinary: Self.appBinary)
            do {
                _ = try await api.send(API.sendBugReport(upload))
                await diagnostics.markSent(diagnostic.id)
                Log.app.notice("Sent iOS's \(diagnostic.kind.rawValue, privacy: .public) report to the server")
            } catch APIError.http(status: 422, _) {
                await diagnostics.markRefused(diagnostic.id)  // it won't fit however often it's sent
            } catch {
                // Offline, a limit reached (429, 409), a login ended: try again later.
                Log.app.error("Couldn't send iOS's report: \(error.localizedDescription, privacy: .public)")
                return false
            }
        }
        return true
    }
}

import Foundation

public extension AppDiagnostic {
    /// "the app crashed (EXC_BAD_ACCESS, SIGSEGV)", "the app hung for 6.2 s", for a summary.
    var headline: String {
        switch kind {
        case .crash:
            let name = CrashNames.shortName(exception: value(of: "Exception"), signal: value(of: "Signal"))
            return "the app crashed" + (name.map { " (\($0))" } ?? "")
        case .hang: return "the app hung" + (value(of: "Hang").map { " for \($0)" } ?? "")
        case .cpuException: return "the app used too much CPU"
        case .diskWriteException: return "the app wrote too much to disk"
        case .launch: return "the app was slow to launch" + (value(of: "Launch").map { " (\($0))" } ?? "")
        case .memoryException: return "the app used too much memory"
        }
    }

    /// "2026-12-19: Crash, in 0.38.1 (46): EXC_BAD_ACCESS (SIGSEGV)" for a bug report's row.
    var summaryLine: String {
        let facts = details.map { "\($0.label) \($0.value)" }.joined(separator: ", ")
        return "\(Self.day(end)), in \(appVersion)" + (facts.isEmpty ? "" : ": " + facts)
    }

    /// The whole of it as a bug report shows it: its facts, then each thread's frames.
    var text: String {
        var out = "- What: \(kind.title)\n"
        out += "- When: between \(start.formatted(.iso8601)) and \(end.formatted(.iso8601))\n"
        out += "- App: \(appVersion)\n- System: \(system)\n- Model: \(device)\n"
        for detail in details { out += "- \(detail.label): \(detail.value)\n" }
        out += "- Report id: \(id)\n"
        for (index, thread) in threads.enumerated() {
            out += "\nThread \(index)" + (thread.attributed ? " (the one it's about)" : "") + ":\n"
            out += thread.frames.map(\.line).joined(separator: "\n") + "\n"
        }
        if threads.isEmpty { out += "\n(No call stack.)\n" }
        return out
    }

    internal func value(of label: String) -> String? {
        details.first { $0.label == label }?.value
    }

    internal static func day(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day())
    }
}

public extension DailyMetrics {
    /// "launch 0.42 s, 2 hangs (0.6 s on average), peak memory 85 MB, 12 min in the foreground".
    var summaryLine: String {
        var parts: [String] = []
        if let launchTime { parts.append("launch \(Self.seconds(launchTime))") }
        if let resumeTime { parts.append("resume \(Self.seconds(resumeTime))") }
        if let hangs {
            parts.append("\(hangs) hang\(hangs == 1 ? "" : "s")" + (hangTime.map { " (\(Self.seconds($0)) on average)" } ?? ""))
        }
        if let crashes { parts.append("\(crashes) crash\(crashes == 1 ? "" : "es")") }
        if let terminations, terminations > 0 { parts.append("\(terminations) ended by iOS") }
        if let peakMemoryBytes { parts.append("peak memory \(Int((peakMemoryBytes / 1_000_000).rounded())) MB") }
        if let foregroundSeconds { parts.append("\(Int((foregroundSeconds / 60).rounded())) min in the foreground") }
        if let backgroundSeconds { parts.append("\(Int((backgroundSeconds / 60).rounded())) min in the background") }
        return parts.isEmpty ? "nothing reported" : parts.joined(separator: ", ")
    }

    internal static func seconds(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(value < 10 ? 2 : 0))) + " s"
    }
}

/// What MetricKit reported, as a bug report's section and its call stack at the end.
public enum MetricKitReport {
    /// Days of figures a bug report shows, the newest.
    public static let daysShown = 3

    /// The section: how many of each kind are kept, the latest crash and hang, the last days.
    public static func section(diagnostics: [AppDiagnostic], metrics: [DailyMetrics]) -> BugReport.Section {
        var rows: [BugReport.Row] = []
        if diagnostics.isEmpty {
            rows.append(BugReport.Row("Reports from iOS", "none yet (iOS sends them about once a day)"))
        } else {
            let counts = AppDiagnostic.Kind.allCases.compactMap { kind -> String? in
                let count = diagnostics.filter { $0.kind == kind }.count
                return count == 0 ? nil : "\(count) × \(kind.title.lowercased())"
            }
            rows.append(BugReport.Row("Reports from iOS", counts.joined(separator: ", ")))
        }
        for kind in [AppDiagnostic.Kind.crash, .hang] {
            if let latest = diagnostics.first(where: { $0.kind == kind }) {
                rows.append(BugReport.Row("Latest \(kind.title.lowercased())", latest.summaryLine))
            }
        }
        for day in metrics.prefix(daysShown) {
            rows.append(BugReport.Row(AppDiagnostic.day(day.start), "\(day.appVersion): \(day.summaryLine)"))
        }
        return BugReport.Section("Crashes and performance (from iOS)", rows)
    }

    /// The latest crash's whole report, or else the latest hang's, for the end of the facts.
    public static func appendix(diagnostics: [AppDiagnostic]) -> String? {
        guard let latest = diagnostics.first(where: { $0.kind == .crash }) ?? diagnostics.first(where: { $0.kind == .hang })
        else { return nil }
        return appendix(for: latest, title: "The latest \(latest.kind.title.lowercased()), as iOS reported it")
    }

    static func appendix(for diagnostic: AppDiagnostic, title: String) -> String {
        "\n## \(title)\n\n" + diagnostic.text
    }
}

/// A crash or hang sent by "Send crash reports": a bug report with the usual facts, the
/// diagnostic's whole report, and no logs (they'd be of a later launch than the one it's about).
public enum AutomaticCrashReport {
    /// The same for every try of the same diagnostic, so one whose answer was lost and is sent
    /// again is stored once (the server keeps a `client_id` 100 characters long at most).
    public static func clientID(for diagnostic: AppDiagnostic) -> String {
        "metrickit-\(diagnostic.id)"
    }

    /// What Admin's list shows: "Sent by the app: the app crashed (EXC_BAD_ACCESS) on 2026-12-19, in 0.38.1 (46)."
    public static func summary(for diagnostic: AppDiagnostic) -> String {
        "Sent by the app: \(diagnostic.headline) on \(AppDiagnostic.day(diagnostic.end)), in \(diagnostic.appVersion)."
    }

    /// The report: `facts`' sections, and the diagnostic in full at the end.
    public static func report(for diagnostic: AppDiagnostic, facts: BugReport, now: Date = .now) -> BugReport {
        BugReport(
            summary: summary(for: diagnostic),
            sections: facts.sections,
            appendix: MetricKitReport.appendix(for: diagnostic, title: "What iOS reported"),
            createdAt: now
        )
    }

    /// The upload: the report without logs, made to fit the server's limit.
    /// `appBinary`: the app's executable's name, for its ``AppDiagnostic/signature(appBinary:)``.
    public static func upload(
        for diagnostic: AppDiagnostic, facts: BugReport, appBinary: String, now: Date = .now
    ) -> BugReportUpload {
        let report = report(for: diagnostic, facts: facts, now: now)
        var text = report.text(includingLogs: false)
        if text.utf8.count > BugReportUpload.reportMaxBytes {
            // Only a stack far past what's kept could do this: cut from the end, saying so.
            let note = "\n(Cut to fit the server's limit.)\n"
            var budget = BugReportUpload.reportMaxBytes - note.utf8.count
            var kept = ""
            for character in text {
                budget -= character.utf8.count
                guard budget >= 0 else { break }
                kept.append(character)
            }
            text = kept + note
        }
        return BugReportUpload(
            summary: summary(for: diagnostic),
            report: text,
            appVersion: String(diagnostic.appVersion.prefix(BugReportUpload.appVersionMax)),
            clientID: clientID(for: diagnostic),
            source: .crashReport,
            signature: diagnostic.signature(appBinary: appBinary)
        )
    }
}

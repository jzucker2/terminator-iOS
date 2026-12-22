import Foundation
import Testing
@testable import TerminatorKit

@Suite("Bug reports")
struct BugReportTests {
    let date = Date(timeIntervalSince1970: 1_800_000_000)

    func report(summary: String = "The sync spins forever.", logs: [String] = ["Sync finished"]) -> BugReport {
        BugReport(
            summary: summary,
            sections: [BugReport.Section("App", [BugReport.Row("Version", "0.2.0 (2)")])],
            logs: logs.map { LogLine(date: date, category: "sync", level: "notice", message: $0) },
            earlierLogs: "2026-12-13T10:00:00.000Z [app] notice: Launched",
            createdAt: date
        )
    }

    @Test func hasWhatTheUserWroteTheFactsAndTheLogs() {
        let text = report().text(includingLogs: true)
        #expect(text.contains("## What happened\n\nThe sync spins forever."))
        #expect(text.contains("## App\n\n- Version: 0.2.0 (2)"))
        #expect(text.contains("[sync] notice: Sync finished"))
        #expect(text.contains("## Logs, the launch before"))
    }

    @Test func leavesOutTheLogsWhenAsked() {
        let text = report().text(includingLogs: false)
        #expect(!text.contains("Sync finished"))
        #expect(!text.contains("launch before"))
        #expect(text.contains("(Logs not included.)"))
    }

    @Test func saysWhenNothingWasWritten() {
        #expect(report(summary: "  \n").text(includingLogs: false).contains("(Not filled in.)"))
    }

    @Test func keepsOnlyTheNewestLogLines() {
        let lines = (0..<(BugReport.logLimit + 10)).map { "line \($0)" }
        let report = report(logs: lines)
        #expect(report.recentLogs.count == BugReport.logLimit)
        #expect(report.recentLogs.first?.message == "line 10")
        #expect(!report.text(includingLogs: true).contains("notice: line 9\n"))
    }

    // All made up for the test.
    @Test(arguments: [
        ("Logged in as ada@example.com", "Logged in as <email>"),
        ("Authorization: Bearer abc.def-ghi", "Authorization: Bearer <token>"),
        ("token eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.c2lnbmF0dXJl here", "token <token> here"),
        ("key tk_0123456789ab_" + String(repeating: "A", count: 43), "key <api key>"),
        ("push " + String(repeating: "ab", count: 32), "push <push token>"),
        ("Sync finished: sent 2, 0 waiting", "Sync finished: sent 2, 0 waiting")
    ])
    func hidesWhatMustNotLeaveThePhone(line: String, expected: String) {
        #expect(Redaction.redact(line) == expected)
        #expect(report(logs: [line]).text(includingLogs: true).contains("notice: \(expected)"))
    }

    @Test(arguments: [
        ("Couldn't rename to “Lunch run”: Strava refused", "Couldn't rename to “…”: Strava refused"),
        ("Couldn't delete 2026-12-14: not found", "Couldn't delete <day>: not found"),
        ("Couldn't delete a measurement: HTTP 500", "Couldn't delete a measurement: HTTP 500"),
        ("Couldn't add a measurement: Weight of 71.5 kg is outside 1 to 650 kg.",
         "Couldn't add a measurement: Weight of <number> kg is outside <number> to <number> kg.")
    ])
    func hidesWhatAChangeWasAbout(message: String, expected: String) {
        #expect(Redaction.hideDetails(message) == expected)
    }

    @Test func theFactsAloneAreWhatsSharedBeforeTheLogs() {
        let report = report()
        #expect(report.factsText.contains("The sync spins forever."))
        #expect(!report.factsText.contains("Logs"))
        #expect(report.text(includingLogs: true).hasPrefix(report.factsText))
        #expect(report.text(includingLogs: false) == report.factsText + BugReport.logsLeftOut)
        #expect(report.text(includingLogs: true) == report.factsText + report.logsText)
    }

    @Test func doesntChangeWhatTheUserWrote() {
        let text = report(summary: "Write to me at ada@example.com").text(includingLogs: false)
        #expect(text.contains("Write to me at ada@example.com"))
    }

    @Test func hidesSecretsInTheFactsAndEarlierLogs() {
        var report = report()
        report.sections = [BugReport.Section("Sync", [BugReport.Row("Last error", "for ada@example.com")])]
        report.earlierLogs = "Bearer secret123"
        let text = report.text(includingLogs: true)
        #expect(text.contains("- Last error: for <email>"))
        #expect(text.contains("Bearer <token>"))
        #expect(!text.contains("secret123"))
    }
}

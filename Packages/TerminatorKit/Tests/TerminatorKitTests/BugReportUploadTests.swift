import Foundation
import Testing
@testable import TerminatorKit

/// Sending a bug report to the server (`POST /bug-reports`, its 0.54.0; `source`, its 0.85.0), against the fake server.
@Suite("Bug reports sent to the server")
struct BugReportUploadTests {
    let server = FakeTerminatorServer()
    let credentials = InMemoryCredentialStore()
    let date = Date(timeIntervalSince1970: 1_800_000_000)

    func loggedIn() async throws -> APIClient {
        let client = APIClient(transport: server, credentials: credentials)
        try await client.logIn(
            server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
            device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        )
        return client
    }

    func upload(_ clientID: String = "8C1D3F2B-4F0B-6E4A-9A7C-2D5E8F1A3B6C") -> BugReportUpload {
        BugReportUpload(
            summary: "The list didn't refresh.", report: "# Terminator bug report\n", appVersion: "0.12.0 (20)", clientID: clientID
        )
    }

    func report(lines: Int, lineLength: Int = 100, earlier: String? = "an earlier launch's line") -> BugReport {
        BugReport(
            summary: "Slow",
            sections: [BugReport.Section("App", [BugReport.Row("Version", "0.12.0 (20)")])],
            logs: (0..<lines).map {
                LogLine(date: date, category: "sync", level: "notice", message: "line \($0) " + String(repeating: "x", count: lineLength))
            },
            earlierLogs: earlier,
            createdAt: date
        )
    }

    @Test func aReportWithoutLogsIsTheFactsAsShared() {
        let small = report(lines: 10)
        #expect(small.serverText(includingLogs: false) == small.text(includingLogs: false))
    }

    @Test func isSentWithItsFieldsAndStored() async throws {
        let client = try await loggedIn()
        let receipt = try await client.send(API.sendBugReport(upload()))
        let stored = try #require(server.withState { $0.bugReports.first })
        #expect(stored.upload == upload())
        #expect(receipt.clientID == upload().clientID)
        let body = try #require(String(bytes: try JSONCoding.makeEncoder().encode(upload()), encoding: .utf8))
        #expect(body.contains(#""app_version":"0.12.0 (20)""#))
        #expect(body.contains(#""client_id":"8C1D3F2B-4F0B-6E4A-9A7C-2D5E8F1A3B6C""#))
        #expect(!body.contains("source"))  // a person's: the server's default
    }

    @Test func crashReportsSayWhatTheyAreAndHaveLimitsOfTheirOwn() async throws {
        let client = try await loggedIn()
        var crash = upload("metrickit-1")
        crash.source = .crashReport
        let body = try #require(String(bytes: try JSONCoding.makeEncoder().encode(crash), encoding: .utf8))
        #expect(body.contains(#""source":"crash_report""#))

        server.withState { $0.bugReportsSentToday = FakeTerminatorServer.bugReportsPerDay }
        _ = try await client.send(API.sendBugReport(crash))  // a person's 10 used up: a crash report still goes
        server.withState { $0.crashReportsSentToday = FakeTerminatorServer.crashReportsPerDay }
        crash.clientID = "metrickit-2"
        await #expect(throws: APIError.http(status: 429, detail: "Too many crash reports today; try again in 1 hour(s).")) {
            try await client.send(API.sendBugReport(crash))
        }
        server.withState { $0.bugReportsSentToday = 0 }
        _ = try await client.send(API.sendBugReport(upload()))  // and the crash reports' don't stop a person's
        #expect(server.withState { $0.bugReports.map(\.upload.source) } == [.crashReport, nil])
    }

    @Test func aSignatureIsSentAndOneTheServerWouldRefuseIsA422() async throws {
        let client = try await loggedIn()
        var crash = upload("metrickit-1")
        crash.source = .crashReport
        crash.signature = "v1:4f2a9c0e1b7d3a85"
        let body = try #require(String(bytes: try JSONCoding.makeEncoder().encode(crash), encoding: .utf8))
        #expect(body.contains(#""signature":"v1:4f2a9c0e1b7d3a85""#))
        _ = try await client.send(API.sendBugReport(crash))

        crash.clientID = "metrickit-2"
        crash.signature = "v1/not safe in a URL"
        await #expect(throws: APIError.http(status: 422, detail: "A signature is letters, digits and ._:- only.")) {
            try await client.send(API.sendBugReport(crash))
        }
    }

    @Test func sentAgainAfterALostAnswerIsStoredOnce() async throws {
        let client = try await loggedIn()
        let first = try await client.send(API.sendBugReport(upload()))
        // As if the first answer was lost and the user tapped Send again: the same client id.
        let again = try await client.send(API.sendBugReport(upload()))
        #expect(again.id == first.id)
        #expect(server.withState { $0.bugReports.count } == 1)
    }

    @Test func anEditSentAfterALostAnswerIsStoredToo() async throws {
        let client = try await loggedIn()
        var attempt = SendAttempt<String>()
        let first = attempt.id(for: "The list didn't refresh.")
        _ = try await client.send(API.sendBugReport(upload(first.uuidString)))
        // The answer was lost; the same report again keeps its id, an edited one gets a new one.
        #expect(attempt.id(for: "The list didn't refresh.") == first)
        let edited = attempt.id(for: "The list didn't refresh after a pull.")
        #expect(edited != first)
        _ = try await client.send(API.sendBugReport(upload(edited.uuidString)))
        #expect(server.withState { $0.bugReports.count } == 2)
    }

    @Test func theSummaryIsCountedAsTheServerCountsIt() {
        #expect(BugReportUpload.summaryFits(String(repeating: "a", count: 4000) + "\n  "))  // trimmed, as sent
        #expect(!BugReportUpload.summaryFits(String(repeating: "a", count: 4001)))
        // 2,001 characters but 4,002 scalars: the server would refuse it.
        #expect(!BugReportUpload.summaryFits(String(repeating: "👍🏽", count: 2001)))
    }

    @Test func aRefusalSaysWhyInTheServersWords() async throws {
        let client = try await loggedIn()
        server.withState { $0.bugReportsSentToday = FakeTerminatorServer.bugReportsPerDay }
        await #expect(throws: APIError.http(status: 429, detail: "That's 10 bug reports today. Try again tomorrow.")) {
            try await client.send(API.sendBugReport(upload("another")))
        }
    }

    @Test func aReportThatFitsGoesAsShared() {
        let small = report(lines: 10)
        #expect(small.serverText(includingLogs: true) == small.text(includingLogs: true))
    }

    // Against a small limit, so the redaction (slow on hundreds of kilobytes) has little to do.
    @Test func aReportTooBigLeavesOutTheEarlierLaunchThenTheOldestLines() {
        let big = report(lines: 100, lineLength: 100)  // about 14,000 bytes
        let limit = 5000
        #expect(big.text(includingLogs: true).utf8.count > limit)
        let text = big.serverText(includingLogs: true, maxBytes: limit)
        #expect(text.utf8.count <= limit)
        #expect(text.contains("## What happened\n\nSlow"))  // the facts always go
        #expect(!text.contains("an earlier launch's line"))
        #expect(text.contains("(The launch before's logs left out, to fit the server's limit.)"))
        #expect(text.contains("oldest left out, to fit the server's limit"))
        #expect(text.contains("line 99 "))  // the newest kept
        #expect(!text.contains("line 0 "))
    }

    @Test func itsCountedInBytesNotCharacters() {
        // Four bytes a character: under the limit in characters, over it in bytes.
        let emoji = report(lines: 20, lineLength: 0, earlier: nil)
            .withLogs((0..<20).map { _ in String(repeating: "🏃", count: 50) })
        let limit = 3000
        #expect(emoji.text(includingLogs: true).count < limit)
        #expect(emoji.text(includingLogs: true).utf8.count > limit)
        #expect(emoji.serverText(includingLogs: true, maxBytes: limit).utf8.count <= limit)
    }
}

private extension BugReport {
    func withLogs(_ messages: [String]) -> BugReport {
        var report = self
        report.logs = messages.map { LogLine(date: createdAt, category: "app", level: "notice", message: $0) }
        return report
    }
}

import Foundation
import TerminatorKit
import Testing
@testable import Terminator

/// Sending a bug report to the server, from the bug report screen.
extension AppModelTests {
    @Test func aBugReportIsSentWithWhatsSharedAndStoredOnceIfSentAgain() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        var report = await model.collectBugReport()
        report.summary = "  The list didn't refresh.\n"
        let shared = report.text(includingLogs: false)
        let id = UUID()
        try await model.sendBugReport(report, shared: shared, includingLogs: false, clientID: id)
        // A second tap, as after an answer lost: the same id, so one report.
        try await model.sendBugReport(report, shared: shared, includingLogs: false, clientID: id)
        let stored = try #require(server.withState { $0.bugReports.first })
        #expect(server.withState { $0.bugReports.count } == 1)
        #expect(stored.upload.report == shared)
        #expect(stored.upload.summary == "The list didn't refresh.")
        #expect(stored.upload.clientID == id.uuidString)
        #expect(stored.upload.appVersion?.isEmpty == false)
    }

    @Test func aRefusedBugReportSaysWhyInTheServersWords() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let report = await model.collectBugReport()
        server.withState { $0.bugReportsSentToday = FakeTerminatorServer.bugReportsPerDay }
        await #expect(throws: APIError.http(status: 429, detail: "That's 10 bug reports today. Try again tomorrow.")) {
            try await model.sendBugReport(report, shared: report.text(includingLogs: false), includingLogs: false, clientID: UUID())
        }
    }
}

import Foundation
import TerminatorKit
import Testing
@testable import Terminator

/// iOS's crash and hang reports (MetricKit): in every bug report, and with "Send crash
/// reports" on, sent to the server as bug reports, each once.
extension AppModelTests {
    private func loggedIn() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
    }

    /// Fixed for the whole run, so the same crash made twice is the same report.
    private static let crashEnd = Date.now - 3600

    private func crash(signal: Int = 11) -> AppDiagnostic {
        AppDiagnostic(
            kind: .crash, start: Self.crashEnd - 3600, end: Self.crashEnd, appVersion: "0.38.1 (46)", system: "iOS 27.1 (25B74)",
            device: "iPhone18,1", details: [.init("Signal", CrashNames.signal(signal))],
            threads: [StackThread(attributed: true, frames: [
                StackFrame(binary: "Terminator", offset: 0x1a2b, address: nil, samples: nil, depth: 0)
            ])]
        )
    }

    private var sentReports: [FakeBugReport] { server.withState { $0.bugReports } }

    @Test func aCrashIsKeptForBugReportsAndNotSentUntilAsked() async throws {
        try await loggedIn()
        await model.received(crash())
        #expect(sentReports.isEmpty)  // the switch is off until turned on

        let text = await model.collectBugReport().text(includingLogs: false)
        #expect(text.contains("- Reports from iOS: 1 × crash"))
        #expect(text.contains("## The latest crash, as iOS reported it"))
        #expect(text.contains("Terminator +0x1a2b"))
    }

    @Test func turnedOnACrashIsSentOnceWithItsOwnID() async throws {
        try await loggedIn()
        await model.received(crash())
        await model.setSendsCrashReports(true)  // sends what's waiting
        let sent = try #require(sentReports.first?.upload)
        #expect(sentReports.count == 1)
        #expect(sent.clientID == AutomaticCrashReport.clientID(for: crash()))
        #expect(sent.summary.hasPrefix("Sent by the app: the app crashed (SIGSEGV)"))
        #expect(sent.appVersion == "0.38.1 (46)")
        #expect(AppModel.appBinary == "Terminator")  // the name MetricKit gives the app's own frames
        #expect(sent.signature == crash().signature(appBinary: "Terminator"))
        #expect(sent.report.contains("- Address: http://localhost:8847"))
        #expect(!sent.report.contains("## Logs"))

        await model.received(crash())  // handed over again
        await model.sendCrashReports()  // back in the app
        #expect(sentReports.count == 1)
        await model.received(crash(signal: 6))
        #expect(sentReports.count == 2)
    }

    @Test func oneStoredBeforeItsAnswerWasLostIsStoredOnce() async throws {
        try await loggedIn()
        // The server stored it, but the answer never came: it's still waiting on the phone.
        let upload = AutomaticCrashReport.upload(for: crash(), facts: BugReport(sections: []), appBinary: AppModel.appBinary)
        let receipt = BugReportReceipt(id: UUID(), createdAt: .now, clientID: upload.clientID)
        server.withState { $0.bugReports.append(FakeBugReport(receipt: receipt, upload: upload)) }
        await model.received(crash())
        await model.setSendsCrashReports(true)
        #expect(sentReports.count == 1)  // the server's 200: the one it had
        await model.sendCrashReports()
        #expect(server.requests.filter { $0 == "POST bug-reports" }.count == 1)  // not sent a third time
    }

    @Test func offlineOrAtTheLimitItWaitsForLater() async throws {
        try await loggedIn()
        await model.setSendsCrashReports(true)
        server.isOffline = true
        await model.received(crash())
        #expect(sentReports.isEmpty)

        server.isOffline = false
        server.withState { $0.crashReportsSentToday = FakeTerminatorServer.crashReportsPerDay }  // 429
        await model.sendCrashReports()
        #expect(sentReports.isEmpty)

        server.withState { $0.crashReportsSentToday = 0 }
        await model.sendCrashReports()
        #expect(sentReports.count == 1)
    }

    @Test func oneKeptWhileLoggedOutIsSentOnceLoggedIn() async throws {
        await model.start()
        await model.setSendsCrashReports(true)
        await model.received(crash())
        #expect(sentReports.isEmpty)
        try await loggedIn()  // the login's sync sends it
        #expect(sentReports.count == 1)
    }

    @Test func aCrashReportSaysWhatItIsAndLeavesRoomForAPersonsReport() async throws {
        try await loggedIn()
        server.withState { $0.bugReportsSentToday = FakeTerminatorServer.bugReportsPerDay }  // a person's are used up
        await model.setSendsCrashReports(true)
        await model.received(crash())
        #expect(sentReports.map(\.upload.source) == [.crashReport])
    }

    @Test func turnedOffDuringASendTheRestWait() async throws {
        try await loggedIn()
        await model.received(crash())
        await model.received(crash(signal: 6))
        server.gate.hold("POST bug-reports")
        async let sending: Void = model.setSendsCrashReports(true)
        await server.gate.arrival(of: "POST bug-reports")
        await model.saveSendsCrashReports(false)  // saved at once, while the first is on its way
        server.gate.release("POST bug-reports")
        await sending
        #expect(sentReports.count == 1)  // the one already sent; not the second
    }

    @Test func loggedOutNothingIsSent() async throws {
        await model.start()
        await model.setSendsCrashReports(true)
        await model.received(crash())
        #expect(server.requests.filter { $0 == "POST bug-reports" }.isEmpty)
    }
}

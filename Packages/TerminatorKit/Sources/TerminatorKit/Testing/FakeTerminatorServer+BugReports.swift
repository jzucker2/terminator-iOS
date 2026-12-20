import Foundation

/// A bug report the fake server stored.
public struct FakeBugReport: Sendable, Equatable {
    public var receipt: BugReportReceipt
    public var upload: BugReportUpload

    /// For a test to store one before the app sends it (an answer lost on the way).
    public init(receipt: BugReportReceipt, upload: BugReportUpload) {
        self.receipt = receipt
        self.upload = upload
    }
}

// `POST /bug-reports`, as the server answers it (its routes/bug_reports.py and
// services/bug_reports.py): a `client_id` sent before gets that report back (`200`) without
// checking the limits again; then 20 waiting (`409`), 10 a day (`429`), and what doesn't fit (`422`).
extension FakeTerminatorServer {
    public static let bugReportsWaitingMax = 20
    public static let bugReportsPerDay = 10

    func routeBugReport(body: Data?, state: inout State) throws -> (Int, Data?) {
        let sent = try decoder.decode(BugReportUpload.self, from: body ?? Data())
        if let id = sent.clientID, let stored = state.bugReports.first(where: { $0.receipt.clientID == id }) {
            return (200, try encoder.encode(stored.receipt))
        }
        if sent.report.isEmpty || sent.report.utf8.count > BugReportUpload.reportMaxBytes {
            return (422, try encoder.encode(["detail": "A report can be at most 400,000 bytes (UTF-8)."]))
        }
        if sent.summary.unicodeScalars.count > BugReportUpload.summaryMax {
            return (422, try encoder.encode(["detail": "String should have at most 4000 characters"]))
        }
        if state.bugReports.count >= Self.bugReportsWaitingMax {
            let detail = "You have 20 bug reports waiting to be read. Send more once the admins have dealt with them."
            return (409, try encoder.encode(["detail": detail]))
        }
        if state.bugReportsSentToday >= Self.bugReportsPerDay {
            return (429, try encoder.encode(["detail": "That's 10 bug reports today. Try again tomorrow."]))
        }
        let receipt = BugReportReceipt(id: UUID(), createdAt: .now, clientID: sent.clientID)
        state.bugReports.append(FakeBugReport(receipt: receipt, upload: sent))
        state.bugReportsSentToday += 1
        return (201, try encoder.encode(receipt))
    }
}

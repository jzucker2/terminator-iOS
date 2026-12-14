import CoreTransferable
import SwiftUI
import TerminatorKit
import UniformTypeIdentifiers

/// Writes up a bug: what happened, plus facts about the app and its logs, shown in full and
/// shared as a text file through the share sheet (Mail, Messages, AirDrop, Files...). Nothing
/// is sent anywhere by the app itself.
struct BugReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Made from the login screen: the server typed there and its error, for the report.
    var login: LoginAttempt?
    @State private var summary = ""
    @State private var includeLogs = true
    @State private var report: BugReport?
    // Worked out once when the report is collected, not on every keystroke: thousands of lines.
    @State private var logsText = ""
    @State private var recentLines: [String] = []
    @State private var earlierLines: [String] = []

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What did you do, what happened, and what did you expect?", text: $summary, axis: .vertical)
                        .lineLimit(3...10)
                        .accessibilityIdentifier("bugReport.summary")
                } header: {
                    Text("What happened")
                }
                Section {
                    Toggle("Include logs", isOn: $includeLogs)
                } footer: {
                    Text("Logs from this launch and the one before. They never hold passwords, tokens or health "
                        + "values, and email addresses and tokens are hidden again before sharing. "
                        + "Read everything below before you share it.")
                }
                if let report {
                    Section("What's shared") {
                        // As it'll be shared: with what's written above, as it's typed.
                        Text(withSummary(report).factsText)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .accessibilityIdentifier("bugReport.preview")
                        if includeLogs {
                            NavigationLink("Logs: \(recentLines.count) lines from this launch") {
                                LogLinesView(title: "This launch", lines: recentLines)
                            }
                            if !earlierLines.isEmpty {
                                NavigationLink("Logs: \(earlierLines.count) lines from the launch before") {
                                    LogLinesView(title: "The launch before", lines: earlierLines)
                                }
                            }
                        } else {
                            Text("Logs not included.")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Section { ProgressView("Collecting…") }
                }
            }
            .navigationTitle("Report a bug")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let report {
                        ShareLink(
                            item: BugReportFile(text: shared(report), name: fileName(report)),
                            preview: SharePreview("Terminator bug report")
                        ) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("bugReport.share")
                    }
                }
            }
            .task {
                let collected = await model.collectBugReport(login: login)
                logsText = collected.logsText
                recentLines = collected.recentLogs.map(\.formatted)
                earlierLines = collected.earlierLogs?.split(separator: "\n").map(String.init) ?? []
                report = collected
            }
        }
    }

    private func withSummary(_ report: BugReport) -> BugReport {
        var report = report
        report.summary = summary
        return report
    }

    /// As `BugReport.text(includingLogs:)`, with the logs worked out once.
    private func shared(_ report: BugReport) -> String {
        withSummary(report).factsText + (includeLogs ? logsText : BugReport.logsLeftOut)
    }

    private func fileName(_ report: BugReport) -> String {
        let stamp = report.createdAt.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
        return "terminator-bug-report-\(stamp.replacingOccurrences(of: ":", with: "-")).txt"
    }
}

/// Log lines as they're shared (redacted), drawn only as they scroll into view.
private struct LogLinesView: View {
    let title: String
    let lines: [String]

    var body: some View {
        List(lines.indices, id: \.self) { index in
            Text(Redaction.redact(lines[index]))
                .font(.caption2.monospaced())
                .textSelection(.enabled)
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The report as a .txt file for the share sheet, written when it's shared.
private struct BugReportFile: Transferable {
    let text: String
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { file in
            let url = URL.temporaryDirectory.appending(path: file.name)
            try file.text.write(to: url, atomically: true, encoding: .utf8)
            return SentTransferredFile(url)
        }
    }
}

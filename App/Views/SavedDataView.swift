import SwiftUI
import TerminatorKit

/// Settings › Sync › Saved data: how much is saved on the phone, and a button to remove the
/// older part of it, which the server still has.
struct SavedDataView: View {
    @Environment(AppModel.self) private var model
    @State private var summary: SavedDataSummary?
    @State private var confirming = false
    @State private var isFreeing = false
    @State private var message: String?

    var body: some View {
        Form {
            Section("On this phone") {
                if let summary {
                    LabeledContent("Activities", value: summary.saved.activities.formatted())
                    LabeledContent("Measurements", value: summary.saved.measurements.formatted())
                    LabeledContent("Days of totals", value: summary.saved.days.formatted())
                    if let size = summary.size {
                        LabeledContent("Size", value: size.formatted(.byteCount(style: .file)))
                    }
                } else {
                    ProgressView()
                }
            }
            Section {
                Button("Free up space…") { confirming = true }
                    .disabled(summary?.older.isEmpty != false || isFreeing)
                    .accessibilityIdentifier("savedData.freeUp")
                if let message { Text(message).foregroundStyle(.secondary) }
            } footer: {
                if let older = summary?.older {
                    Text(older.isEmpty
                        ? "Nothing older to remove: this is what each sync keeps."
                        : "Removes \(Self.words(older)) older than each sync keeps.")
                }
            }
        }
        .navigationTitle("Saved data")
        .task { summary = await model.savedData() }
        .alert("Free up space?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { Task { await freeUp() } }
        } message: {
            Text("Your server keeps everything. Older activities and charts are read from it again when you go back to them, "
                + "which needs the network. Changes not sent yet stay.")
        }
    }

    private func freeUp() async {
        isFreeing = true
        defer { isFreeing = false }
        do {
            try await model.freeUpSpace()
            message = "Done."
        } catch {
            message = error.localizedDescription
        }
        summary = await model.savedData()
    }

    /// "1,240 activities, 1 measurement and 30 days", leaving out what there's none of.
    static func words(_ counts: SavedDataCounts) -> String {
        [(counts.activities, "activity", "activities"), (counts.measurements, "measurement", "measurements"), (counts.days, "day", "days")]
            .filter { $0.0 > 0 }
            .map { "\($0.0.formatted()) \($0.0 == 1 ? $0.1 : $0.2)" }
            .formatted(.list(type: .and))
    }
}

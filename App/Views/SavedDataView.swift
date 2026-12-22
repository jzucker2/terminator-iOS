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
                } else {
                    ProgressView()
                }
            }
            Section {
                if let size = summary?.size {
                    LabeledContent("Size", value: size.formatted(.byteCount(style: .file)))
                        .accessibilityIdentifier("savedData.size")
                }
                Button("Free up space…", role: .destructive) { confirming = true }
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
            Text("This removes \(Self.words(summary?.older ?? SavedDataCounts())) from this phone. They won't show offline, "
                + "or in search, until they're read from your server again as you scroll back or open a chart's All. "
                + "Your server keeps everything, and changes not sent yet stay.")
        }
    }

    private func freeUp() async {
        isFreeing = true
        defer { isFreeing = false }
        let before = summary?.size
        do {
            try await model.freeUpSpace()
            summary = await model.savedData()
            message = Self.freed(from: before, to: summary?.size)
        } catch {
            message = error.localizedDescription
        }
    }

    /// How much smaller it got, or just that it's done when the size didn't change (or isn't known).
    static func freed(from before: Int64?, to after: Int64?) -> String {
        guard let before, let after, after < before else { return "Done." }
        return "Freed up \((before - after).formatted(.byteCount(style: .file)))."
    }

    /// "1,240 activities, 1 measurement and 30 days", leaving out what there's none of.
    static func words(_ counts: SavedDataCounts) -> String {
        [(counts.activities, "activity", "activities"), (counts.measurements, "measurement", "measurements"), (counts.days, "day", "days")]
            .filter { $0.0 > 0 }
            .map { "\($0.0.formatted()) \($0.0 == 1 ? $0.1 : $0.2)" }
            .formatted(.list(type: .and))
    }
}

/// Settings' row for it, with the size, read each time it shows (back from the page too).
struct SavedDataRow: View {
    @Environment(AppModel.self) private var model
    @State private var size: Int64?

    var body: some View {
        NavigationLink {
            SavedDataView()
        } label: {
            LabeledContent("Saved data", value: size?.formatted(.byteCount(style: .file)) ?? "")
        }
        .onAppear { size = model.savedDataSize }
        .accessibilityIdentifier("settings.savedData")
    }
}

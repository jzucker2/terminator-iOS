import SwiftUI
import TerminatorKit

/// Adds a measurement by hand (a waist measured with a tape), as the server's Measurements page
/// does. It shows in the list at once, and is sent when the server can be reached.
struct AddMeasurementSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let units: UnitSystem

    @State private var kind = HealthMeasurementKind.weight
    @State private var text = ""
    @State private var measuredAt = Date.now
    @State private var error: String?
    @State private var isSaving = false
    /// Made once, so a second tap on Save can't add it twice.
    @State private var newID = UUID()
    @FocusState private var valueFocused: Bool

    private var value: Double? { NewMeasurement.number(from: text) }
    private var unit: String { kind.entryUnit(for: units) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Measurement", selection: $kind) {
                        ForEach(HealthMeasurementKind.allCases) { Text($0.label).tag($0) }
                    }
                    .accessibilityIdentifier("addMeasurement.kind")
                    LabeledContent("Value") {
                        HStack(spacing: 4) {
                            TextField("0", text: $text)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .focused($valueFocused)
                                .accessibilityLabel("Value")
                                .accessibilityIdentifier("addMeasurement.value")
                            if unit != "count" { Text(unit).foregroundStyle(.secondary) }
                        }
                    }
                    DatePicker("Measured", selection: $measuredAt, in: ...Date.now)
                } footer: {
                    Text("Kept on your server, not in Apple Health. Offline, it's sent when you're back online.")
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Add a measurement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(value == nil || isSaving)
                        .accessibilityIdentifier("addMeasurement.save")
                }
            }
            .onAppear { valueFocused = true }
            .onChange(of: kind) { error = nil }  // it was about the other kind's range
        }
        .presentationDetents([.medium, .large])
    }

    private func save() async {
        guard let value, !isSaving else { return }
        isSaving = true  // until it closes, or there's something to put right
        do {
            try await model.addMeasurement(NewMeasurement(kind: kind, value: value, unit: unit, measuredAt: measuredAt), localID: newID)
            dismiss()
        } catch {
            self.error = error.localizedDescription
            isSaving = false
        }
    }
}

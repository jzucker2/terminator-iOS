import SwiftData
import SwiftUI
import TerminatorKit

/// Adds a routine (from scratch, a built-in one or a workout), or changes one.
struct RoutineFormSheet: View {
    enum Start {
        case blank
        case edit(CachedRoutine)
        case copy(CachedRoutine)
        case workout(CachedWorkout)
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let start: Start
    @Query private var profiles: [CachedProfile]

    @State private var name = ""
    @State private var note = ""
    @State private var entries: [WorkoutEntryDraft] = []
    /// What it opened with, when changing one: only what's changed from it is sent.
    @State private var original: RoutineFields?
    /// The routine being changed, or the workout it's saved from: read once, as either can be deleted
    /// elsewhere while this is open.
    @State private var editedID: UUID?
    @State private var workoutID: UUID?
    @State private var units = UnitSystem.metric
    @State private var loaded = false
    @State private var isSaving = false
    /// A new one's id, for as long as the form is open: saved twice, it's still one.
    @State private var newID = UUID()
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name).accessibilityIdentifier("routine.name")
                    TextField("Note", text: $note, axis: .vertical).lineLimit(1...8)
                } footer: {
                    Text(
                        "Give each exercise the sets to aim for: up to \(RoutineRules.entriesMax) exercises "
                            + "of \(RoutineRules.setsMax) sets."
                    )
                }
                WorkoutEntriesEditor(entries: $entries, units: units, setsMax: RoutineRules.setsMax)
                if let error { Text(error).foregroundStyle(.red).accessibilityIdentifier("routine.error") }
            }
            .navigationTitle(original == nil ? "New routine" : "Edit routine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(isSaving)
                        .accessibilityIdentifier("routine.save")
                }
            }
            .onAppear(perform: load)
            .interactiveDismissDisabled(!entries.isEmpty)  // a swipe would lose what's typed
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        units = profiles.first?.unitSystem ?? .metric
        let shown: RoutineFields
        switch start {
        case .blank:
            return
        case let .edit(routine):
            shown = routine.fields
            original = shown
            editedID = routine.localID
        case let .copy(routine):
            shown = routine.fields
        case let .workout(workout):
            workoutID = workout.localID
            // Its note is about that day.
            shown = RoutineFields(name: workout.fields.name ?? "", entries: workout.fields.entries)
        }
        name = shown.name
        note = shown.note ?? ""
        entries = shown.entries.map { WorkoutEntryDraft($0, units: units) }
    }

    private func save() async {
        guard !isSaving else { return }
        isSaving = true  // until it closes, or there's something to put right
        do {
            var fields = RoutineFields(name: name, note: note.isEmpty ? nil : note)
            for entry in entries { fields.entries.append(try entry.typed(units: units)) }
            if fields.entries.isEmpty, original?.entries.isEmpty != true {
                throw WorkoutRules.Problem(message: "Add at least one exercise.")
            }
            if let editedID, let original {
                try await model.updateRoutine(editedID, from: original, to: fields)
            } else {
                try await model.addRoutine(fields, localID: newID, fromWorkout: workoutID)
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
            isSaving = false
        }
    }
}

import SwiftData
import SwiftUI
import TerminatorKit

/// One workout: what was done, and the activity it was.
struct WorkoutDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let workout: CachedWorkout
    /// Not from the activity's own page.
    var linksActivity = true
    @Query private var profiles: [CachedProfile]
    @State private var editing = false
    @State private var savingAsRoutine = false
    @State private var confirming = false
    @State private var message: String?

    var body: some View {
        if workout.isDeleted || workout.modelContext == nil {
            ContentUnavailableView("This workout is gone", systemImage: "dumbbell")
        } else {
            details(workout.fields)
        }
    }

    private func details(_ fields: WorkoutFields) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(fields.title).font(.title2.bold())
                    Text(WorkoutWords.day(fields.doneOn)).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                if let refusal = workout.refusal {
                    Label(
                        "The server didn't take it: \(refusal) Edit it and save to send it again.", systemImage: "exclamationmark.triangle"
                    )
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("workout.refusal")
                } else if workout.syncState != .synced {
                    Label("Changed here; not sent to the server yet.", systemImage: "icloud.and.arrow.up")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let note = fields.note { Text(note).textSelection(.enabled) }
                if linksActivity, let id = fields.activityID {
                    Button("Open its activity", systemImage: "figure.run") { Task { await model.openActivity(id) } }
                        .accessibilityIdentifier("workout.activity")
                }
            }
            if !fields.entries.isEmpty {
                Section { WorkoutEntriesList(entries: fields.entries, units: profiles.first?.unitSystem ?? .metric) }
            }
            if let message { Text(message).foregroundStyle(.red) }
            Section {
                if !fields.entries.isEmpty {
                    Button("Save as a routine", systemImage: "list.bullet.clipboard") { savingAsRoutine = true }
                        .accessibilityIdentifier("workout.saveAsRoutine")
                }
                Button("Delete", role: .destructive) { confirming = true }
                    .accessibilityIdentifier("workout.delete")
            }
        }
        .accessibilityIdentifier("workout.page")
        .navigationTitle("Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Edit", systemImage: "pencil") { editing = true }
                .accessibilityIdentifier("workout.edit")
        }
        .sheet(isPresented: $editing) { WorkoutFormSheet(workout: workout) }
        .sheet(isPresented: $savingAsRoutine) { RoutineFormSheet(start: .workout(workout)) }
        .alert("Delete this workout?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { delete() }
        } message: {
            Text(fields.activityID == nil ? "It's deleted for good." : "It's deleted for good. Its activity stays.")
        }
    }

    private func delete() {
        let id = workout.localID
        Task {
            do {
                try await model.deleteWorkout(id)
                dismiss()  // not before: a failure is said here
            } catch {
                message = error.localizedDescription
            }
        }
    }
}

/// On an activity's page: the exercises logged for it, or the way to log them.
struct ActivityWorkoutSection: View {
    @Environment(AppModel.self) private var model
    let activity: CachedActivity
    let units: UnitSystem
    @Query private var workouts: [CachedWorkout]
    @State private var opened: CachedWorkout?
    @State private var adding = false

    init(activity: CachedActivity, units: UnitSystem) {
        self.activity = activity
        self.units = units
        _workouts = Query(CachedWorkout.of(activity: activity.remoteID))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let workout = workouts.first {
                Button { opened = workout } label: {
                    HStack {
                        Text(workout.fields.name ?? "Exercises and sets").font(.headline)
                        WorkoutStateIcon(workout: workout)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("activity.workout")
                WorkoutEntriesList(entries: workout.fields.entries, units: units)
            } else {
                Button("Log exercises and sets", systemImage: "dumbbell") { adding = true }
                    .accessibilityIdentifier("activity.logWorkout")
            }
        }
        .task(id: activity.remoteID) { await model.loadWorkout(ofActivity: activity.remoteID) }
        .sheet(isPresented: $adding) { WorkoutFormSheet(workout: nil, activity: activity) }
        .sheet(item: $opened) { workout in
            NavigationStack {
                WorkoutDetailView(workout: workout, linksActivity: false)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { opened = nil } } }
            }
        }
    }
}

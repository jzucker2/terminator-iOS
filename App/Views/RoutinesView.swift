import SwiftData
import SwiftUI
import TerminatorKit

/// The user's routines, then the built-in ones: read as it opens, kept to use offline.
struct RoutinesView: View {
    @Environment(AppModel.self) private var model
    @Query(filter: CachedRoutine.visible) private var routines: [CachedRoutine]
    @State private var adding = false
    @State private var isReading = false
    @State private var problem: String?

    var body: some View {
        let shown = CachedRoutine.inOrder(routines)
        List {
            if let problem, !routines.isEmpty {
                Text("Showing what's saved on this phone. \(problem)").font(.footnote).foregroundStyle(.secondary)
            }
            if !routines.isEmpty {
                Section("Yours") {
                    ForEach(shown.filter { !$0.isBuiltIn }, content: row)
                    Button("Add a routine", systemImage: "plus") { adding = true }
                        .accessibilityIdentifier("routines.add")
                }
                Section("Built in") { ForEach(shown.filter(\.isBuiltIn), content: row) }
            }
        }
        .accessibilityIdentifier("routines.list")
        .overlay {
            if routines.isEmpty {
                if isReading {
                    ProgressView()
                } else {
                    ContentUnavailableView {
                        Label("No routines yet", systemImage: "list.bullet.clipboard")
                    } description: {
                        Text(problem ?? "Exercises in order with the sets to aim for, to log a workout from.")
                    } actions: {
                        Button("Try again") { Task { await read() } }
                        Button("Add a routine") { adding = true }
                    }
                }
            }
        }
        .navigationTitle("Routines")
        .task { await read(again: false) }
        .refreshable { await read() }
        .sheet(isPresented: $adding) { RoutineFormSheet(start: .blank) }
    }

    private func row(_ routine: CachedRoutine) -> some View {
        NavigationLink {
            RoutineDetailView(routine: routine)
        } label: {
            let fields = routine.fields
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(fields.name)
                    NotSentIcon(state: routine.syncState)
                }
                if let summary = fields.summary { Text(summary).font(.caption).foregroundStyle(.secondary) }
            }
            .accessibilityElement(children: .combine)
        }
        .accessibilityIdentifier("routines.row")
    }

    /// `again`: also when a sync has brought them already.
    private func read(again: Bool = true) async {
        isReading = true
        defer { isReading = false }
        do {
            if again { try await model.refreshRoutines() } else { try await model.readRoutinesIfMissing() }
            problem = nil
        } catch is CancellationError {
            // Left the screen, or logged out.
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// One routine: what to do, and the way to log a workout from it.
struct RoutineDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let routine: CachedRoutine
    @Query private var profiles: [CachedProfile]
    @State private var starting = false
    @State private var editing = false
    @State private var confirming = false
    @State private var message: String?

    var body: some View {
        if routine.isDeleted || routine.modelContext == nil {
            ContentUnavailableView("This routine is gone", systemImage: "list.bullet.clipboard")
        } else {
            details(routine.fields)
        }
    }

    private func details(_ fields: RoutineFields) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(fields.name).font(.title2.bold())
                    Text([routine.isBuiltIn ? "Built in" : nil, fields.summary].compactMap(\.self).joined(separator: " · "))
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                if routine.syncState != .synced {
                    Label("Changed here; not sent to the server yet.", systemImage: "icloud.and.arrow.up")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let note = fields.note { Text(note).textSelection(.enabled) }
                Button("Start a workout", systemImage: "play.circle") { starting = true }
                    .disabled(fields.entries.isEmpty)
                    .accessibilityIdentifier("routine.start")
            }
            if !fields.entries.isEmpty {
                Section { WorkoutEntriesList(entries: fields.entries, units: profiles.first?.unitSystem ?? .metric) }
            }
            if let message { Text(message).foregroundStyle(.red) }
            Section {
                if routine.isBuiltIn {
                    Button("Make my own copy", systemImage: "plus.square.on.square") { editing = true }
                        .accessibilityIdentifier("routine.copy")
                } else {
                    Button("Delete", role: .destructive) { confirming = true }
                        .accessibilityIdentifier("routine.delete")
                }
            } footer: {
                if routine.isBuiltIn { Text("Built-in routines can't be changed: your own copy can.") }
            }
        }
        .accessibilityIdentifier("routine.page")
        .navigationTitle("Routine")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !routine.isBuiltIn {
                Button("Edit", systemImage: "pencil") { editing = true }
                    .accessibilityIdentifier("routine.edit")
            }
        }
        .sheet(isPresented: $starting) { WorkoutFormSheet(workout: nil, routineID: routine.localID) }
        .sheet(isPresented: $editing) { RoutineFormSheet(start: routine.isBuiltIn ? .copy(routine) : .edit(routine)) }
        .alert("Delete this routine?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { delete() }
        } message: {
            Text("It's deleted for good. Workouts logged from it stay.")
        }
    }

    private func delete() {
        let id = routine.localID
        Task {
            do {
                try await model.deleteRoutine(id)
                dismiss()  // not before: a failure is said here
            } catch {
                message = error.localizedDescription
            }
        }
    }
}

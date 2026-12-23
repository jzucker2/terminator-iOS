import SwiftUI
import TerminatorKit

/// One exercise or pose: what it works, how it's done, and the user's changes to it.
struct ExerciseDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let exercise: CachedExercise
    /// Nil when it can't be read: the page goes without it.
    @State private var progress: ExerciseProgressDTO?
    @State private var editing = false
    @State private var confirming = false
    @State private var message: String?

    var body: some View {
        if exercise.isDeleted || exercise.modelContext == nil {
            ContentUnavailableView("This exercise is gone", systemImage: "dumbbell")
        } else {
            details(exercise.fields)
        }
    }

    private var isOwn: Bool { exercise.source == ExerciseWords.own }

    private func details(_ fields: ExerciseFields) -> some View {
        List {
            Section { header(fields) }
            if let progress { ExerciseProgressSection(progress: progress) }
            facts(fields)
            howTo(fields)
            lines("Easier ways", fields.modifications)
            lines("When to avoid it", fields.avoidIf)
            if let credit = exercise.attribution {
                Section { Text(ExerciseCredit.linked(credit)).font(.footnote).foregroundStyle(.secondary) }
                    .accessibilityIdentifier("exercise.credit")
            }
            if let message { Text(message).foregroundStyle(.red) }
            if exercise.source != ExerciseWords.library {
                Section {
                    Button(isOwn ? "Delete" : "Undo my changes", role: .destructive) { confirming = true }
                        .accessibilityIdentifier("exercise.delete")
                }
            }
        }
        .accessibilityIdentifier("exercise.page")
        .task(id: exercise.remoteID) {
            if let id = exercise.remoteID, let read = await model.exerciseProgress(id) { progress = read }
        }
        .navigationTitle(exercise.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Edit", systemImage: "pencil") { editing = true }
                .accessibilityIdentifier("exercise.edit")
        }
        .sheet(isPresented: $editing) { ExerciseFormSheet(exercise: exercise) }
        .alert(isOwn ? "Delete this?" : "Undo your changes?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button(isOwn ? "Delete" : "Undo my changes", role: .destructive) { delete() }
        } message: {
            Text(isOwn ? "It's deleted for good." : "It goes back to how it came in the library.")
        }
    }

    @ViewBuilder private func header(_ fields: ExerciseFields) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(fields.name).font(.title2.bold())
                Spacer(minLength: 8)
                ExerciseBadge(source: exercise.source)
            }
            if let sanskrit = fields.sanskrit { Text(sanskrit).italic().foregroundStyle(.secondary) }
            if !fields.altNames.isEmpty {
                Text("Also: " + fields.altNames.joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        if exercise.syncState != .synced {
            Label("Changed here; not sent to the server yet.", systemImage: "icloud.and.arrow.up")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func facts(_ fields: ExerciseFields) -> some View {
        Section {
            LabeledContent("Kind", value: ExerciseWords.kindLabel(exercise.kind))
            fact("Category", fields.category)
            fact("Level", fields.level)
            fact("Equipment", fields.equipment)
            fact("Movement", fields.mechanic)
            fact("Force", fields.force)
            muscles("Works most", fields.muscles)
            muscles("Also works", fields.secondaryMuscles)
            if let seconds = fields.holdSeconds {
                let held = Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .wide))
                LabeledContent("Usually held", value: held)
            }
        }
    }

    @ViewBuilder private func howTo(_ fields: ExerciseFields) -> some View {
        Section("How it's done") {
            if let description = fields.description { Text(description).textSelection(.enabled) }
            ForEach(Array(fields.cues.enumerated()), id: \.offset) { Label($1, systemImage: "checkmark") }
            if let breath = fields.breath { LabeledContent("Breath", value: breath) }
            if let gaze = fields.gaze { LabeledContent("Gaze", value: gaze) }
            if fields.description == nil, fields.cues.isEmpty {
                // The library's exercises come without instructions.
                Button("Add your own notes", systemImage: "square.and.pencil") { editing = true }
                    .accessibilityIdentifier("exercise.addNotes")
            }
        }
    }

    @ViewBuilder private func lines(_ title: String, _ values: [String]) -> some View {
        if !values.isEmpty {
            Section(title) { ForEach(Array(values.enumerated()), id: \.offset) { Text($1) } }
        }
    }

    @ViewBuilder private func fact(_ title: String, _ value: String?) -> some View {
        if let value { LabeledContent(title, value: ExerciseWords.label(value)) }
    }

    @ViewBuilder private func muscles(_ title: String, _ values: [String]) -> some View {
        if !values.isEmpty { LabeledContent(title, value: values.map(ExerciseWords.label).joined(separator: ", ")) }
    }

    private func delete() {
        let id = exercise.localID
        let closes = isOwn
        Task {
            do {
                try await model.deleteExercise(id)
                if closes { dismiss() }  // not before: a failure is said here
            } catch {
                message = error.localizedDescription
            }
        }
    }
}

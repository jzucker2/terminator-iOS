import SwiftData
import SwiftUI
import TerminatorKit

/// The exercises of a workout or a routine in its form: a section each, and the way to add more.
struct WorkoutEntriesEditor: View {
    @Binding var entries: [WorkoutEntryDraft]
    let units: UnitSystem
    var setsMax = WorkoutRules.setsMax
    /// What each exercise was last done with, by the id its entry has: offered while its sets are blank.
    var lastSets: [UUID: LastSets] = [:]
    @State private var picking = false

    var body: some View {
        ForEach($entries) { $entry in
            WorkoutEntrySection(entry: $entry, units: units, setsMax: setsMax, last: lastSets[entry.entry.exerciseID]) {
                menu(for: entry.id)
            }
        }
        Section {
            Button("Add exercises", systemImage: "plus") { picking = true }
                .accessibilityIdentifier("workout.addExercises")
                .sheet(isPresented: $picking) {
                    ExercisePicker { chosen in
                        entries += chosen.map { WorkoutEntryDraft(exercise: $0) }
                    }
                }
        } footer: {
            // The poses' licence asks for the credit wherever they show.
            if let credit = entries.lazy.compactMap(\.entry.attribution).first { Text(ExerciseCredit.linked(credit)) }
        }
    }

    private func menu(for id: UUID) -> some View {
        let index = entries.firstIndex { $0.id == id } ?? 0
        return Menu {
            Button("Move up", systemImage: "arrow.up") { move(id, by: -1) }.disabled(index == 0)
            Button("Move down", systemImage: "arrow.down") { move(id, by: 1) }.disabled(index >= entries.count - 1)
            Button("Remove", systemImage: "trash", role: .destructive) { entries.removeAll { $0.id == id } }
        } label: {
            Image(systemName: "ellipsis.circle").accessibilityLabel("Move or remove")
        }
    }

    private func move(_ id: UUID, by offset: Int) {
        guard let index = entries.firstIndex(where: { $0.id == id }), entries.indices.contains(index + offset) else { return }
        entries.swapAt(index, index + offset)
    }
}

/// An exercise in the form: its sets, a row each, and its note.
private struct WorkoutEntrySection<Actions: View>: View {
    @Binding var entry: WorkoutEntryDraft
    let units: UnitSystem
    let setsMax: Int
    let last: LastSets?
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        Section {
            if !entry.sets.isEmpty {
                // Once filled in, a row doesn't say which number is which.
                HStack {
                    Text("Set").frame(minWidth: 20)
                    ForEach(["Reps", WorkoutRules.weightUnit(units), "Seconds"], id: \.self) {
                        Text($0).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)  // each field says it
            }
            ForEach($entry.sets) { $set in
                let number = (entry.sets.firstIndex { $0.id == set.id } ?? 0) + 1
                HStack {
                    Text("\(number)").foregroundStyle(.secondary).monospacedDigit().frame(minWidth: 20)
                    field("Reps", $set.reps, .numberPad, "workout.reps")
                    field(WorkoutRules.weightUnit(units), $set.weight, .decimalPad, "workout.weight")
                    field("Seconds", $set.seconds, .numberPad, "workout.seconds")
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Set \(number)")
            }
            .onDelete { entry.sets.remove(atOffsets: $0) }
            if let last, entry.isBlank {
                Button { entry.fill(with: last, units: units) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Fill in last time's sets")
                        Text(WorkoutWords.last(last, units)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("workout.fillIn")
            }
            if entry.sets.count < setsMax {
                // Like the last: most sets are.
                Button("Add set", systemImage: "plus") { entry.sets.append(entry.sets.last?.copy() ?? WorkoutSetDraft()) }
                    .accessibilityIdentifier("workout.addSet")
            }
            TextField("Note", text: $entry.note, axis: .vertical).lineLimit(1...4)
        } header: {
            HStack {
                Text(entry.entry.name)
                Spacer()
                actions()
            }
        }
    }

    private func field(_ title: String, _ text: Binding<String>, _ keyboard: UIKeyboardType, _ identifier: String) -> some View {
        TextField(title, text: text)
            .keyboardType(keyboard)
            .multilineTextAlignment(.trailing)
            .accessibilityLabel(title)
            .accessibilityIdentifier(identifier)
    }
}

/// Picks from the library, one or several, in the order they're tapped.
private struct ExercisePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let onPick: ([CachedExercise]) -> Void
    @Query(filter: CachedExercise.visible) private var exercises: [CachedExercise]
    @State private var filter = ExerciseFilter()
    @State private var search = ""
    @State private var chosen: [UUID] = []
    @State private var isReading = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            let found = filter.results(in: exercises, search: search)
            List {
                // Some of the user's own can be here before the library is.
                if !exercises.isEmpty {
                    if isReading {
                        ProgressView("Getting the library…").frame(maxWidth: .infinity)
                    } else if let problem {
                        Text("The library isn't on this phone yet. \(problem)").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section {
                    ForEach(found) { exercise in
                        Button { toggle(exercise.localID) } label: {
                            HStack {
                                ExerciseRow(exercise: exercise)
                                if chosen.contains(exercise.localID) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(chosen.contains(exercise.localID) ? .isSelected : [])
                        .accessibilityIdentifier("picker.row")
                    }
                } footer: {
                    if let credit = found.lazy.compactMap(\.attribution).first { Text(ExerciseCredit.linked(credit)) }
                }
            }
            .overlay {
                if exercises.isEmpty {
                    if let problem {
                        ContentUnavailableView("No exercises yet", systemImage: "dumbbell", description: Text(problem))
                    } else {
                        ProgressView("Getting the library…")
                    }
                } else if found.isEmpty {
                    ContentUnavailableView("Nothing matches", systemImage: "magnifyingglass")
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name")
            .navigationTitle("Exercises")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem { ExerciseFilterMenu(filter: $filter) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(chosen.isEmpty ? "Add" : "Add \(chosen.count)", action: add)
                        .disabled(chosen.isEmpty)
                        .accessibilityIdentifier("picker.add")
                }
            }
            .task { await read() }
        }
    }

    private func toggle(_ id: UUID) {
        if chosen.contains(id) { chosen.removeAll { $0 == id } } else { chosen.append(id) }
    }

    private func add() {
        let byID = Dictionary(exercises.map { ($0.localID, $0) }) { first, _ in first }
        onPick(chosen.compactMap { byID[$0] })
        dismiss()
    }

    /// Only when the library hasn't been read yet: this is to pick from what's cached.
    private func read() async {
        isReading = true
        defer { isReading = false }
        do {
            try await model.readExerciseLibraryIfMissing()
        } catch is CancellationError {
            // Closed.
        } catch {
            problem = error.localizedDescription
        }
    }
}

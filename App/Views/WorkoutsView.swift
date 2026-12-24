import SwiftData
import SwiftUI
import TerminatorKit

/// Every workout logged, latest day first: older ones are read as it scrolls.
struct WorkoutsView: View {
    @Environment(AppModel.self) private var model
    @Query(CachedWorkout.latestFirst) private var workouts: [CachedWorkout]
    @State private var adding = false
    @State private var showsTotals = false
    @State private var isReading = false
    @State private var hasRead = false
    @State private var hasOlder = false
    /// How many reads have ended well: a page can bring only what's cached already, so the rows
    /// don't say that one was read.
    @State private var pagesRead = 0
    @State private var problem: String?

    var body: some View {
        List {
            if let problem, !workouts.isEmpty {
                Text("Showing what's saved on this phone. \(problem)").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(workouts) { workout in
                NavigationLink {
                    WorkoutDetailView(workout: workout)
                } label: {
                    WorkoutRow(workout: workout)
                }
                .accessibilityIdentifier("workouts.row")
            }
            if hasOlder {
                if problem == nil {
                    // Made when it's scrolled to; again after each page, while it still shows.
                    ProgressView().frame(maxWidth: .infinity).task(id: pagesRead) { await readOlder() }
                } else {
                    Button("Read older ones") { Task { await readOlder() } }
                }
            }
        }
        .accessibilityIdentifier("workouts.list")
        .overlay { emptyState }
        .navigationTitle("Workouts")
        .toolbar {
            Button("Totals", systemImage: "chart.bar") { showsTotals = true }
                .accessibilityIdentifier("workouts.totals")
            Button("Add", systemImage: "plus") { adding = true }
                .accessibilityIdentifier("workouts.add")
        }
        .task { if !hasRead { await read(again: false) } }
        .refreshable { await read() }
        // Reset in Settings: they're on the server still.
        .onChange(of: workouts.isEmpty) { if workouts.isEmpty { Task { await read() } } }
        .sheet(isPresented: $adding) { WorkoutFormSheet(workout: nil) }
        .sheet(isPresented: $showsTotals) { WorkoutTotalsView() }
    }

    @ViewBuilder private var emptyState: some View {
        if workouts.isEmpty {
            if isReading {
                ProgressView()
            } else {
                ContentUnavailableView {
                    Label("No workouts yet", systemImage: "dumbbell")
                } description: {
                    Text(problem ?? "Log the exercises you did and their sets, here or from an activity's page.")
                } actions: {
                    if problem == nil {
                        Button("Log a workout") { adding = true }
                    } else {
                        Button("Try again") { Task { await read() } }
                    }
                }
            }
        }
    }

    /// `again`: also what a sync has brought already.
    private func read(again: Bool = true) async {
        isReading = true
        defer { isReading = false }
        await show { try await again ? model.refreshWorkouts() : model.readWorkoutsIfMissing() }
    }

    private func readOlder() async { await show { try await model.loadOlderWorkouts() } }

    private func show(_ read: () async throws -> Bool) async {
        do {
            hasOlder = try await read()
            hasRead = true
            pagesRead += 1
            problem = nil
        } catch is CancellationError {
            // Left the screen, or logged out.
        } catch {
            problem = error.localizedDescription
        }
    }
}

private struct WorkoutRow: View {
    let workout: CachedWorkout

    var body: some View {
        let fields = workout.fields
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(fields.title).lineLimit(2)
                WorkoutStateIcon(workout: workout)
            }
            Text([WorkoutWords.day(fields.doneOn), fields.summary].compactMap(\.self).joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Not sent yet, or refused and waiting to be put right.
struct WorkoutStateIcon: View {
    let workout: CachedWorkout

    var body: some View {
        if workout.refusal != nil {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
                .accessibilityLabel("The server didn't take it")
        } else {
            NotSentIcon(state: workout.syncState)
        }
    }
}

enum WorkoutWords {
    static func day(_ day: DayKey) -> String {
        day.date()?.formatted(.dateTime.weekday().day().month().year()) ?? day.rawValue
    }

    /// "Mon, Dec 21, 2026: 5 × 60 kg, 5 × 62.5 kg"
    static func last(_ last: LastSets, _ units: UnitSystem) -> String {
        day(last.day) + ": " + last.sets.map { WorkoutRules.text($0, units) }.joined(separator: ", ")
    }
}

/// The exercises done with their sets, and the credit of any poses among them.
struct WorkoutEntriesList: View {
    let entries: [WorkoutEntry]
    let units: UnitSystem

    var body: some View {
        ForEach(entries) { entry in
            VStack(alignment: .leading, spacing: 4) {
                Label {
                    Text(entry.name).fontWeight(.medium)
                } icon: {
                    ServerIconImage(ExerciseWords.icon(of: entry.kind))
                }
                if !entry.sets.isEmpty {
                    Text(entry.sets.map { WorkoutRules.text($0, units) }.joined(separator: ", "))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                if let note = entry.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                if entry.exerciseDeleted {
                    Text("No longer in your exercises").font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("workout.entry")
        }
        // The poses' licence asks for the credit wherever they show.
        if let credit = entries.lazy.compactMap(\.attribution).first {
            Text(ExerciseCredit.linked(credit)).font(.footnote).foregroundStyle(.secondary)
        }
    }
}

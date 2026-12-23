import Charts
import SwiftData
import SwiftUI
import TerminatorKit

/// What the workouts logged add up to, by period, muscle and exercise. Read from the server as
/// it shows, so it's online only.
struct WorkoutTotalsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [CachedProfile]
    @State private var choice = Choice()
    @State private var measure = WorkoutMeasure.volume
    @State private var totals: WorkoutTotalsDTO?
    @State private var error: String?

    /// What a read depends on: a new one starts when any changes.
    private struct Choice: Equatable {
        var period = ActivityTotalsDTO.Period.week
        var dates = ActivityFilter.DateRange.last12Months
        var muscle: String?
    }

    private var units: UnitSystem { profiles.first?.unitSystem ?? .metric }

    var body: some View {
        NavigationStack {
            List {
                choices
                if let totals {
                    if totals.buckets.isEmpty { nothing } else { content(totals) }
                } else if let error {
                    ContentUnavailableView("Can't show the totals", systemImage: "wifi.slash", description: Text(error))
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Workout totals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .refreshable { await load(choice) }
            .task(id: choice) { await load(choice) }
        }
    }

    private var choices: some View {
        Section {
            Picker("Period", selection: $choice.period) {
                Text("Weeks").tag(ActivityTotalsDTO.Period.week)
                Text("Months").tag(ActivityTotalsDTO.Period.month)
                Text("Years").tag(ActivityTotalsDTO.Period.year)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("workoutTotals.period")
            Picker("Show", selection: $measure) { ForEach(WorkoutMeasure.allCases) { Text($0.rawValue).tag($0) } }
            Picker("Dates", selection: $choice.dates) {
                ForEach(ActivityFilter.DateRange.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Muscle", selection: $choice.muscle) {
                Text("All").tag(String?.none)
                ForEach(ExerciseWords.muscles, id: \.self) { Text(ExerciseWords.label($0)).tag(Optional($0)) }
            }
            .accessibilityIdentifier("workoutTotals.muscle")
        } footer: {
            if measure == .volume { Text("Volume is reps by weight: sets without a weight add nothing.") }
        }
    }

    private var nothing: some View {
        let isNarrowed = choice.dates != .all || choice.muscle != nil
        return ContentUnavailableView {
            Label("Nothing to add up", systemImage: "dumbbell")
        } description: {
            Text(isNarrowed ? "No workouts match these dates and muscle." : "Log a workout and it counts here.")
        } actions: {
            if isNarrowed { Button("Show all") { (choice.dates, choice.muscle) = (.all, nil) } }
        }
    }

    @ViewBuilder private func content(_ totals: WorkoutTotalsDTO) -> some View {
        Section {
            chart(totals)
                .frame(height: 220)
                .accessibilityIdentifier("workoutTotals.chart")
        } header: {
            Text(WorkoutMeasure.summary(totals.total, units)).textCase(nil)
        }
        if !totals.muscles.isEmpty {
            Section {
                ForEach(totals.muscles) { row in
                    LabeledContent {
                        // It has no workouts of its own: its sets say how often.
                        Text((measure == .workouts ? .sets : measure).text(row.sums, units))
                    } label: {
                        Text(ExerciseWords.label(row.muscle))
                        if row.helpedSets > 0 { Text("Helped in \(row.helpedSets) \(row.helpedSets == 1 ? "set" : "sets")") }
                    }
                }
            } header: {
                Text("By muscle")
            } footer: {
                Text(
                    "An exercise counts in full for each muscle it works most, so these add up to more than the total. "
                        + "“Helped” is sets where it only helps."
                )
            }
        }
        exercises(totals.exercises)
        Section(totals.period == .week ? "By week" : totals.period == .month ? "By month" : "By year") {
            ForEach(totals.everyBucket().reversed(), id: \.start) { row in
                LabeledContent(ActivityTotalsView.periodTitle(row.start, period: totals.period), value: measure.text(row.sums, units))
            }
        }
    }

    private func exercises(_ rows: [WorkoutTotalsDTO.Exercise]) -> some View {
        Section {
            ForEach(rows) { row in
                if row.exerciseDeleted {
                    exercise(row)
                } else {
                    NavigationLink { ExerciseByServerID(id: row.exerciseID) } label: { exercise(row) }
                        .accessibilityIdentifier("workoutTotals.exercise")
                }
            }
        } header: {
            Text("By exercise")
        } footer: {
            // The poses' licence asks for the credit wherever they show.
            if let credit = rows.lazy.compactMap(\.attribution).first { Text(ExerciseCredit.linked(credit)) }
        }
    }

    private func exercise(_ row: WorkoutTotalsDTO.Exercise) -> some View {
        LabeledContent {
            Text(measure.text(row.sums, units))
        } label: {
            Text(row.name)
            if row.exerciseDeleted { Text("No longer in your exercises") }
        }
    }

    private func chart(_ totals: WorkoutTotalsDTO) -> some View {
        // The server's weeks, not the locale's: each bar in the week its rows below say.
        let calendar = totals.calendar()
        return Chart(totals.everyBucket(), id: \.start) { bucket in
            BarMark(
                x: .value(
                    "Period", bucket.start.date(calendar: calendar) ?? .distantPast,
                    unit: ActivityTotalsView.unit(totals.period), calendar: calendar
                ),
                y: .value(measure.rawValue, measure.amount(bucket.sums, units))
            )
        }
        .environment(\.calendar, calendar)
        .chartYAxisLabel(measure.axisLabel(units))
    }

    private func load(_ choice: Choice) async {
        var calendar = Calendar.current
        // Its days are where the account is.
        if let zone = model.workoutTimeZone(profiles.first).flatMap(TimeZone.init(identifier:)) { calendar.timeZone = zone }
        let first = choice.dates.after(calendar: calendar).map { DayKey(date: $0, calendar: calendar) }
        do {
            let answer = try await model.workoutTotals(period: choice.period, first: first, muscle: choice.muscle)
            guard choice == self.choice else { return }  // another read is on its way
            totals = answer
            error = nil
        } catch is CancellationError {
            // Closed, or another choice.
        } catch {
            guard choice == self.choice, !Task.isCancelled else { return }
            self.error = error.localizedDescription
            totals = nil
        }
    }
}

/// An exercise's page, from the server's id for it.
private struct ExerciseByServerID: View {
    @Environment(AppModel.self) private var model
    @Query private var found: [CachedExercise]
    @State private var hasRead = false

    init(id: UUID) {
        let target: UUID? = id
        _found = Query(filter: #Predicate { $0.remoteID == target })
    }

    var body: some View {
        if let exercise = found.first {
            ExerciseDetailView(exercise: exercise)
        } else if hasRead {
            ContentUnavailableView(
                "Not on this phone yet", systemImage: "dumbbell", description: Text("Open Exercises to read them again.")
            )
        } else {
            ProgressView().task {
                try? await model.readExerciseLibraryIfMissing()
                hasRead = true
            }
        }
    }
}

import Foundation

// `/workouts/totals` and `/exercises/{id}/progress`, worked out as the server does (its
// services/workout_progress.py).
extension FakeTerminatorServer {
    func routeWorkoutTotals(url: URL, state: State) throws -> (Int, Data?) {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        guard let period = value("period").flatMap(ActivityTotalsDTO.Period.init(rawValue:)) else { return (422, nil) }
        let muscle = value("muscle")
        if let muscle, !ExerciseWords.muscles.contains(muscle) { return (422, nil) }
        let known = Dictionary(state.exercises.all.map { ($0.id, $0.fields) }) { first, _ in first }
        let done = state.workouts
            .filter { workout in value("first").map { workout.fields.doneOn.rawValue >= $0 } ?? true }
            .flatMap { workout in
                named(workout, state: state).fields.entries.map { Done(workout: workout.id, day: workout.fields.doneOn, entry: $0) }
            }
            .filter { done in muscle.map { known[done.entry.exerciseID]?.muscles.contains($0) == true } ?? true }

        let weekStart = state.user.weekStart
        var answer = WorkoutTotalsDTO(
            period: period, weekStart: weekStart, buckets: [], total: sums(of: done), muscles: [], exercises: []
        )
        let calendar = answer.calendar()
        answer.buckets = Dictionary(grouping: done) { start(of: $0.day, period: period, calendar: calendar) }
            .map { WorkoutTotalsDTO.Bucket(start: $0.key, sums: sums(of: $0.value)) }
            .sorted { $0.start < $1.start }
        answer.exercises = Dictionary(grouping: done, by: \.entry.exerciseID).values
            .map { WorkoutTotalsDTO.Exercise($0[0].entry, sums: sums(of: $0)) }
            .sorted { ($1.sums.volumeKg, $1.sums.sets, $0.name) < ($0.sums.volumeKg, $0.sums.sets, $1.name) }
        answer.muscles = muscles(of: answer.exercises, known: known).filter { muscle == nil || $0.muscle == muscle }
        return (200, try encoder.encode(answer))
    }

    private struct Done {
        var workout: UUID
        var day: DayKey
        var entry: WorkoutEntry
    }

    private func sums(of done: [Done]) -> WorkoutTotalsDTO.Sums {
        let sets = done.flatMap(\.entry.sets)
        return WorkoutTotalsDTO.Sums(
            workouts: Set(done.map(\.workout)).count, sets: sets.count, reps: sets.reduce(0) { $0 + ($1.reps ?? 0) },
            volumeKg: sets.reduce(0) { $0 + Double($1.reps ?? 0) * ($1.weightKg ?? 0) },
            durationSeconds: sets.reduce(0) { $0 + ($1.durationSeconds ?? 0) }
        )
    }

    private func start(of day: DayKey, period: ActivityTotalsDTO.Period, calendar: Calendar) -> DayKey {
        let unit: Calendar.Component = switch period {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
        return day.date(calendar: calendar).flatMap { calendar.dateInterval(of: unit, for: $0) }
            .map { DayKey(date: $0.start, calendar: calendar) } ?? day
    }

    private func muscles(
        of exercises: [WorkoutTotalsDTO.Exercise], known: [UUID: ExerciseFields]
    ) -> [WorkoutTotalsDTO.Muscle] {
        var found: [String: WorkoutTotalsDTO.Muscle] = [:]
        for exercise in exercises where exercise.sums.sets > 0 {
            for muscle in known[exercise.exerciseID]?.muscles ?? [] {
                var row = found[muscle] ?? .init(muscle: muscle)
                row.sums.sets += exercise.sums.sets
                row.sums.reps += exercise.sums.reps
                row.sums.volumeKg += exercise.sums.volumeKg
                row.sums.durationSeconds += exercise.sums.durationSeconds
                found[muscle] = row
            }
            for muscle in known[exercise.exerciseID]?.secondaryMuscles ?? [] {
                found[muscle, default: .init(muscle: muscle)].helpedSets += exercise.sums.sets
            }
        }
        return found.values.sorted {
            ($1.sums.volumeKg, $1.sums.sets, $1.helpedSets, $0.muscle) < ($0.sums.volumeKg, $0.sums.sets, $0.helpedSets, $1.muscle)
        }
    }

    // MARK: One exercise

    func routeExerciseProgress(_ id: UUID, state: State) throws -> (Int, Data?) {
        guard state.exercises.all.contains(where: { $0.id == id }) else {
            return (404, try encoder.encode(["detail": "Exercise not found"]))
        }
        let sets = state.workouts
            .sorted { ($0.fields.doneOn, $0.createdAt) < ($1.fields.doneOn, $1.createdAt) }
            .flatMap { workout in
                workout.fields.entries.filter { $0.exerciseID == id }.flatMap(\.sets).map { best(of: $0, in: workout) }
            }
        /// The first of those with the highest `value`, then the highest `then`.
        func most(_ value: (ExerciseProgressDTO.Best) -> Double?, then: (ExerciseProgressDTO.Best) -> Double) -> ExerciseProgressDTO.Best? {
            var found: ExerciseProgressDTO.Best?
            for set in sets where value(set) ?? 0 > 0 {
                if let best = found, (value(best) ?? 0, then(best)) >= (value(set) ?? 0, then(set)) { continue }
                found = set
            }
            return found
        }
        let weight = { (set: ExerciseProgressDTO.Best) in set.weightKg ?? 0 }
        let days = Dictionary(grouping: sets, by: \.doneOn).map { day, sets in
            ExerciseProgressDTO.Day(
                doneOn: day, sets: sets.count, reps: sets.reduce(0) { $0 + ($1.reps ?? 0) },
                volumeKg: sets.reduce(0) { $0 + Double($1.reps ?? 0) * weight($1) },
                durationSeconds: sets.reduce(0) { $0 + ($1.durationSeconds ?? 0) },
                heaviestKg: sets.compactMap(\.weightKg).filter { $0 > 0 }.max(), mostReps: sets.compactMap(\.reps).max(),
                longestSeconds: sets.compactMap(\.durationSeconds).max(), oneRepMaxKg: sets.compactMap(\.oneRepMaxKg).max()
            )
        }
        return (200, try encoder.encode(ExerciseProgressDTO(
            exerciseID: id,
            heaviest: most({ $0.weightKg }, then: { Double($0.reps ?? 0) }), oneRepMax: most({ $0.oneRepMaxKg }, then: weight),
            mostReps: most({ $0.reps.map(Double.init) }, then: weight),
            longest: most({ $0.durationSeconds.map(Double.init) }, then: weight),
            days: days.sorted { $0.doneOn < $1.doneOn }
        )))
    }

    private func best(of set: WorkoutSet, in workout: WorkoutDTO) -> ExerciseProgressDTO.Best {
        var estimate: Double?
        if let reps = set.reps, let kg = set.weightKg, kg > 0, (1...12).contains(reps) {
            estimate = reps == 1 ? kg : ((kg * (1 + Double(reps) / 30)) * 10_000).rounded() / 10_000
        }
        return ExerciseProgressDTO.Best(
            doneOn: workout.fields.doneOn, workoutID: workout.id, reps: set.reps, weightKg: set.weightKg,
            durationSeconds: set.durationSeconds, oneRepMaxKg: estimate
        )
    }
}

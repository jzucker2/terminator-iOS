import Foundation

// `/workouts`, as the server answers it (its routes/workouts.py and services/workouts.py).
extension FakeTerminatorServer {
    func routeWorkouts(method: String, parts: [String], url: URL, body: Data?, state: inout State) throws -> (Int, Data?) {
        if parts.count == 1 {
            switch method {
            case "GET":
                let page = try listWorkouts(url: url, state: state)
                state.afterWorkoutsPage?(&state)
                return page
            case "POST": return try addWorkout(body: body, state: &state)
            default: return (405, nil)
            }
        }
        if method == "GET", parts[1] == "totals" { return try routeWorkoutTotals(url: url, state: state) }
        guard let index = state.workouts.firstIndex(where: { $0.id == UUID(uuidString: parts[1]) }) else {
            return (404, try encoder.encode(["detail": "Workout not found"]))
        }
        switch method {
        case "GET":
            return (200, try encoder.encode(named(state.workouts[index], state: state)))
        case "PATCH":
            return try changeWorkout(at: index, body: body, state: &state)
        case "DELETE":
            state.workouts.remove(at: index)
            return (204, nil)
        default:
            return (405, nil)
        }
    }

    private func listWorkouts(url: URL, state: State) throws -> (Int, Data?) {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        let limit = value("limit").flatMap(Int.init) ?? 50
        guard (1...100).contains(limit) else { return (422, nil) }
        let activity = value("activity_id").flatMap(UUID.init(uuidString:))
        let found = state.workouts
            .filter { workout in
                (value("last").map { workout.fields.doneOn.rawValue <= $0 } ?? true)
                    && (activity == nil || workout.fields.activityID == activity)
            }
            .sorted { $0.listKey > $1.listKey }
        guard let (page, next) = Self.page(of: found, limit: limit, after: value("cursor"), key: \.listKey, isBefore: >) else {
            return (422, try encoder.encode(["detail": "Not a cursor this server gave"]))
        }
        return (200, try encoder.encode(
            WorkoutListDTO(total: found.count, items: page.map { named($0, state: state) }, nextCursor: next)
        ))
    }

    /// With a `client_id` sent before, the one stored then (`200`).
    private func addWorkout(body: Data?, state: inout State) throws -> (Int, Data?) {
        let sent = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any] ?? [:]
        let clientID = sent["client_id"] as? String
        if let clientID, let stored = state.workouts.first(where: { $0.clientID == clientID }) {
            return (200, try encoder.encode(named(stored, state: state)))
        }
        var blank = WorkoutFields(doneOn: DayKey(date: .now))
        if let routineID = sent["routine_id"] as? String {
            if sent.keys.contains("entries") {
                return (422, try encoder.encode(["detail": "Give entries (even none) or a routine_id, not both."]))
            }
            guard let routine = routine(UUID(uuidString: routineID), state: state) else {
                return (422, try encoder.encode(["detail": "That isn't one of your routines."]))
            }
            (blank.name, blank.entries) = (routine.fields.name, routine.fields.entries)
        }
        return try stored(sent, over: blank, at: nil, state: &state) { fields, state in
            let made = WorkoutDTO(id: UUID(), fields: fields, createdAt: .now, clientID: clientID)
            state.workouts.append(made)
            return (201, made)
        }
    }

    private func changeWorkout(at index: Int, body: Data?, state: inout State) throws -> (Int, Data?) {
        let sent = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any] ?? [:]
        return try stored(sent, over: state.workouts[index].fields, at: index, state: &state) { fields, state in
            state.workouts[index].fields = fields
            return (200, state.workouts[index])
        }
    }

    /// Checks what was sent over what was there, then keeps it with `store`.
    private func stored(
        _ sent: [String: Any], over old: WorkoutFields, at index: Int?, state: inout State,
        store: (WorkoutFields, inout State) -> (Int, WorkoutDTO)
    ) throws -> (Int, Data?) {
        var fields = try read(sent, over: old)
        func refuse(_ why: String) throws -> (Int, Data?) { (422, try encoder.encode(["detail": why])) }
        if let activityID = fields.activityID, activityID != old.activityID {
            guard state.activities.contains(where: { $0.id == activityID }) else {
                return try refuse("That isn't one of your activities.")
            }
            if state.workouts.contains(where: { $0.fields.activityID == activityID }) {
                return try refuse("That activity has a workout already: change that one.")
            }
        }
        if let unknown = name(&fields.entries, state: state) { return try refuse(unknown) }
        do {
            fields = try WorkoutRules.validated(fields, today: WorkoutRules.day(timeZone: state.user.timeZone ?? state.serverTimeZone))
        } catch {
            return try refuse(error.message)
        }
        let (status, item) = store(fields, &state)
        return (status, try encoder.encode(named(item, state: state)))
    }

    private func read(_ sent: [String: Any], over old: WorkoutFields) throws -> WorkoutFields {
        var fields = old
        if sent.keys.contains("name") { fields.name = sent["name"] as? String }
        if sent.keys.contains("note") { fields.note = sent["note"] as? String }
        if let day = (sent["done_on"] as? String).flatMap(DayKey.init(rawValue:)) { fields.doneOn = day }
        if sent.keys.contains("activity_id") { fields.activityID = (sent["activity_id"] as? String).flatMap(UUID.init(uuidString:)) }
        if let entries = sent["entries"] as? [[String: Any]] {
            fields.entries = try read(entries: entries, knowing: old.entries)
        }
        return fields
    }

    /// Entries as they're sent, each named as it was in `before`: blank for one new there.
    func read(entries: [[String: Any]], knowing before: [WorkoutEntry]) throws -> [WorkoutEntry] {
        try entries.map { entry in
            let id = (entry["exercise_id"] as? String).flatMap(UUID.init(uuidString:)) ?? UUID()
            let sets = try decoder.decode([WorkoutSet].self, from: JSONSerialization.data(withJSONObject: entry["sets"] ?? []))
            let was = before.first { $0.exerciseID == id }
            return WorkoutEntry(exerciseID: id, name: was?.name ?? "", kind: was?.kind ?? "", sets: sets, note: entry["note"] as? String)
        }
    }

    /// Names each as its exercise is now, or says which there isn't.
    func name(_ entries: inout [WorkoutEntry], state: State) -> String? {
        for index in entries.indices {
            let entry = entries[index]
            if let known = state.exercises.all.first(where: { $0.id == entry.exerciseID }) {
                (entries[index].name, entries[index].kind) = (known.fields.name, known.kind)
            } else if entry.name.isEmpty {
                return "There's no exercise with the id \(entry.exerciseID.uuidString.lowercased())."
            }
        }
        return nil
    }

    /// With its exercises as they are now; one deleted since keeps its name.
    func named(_ workout: WorkoutDTO, state: State) -> WorkoutDTO {
        var shown = workout
        shown.fields.entries = named(workout.fields.entries, state: state)
        return shown
    }

    func named(_ entries: [WorkoutEntry], state: State) -> [WorkoutEntry] {
        let known = Dictionary(state.exercises.all.map { ($0.id, $0) }) { first, _ in first }
        return entries.map { entry in
            var shown = entry
            let exercise = known[entry.exerciseID]
            shown.name = exercise?.fields.name ?? entry.name
            shown.attribution = exercise?.attribution
            shown.exerciseDeleted = exercise == nil
            return shown
        }
    }

    /// Made up: leg days, the squats a little heavier each week, the latest two days ago.
    static let sampleWorkouts: [WorkoutDTO] = {
        func entry(_ name: String, _ sets: [WorkoutSet], note: String? = nil) -> WorkoutEntry? {
            sampleExercises.first { $0.fields.name == name }.map {
                WorkoutEntry(exerciseID: $0.id, name: name, kind: $0.kind, sets: sets, note: note)
            }
        }
        return [0, 2.5, 2.5, 7.5, 10].enumerated().map { weeksAgo, less in
            let day = Date.now.addingTimeInterval(-(Double(weeksAgo) * 7 + 2) * 86400)
            let entries = [
                entry("Barbell Squat", [(5, 60), (5, 62.5), (3, 65)].map { WorkoutSet(reps: $0.0, weightKg: $0.1 - less) }),
                entry("Push-Up", [WorkoutSet(reps: 12 - weeksAgo), WorkoutSet(reps: 10)]),
                entry("Plank", [WorkoutSet(durationSeconds: 60), WorkoutSet(durationSeconds: 45)], note: "Hips up")
            ].compactMap(\.self)
            return WorkoutDTO(
                id: UUID(), fields: WorkoutFields(name: "Leg day", doneOn: DayKey(date: day), entries: entries), createdAt: day
            )
        }
    }()
}

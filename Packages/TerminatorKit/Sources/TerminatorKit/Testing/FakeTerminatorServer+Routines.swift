import Foundation

/// What was sent to add or change an exercise, a workout or a routine.
public struct TrainingSent: Sendable {
    /// "POST workouts", without the id.
    public var route: String
    public var body: Data
}

// `/routines`, as the server answers it (its routes/routines.py and services/routines.py).
extension FakeTerminatorServer {
    /// Exercises, workouts and routines.
    func routeTraining(method: String, parts: [String], url: URL, body: Data?, state: inout State) throws -> (Int, Data?) {
        if let body { state.trainingSent.append(TrainingSent(route: "\(method) \(parts[0])", body: body)) }
        return switch parts[0] {
        case "exercises": try routeExercises(method: method, parts: parts, url: url, body: body, state: &state)
        case "workouts": try routeWorkouts(method: method, parts: parts, url: url, body: body, state: &state)
        default: try routeRoutines(method: method, parts: parts, url: url, body: body, state: &state)
        }
    }

    private func routeRoutines(method: String, parts: [String], url: URL, body: Data?, state: inout State) throws -> (Int, Data?) {
        if parts.count == 1 {
            switch method {
            case "GET":
                return (200, try encoder.encode(RoutineListDTO(items: listedRoutines(state))))
            case "POST": return try addRoutine(body: body, state: &state)
            default: return (405, nil)
            }
        }
        let id = UUID(uuidString: parts[1])
        if let builtIn = Self.sampleRoutines.first(where: { $0.id == id }) {
            return method == "GET" ? (200, try encoder.encode(builtIn)) : try refuse(RoutineRules.builtIn.message)
        }
        guard let index = state.routines.firstIndex(where: { $0.id == id }) else {
            return (404, try encoder.encode(["detail": "Routine not found"]))
        }
        switch method {
        case "GET":
            return (200, try encoder.encode(named(state.routines[index], state: state)))
        case "PATCH":
            let old = state.routines[index].fields
            return try stored(try sent(body), over: old, knowing: old.entries, state: &state) { fields, state in
                state.routines[index].fields = fields
                return (200, state.routines[index])
            }
        case "DELETE":
            state.routines.remove(at: index)
            // It's taken off its workouts.
            state.rotationRules.routines = state.rotationRules.routines?.filter { $0.value != id }
            showLinks(state: &state)
            return (204, nil)
        default:
            return (405, nil)
        }
    }

    func listedRoutines(_ state: State) -> [RoutineDTO] {
        let own = state.routines.sorted { $0.fields.name.lowercased() < $1.fields.name.lowercased() }
        return (own + Self.sampleRoutines).map { named($0, state: state) }
    }

    private func refuse(_ why: String) throws -> (Int, Data?) { (422, try encoder.encode(["detail": why])) }

    private func sent(_ body: Data?) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any] ?? [:]
    }

    /// With a `client_id` sent before, the one stored then (`200`).
    private func addRoutine(body: Data?, state: inout State) throws -> (Int, Data?) {
        let sent = try sent(body)
        let clientID = sent["client_id"] as? String
        if let clientID, let stored = state.routines.first(where: { $0.clientID == clientID }) {
            return (200, try encoder.encode(named(stored, state: state)))
        }
        if state.routines.count >= RoutineRules.maxPerUser { return try refuse(RoutineRules.tooMany.message) }
        var blank = RoutineFields(name: "")
        if let workoutID = sent["workout_id"] as? String {
            if sent.keys.contains("entries") { return try refuse("Give entries (even none) or a workout_id, not both.") }
            guard let workout = state.workouts.first(where: { $0.id == UUID(uuidString: workoutID) }) else {
                return try refuse("That isn't one of your workouts.")
            }
            blank.entries = workout.fields.entries
        }
        return try stored(sent, over: blank, knowing: blank.entries, state: &state) { fields, state in
            let made = RoutineDTO(id: UUID(), fields: fields, clientID: clientID)
            state.routines.append(made)
            return (201, made)
        }
    }

    private func stored(
        _ sent: [String: Any], over old: RoutineFields, knowing before: [WorkoutEntry], state: inout State,
        store: (RoutineFields, inout State) -> (Int, RoutineDTO)
    ) throws -> (Int, Data?) {
        var fields = old
        if let name = sent["name"] as? String { fields.name = name }
        if sent.keys.contains("note") { fields.note = sent["note"] as? String }
        if let entries = sent["entries"] as? [[String: Any]] { fields.entries = try read(entries: entries, knowing: before) }
        if let unknown = name(&fields.entries, state: state) { return try refuse(unknown) }
        do {
            fields = try RoutineRules.validated(fields)
        } catch {
            return try refuse(error.message)
        }
        let (status, item) = store(fields, &state)
        return (status, try encoder.encode(named(item, state: state)))
    }

    private func named(_ routine: RoutineDTO, state: State) -> RoutineDTO {
        var shown = routine
        shown.fields.entries = named(routine.fields.entries, state: state)
        return shown
    }

    /// Any routine there is, the user's or built in.
    func routine(_ id: UUID?, state: State) -> RoutineDTO? {
        (state.routines + Self.sampleRoutines).first { $0.id == id }
    }

    /// Puts the rotation's routines on Home's days, as the server works them out.
    func showLinks(state: inout State) {
        guard var rotation = state.home.rotation else { return }
        let rules = state.rotationRules
        func links(of workouts: [String]) -> [RotationRoutineDTO] {
            workouts.compactMap { workout in
                routine(rules.routine(for: workout), state: state).map {
                    RotationRoutineDTO(workout: workout, routineID: $0.id, name: $0.fields.name)
                }
            }
        }
        rotation.yesterday.routines = links(of: rotation.yesterday.workouts)
        rotation.today.routines = links(of: rotation.today.workouts)
        rotation.tomorrow.routines = links(of: rotation.tomorrow.workouts)
        state.home.rotation = rotation
    }

    /// Built in, in the shapes the server's are: sets and reps, or a time, and no weights.
    static let sampleRoutines: [RoutineDTO] = {
        func id(_ number: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-5000-9000-%012d", number)) ?? UUID() }
        func entry(_ number: Int, _ name: String, _ sets: Int, of set: WorkoutSet, note: String? = nil) -> WorkoutEntry? {
            sampleExercises.first { $0.fields.name == name }.map {
                WorkoutEntry(
                    id: id(100 + number), exerciseID: $0.id, name: name, kind: $0.kind, attribution: $0.attribution,
                    sets: Array(repeating: set, count: sets), note: note
                )
            }
        }
        func routine(_ number: Int, _ name: String, _ note: String, _ entries: [WorkoutEntry?]) -> RoutineDTO {
            RoutineDTO(
                id: id(number), fields: RoutineFields(name: name, note: note, entries: entries.compactMap(\.self)),
                source: RoutineDTO.library
            )
        }
        return [
            routine(1, "Push day", "Chest, shoulders and triceps.", [
                entry(1, "Push-Up", 3, of: WorkoutSet(reps: 12)), entry(2, "Plank", 2, of: WorkoutSet(durationSeconds: 45))
            ]),
            routine(2, "Leg day", "Squats first, while you're fresh.", [
                entry(3, "Barbell Squat", 3, of: WorkoutSet(reps: 8)),
                entry(4, "Calf Stretch", 2, of: WorkoutSet(durationSeconds: 30), note: "Each side")
            ]),
            routine(3, "Evening wind-down", "Slow, with long breaths.", [
                entry(5, "Tree Pose", 2, of: WorkoutSet(durationSeconds: 30), note: "Once each side"),
                entry(6, "Corpse Pose", 1, of: WorkoutSet(durationSeconds: 300))
            ])
        ]
    }()
}

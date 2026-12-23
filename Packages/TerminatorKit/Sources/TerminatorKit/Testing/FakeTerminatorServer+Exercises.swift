import Foundation

/// The fake server's exercises and yoga poses: a small library, and what the user added or
/// changed, by the id each is known by (their version of a library one under its id).
public struct FakeExercises: Sendable {
    public var library: [ExerciseDTO] = FakeTerminatorServer.sampleExercises
    public var theirs: [UUID: ExerciseDTO] = [:]
    public var limitPerUser = ExerciseRules.maxPerUser
    /// Run after each page of a list is answered: what's changed on the web before the next.
    public var afterPage: (@Sendable (inout FakeExercises) -> Void)?

    /// As the user sees them, by name.
    public var all: [ExerciseDTO] {
        (library.map { theirs[$0.id] ?? $0 } + theirs.values.filter { $0.source == ExerciseWords.own })
            .sorted { $0.listKey < $1.listKey }
    }
}

// `/exercises`, as the server answers it (its routes/exercises.py and services/exercises.py).
extension FakeTerminatorServer {
    func routeExercises(method: String, parts: [String], url: URL, body: Data?, state: inout State) throws -> (Int, Data?) {
        if parts.count == 1 {
            switch method {
            case "GET": return try listExercises(url: url, state: &state)
            case "POST": return try addExercise(body: body, state: &state)
            default: return (405, nil)
            }
        }
        guard let id = UUID(uuidString: parts[1]), let item = state.exercises.all.first(where: { $0.id == id }) else {
            return (404, try encoder.encode(["detail": "Exercise not found"]))
        }
        switch method {
        case "GET" where parts.last == "progress":
            return try routeExerciseProgress(id, state: state)
        case "GET":
            return (200, try encoder.encode(item))
        case "PATCH":
            return try changeExercise(item, body: body, state: &state)
        case "DELETE":
            state.exercises.theirs[id] = nil
            return (204, nil)
        default:
            return (405, nil)
        }
    }

    private func listExercises(url: URL, state: inout State) throws -> (Int, Data?) {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        let limit = value("limit").flatMap(Int.init) ?? 50
        guard (1...500).contains(limit) else { return (422, nil) }
        let found = state.exercises.all.filter { value("source") == nil || $0.source == value("source") }
        guard let (page, next) = Self.page(of: found, limit: limit, after: value("cursor"), key: \.listKey, isBefore: <) else {
            return (422, try encoder.encode(["detail": "Not a cursor this server gave"]))
        }
        state.exercises.afterPage?(&state.exercises)
        return (200, try encoder.encode(ExerciseListDTO(total: found.count, items: page, nextCursor: next)))
    }

    /// With a `client_id` sent before, the one stored then (`200`).
    private func addExercise(body: Data?, state: inout State) throws -> (Int, Data?) {
        let sent = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any] ?? [:]
        let clientID = sent["client_id"] as? String
        if let clientID, let stored = state.exercises.theirs.values.first(where: { $0.clientID == clientID }) {
            return (200, try encoder.encode(stored))
        }
        let kind = sent["kind"] as? String ?? ExerciseWords.exercise
        return try answer(state: state, isNew: true) {
            let fields = try ExerciseRules.validated(try decoder.decode(ExerciseFields.self, from: body ?? Data()), kind: kind)
            let made = ExerciseDTO(id: UUID(), kind: kind, source: ExerciseWords.own, fields: fields, clientID: clientID)
            state.exercises.theirs[made.id] = made
            return (201, made)
        }
    }

    /// The fields given, over what's there: the library's become the user's version, unless
    /// that's as it came.
    private func changeExercise(_ item: ExerciseDTO, body: Data?, state: inout State) throws -> (Int, Data?) {
        let isNew = state.exercises.theirs[item.id] == nil
        return try answer(state: state, isNew: isNew) {
            let current = try JSONSerialization.jsonObject(with: encoder.encode(item.fields)) as? [String: Any] ?? [:]
            let sent = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any] ?? [:]
            let merged = try JSONSerialization.data(withJSONObject: current.merging(sent) { $1 })
            var changed = item
            changed.fields = try ExerciseRules.validated(try decoder.decode(ExerciseFields.self, from: merged), kind: item.kind)
            if isNew {
                if changed.fields == item.fields { return (200, item) }
                changed.source = ExerciseWords.customized
            }
            state.exercises.theirs[item.id] = changed
            return (200, changed)
        }
    }

    private func answer(state: State, isNew: Bool, _ change: () throws -> (Int, ExerciseDTO)) throws -> (Int, Data?) {
        if isNew, state.exercises.theirs.count >= state.exercises.limitPerUser {
            return (422, try encoder.encode(["detail": ExerciseRules.Problem.tooMany.message]))
        }
        do {
            let (status, item) = try change()
            return (status, try encoder.encode(item))
        } catch let problem as ExerciseRules.Problem {
            return (422, try encoder.encode(["detail": problem.message]))
        }
    }

    /// Made up, in the shapes the server sends: exercises have no instructions, and poses have
    /// them with the credit their licence asks for.
    static let sampleExercises: [ExerciseDTO] = {
        func id(_ number: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-5000-8000-%012d", number)) ?? UUID() }
        func exercise(_ number: Int, _ name: String, _ change: (inout ExerciseFields) -> Void) -> ExerciseDTO {
            var fields = ExerciseFields(name: name)
            fields.category = "strength"
            fields.level = "beginner"
            change(&fields)
            return ExerciseDTO(id: id(number), kind: ExerciseWords.exercise, source: ExerciseWords.library, fields: fields)
        }
        func pose(_ number: Int, _ name: String, _ sanskrit: String, _ change: (inout ExerciseFields) -> Void) -> ExerciseDTO {
            var fields = ExerciseFields(name: name)
            fields.sanskrit = sanskrit
            fields.category = "standing"
            fields.level = "beginner"
            change(&fields)
            return ExerciseDTO(
                id: id(number), kind: ExerciseWords.pose, source: ExerciseWords.library, fields: fields,
                attribution: "Pose data from Open Yoga Poses (https://github.com/syntithenai/open-yoga-poses), CC BY-SA 4.0, changed"
            )
        }
        return [
            exercise(1, "Barbell Squat") {
                ($0.equipment, $0.mechanic, $0.force) = ("barbell", "compound", "push")
                ($0.muscles, $0.secondaryMuscles) = (["quadriceps"], ["glutes", "hamstrings", "lower_back"])
            },
            exercise(2, "Push-Up") {
                ($0.equipment, $0.mechanic, $0.force) = ("body_weight", "compound", "push")
                ($0.muscles, $0.secondaryMuscles) = (["chest"], ["shoulders", "triceps"])
                $0.altNames = ["Press-Up"]
            },
            exercise(3, "Dumbbell Curl") {
                ($0.equipment, $0.mechanic, $0.force, $0.muscles) = ("dumbbell", "isolation", "pull", ["biceps"])
            },
            exercise(4, "Plank") {
                ($0.equipment, $0.force, $0.muscles, $0.holdSeconds) = ("body_weight", "static", ["abdominals"], 30)
            },
            exercise(5, "Calf Stretch") {
                ($0.category, $0.force, $0.muscles) = ("stretching", "static", ["calves"])
            },
            pose(6, "Mountain Pose", "Tāḍāsana") {
                $0.description = "Stand tall with your feet together and your arms by your sides."
                ($0.cues, $0.holdSeconds) = (["Weight even on both feet", "Shoulders down"], 30)
                ($0.breath, $0.gaze) = ("Slow and even", "Straight ahead")
            },
            pose(7, "Tree Pose", "Vṛkṣāsana") {
                $0.description = "Stand on one leg, with the other foot against your calf or thigh."
                ($0.muscles, $0.modifications) = (["calves", "glutes"], ["Keep a hand on a wall"])
                ($0.avoidIf, $0.holdSeconds) = (["A sore ankle"], 20)
            },
            pose(8, "Corpse Pose", "Śavāsana") {
                ($0.category, $0.description) = ("floor", "Lie on your back and rest.")
            }
        ]
    }()
}

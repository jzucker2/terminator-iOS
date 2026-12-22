import Foundation
import Testing
@testable import TerminatorKit

/// What the server sends and takes for exercises (its 0.91.0), its words and its rules.
@Suite("Exercises as the server has them") struct ExerciseRulesTests {
    /// The issue's example (terminator-iOS#83), as the server sends it.
    static let pose = """
    {"id": "60deadef-3117-5ed3-9bc6-cb6c0686de05", "kind": "pose", "source": "library",
     "name": "Downward-Facing Dog Pose", "alt_names": [], "sanskrit": "Adho Mukha Shvanasana",
     "category": "floor", "level": "beginner", "equipment": null, "mechanic": null, "force": null,
     "muscles": ["abdominals", "hamstrings", "lower_back", "quadriceps"], "secondary_muscles": [],
     "description": "From hands and knees ...", "cues": ["Hands shoulder-width", "Hips reach up and back"],
     "modifications": ["Bend knees", "Widen stance"], "avoid_if": ["Uncontrolled high blood pressure"],
     "breath": "Long soft breaths; jaw relaxed.", "gaze": "Navel or tops of the thighs", "hold_s": 15,
     "attribution": "Pose data from Open Yoga Poses (https://github.com/syntithenai/open-yoga-poses), CC BY-SA 4.0, changed",
     "client_id": null}
    """

    func json(_ value: some Encodable) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: JSONCoding.makeEncoder().encode(value)) as? [String: Any])
    }

    @Test func aPoseIsReadWhole() throws {
        let pose = try JSONCoding.makeDecoder().decode(ExerciseDTO.self, from: Data(Self.pose.utf8))
        #expect(pose.fields.name == "Downward-Facing Dog Pose")
        #expect(pose.fields.muscles.count == 4 && pose.fields.secondaryMuscles.isEmpty)
        #expect(pose.fields.avoidIf == ["Uncontrolled high blood pressure"])
        #expect(pose.fields.holdSeconds == 15 && pose.fields.equipment == nil)
        #expect(try JSONCoding.makeDecoder().decode(ExerciseDTO.self, from: JSONCoding.makeEncoder().encode(pose)) == pose)
    }

    /// Only what's always there, and values a newer server may add.
    @Test func whatsMissingOrUnknownIsStillRead() throws {
        let bare = #"{"id": "60deadef-3117-5ed3-9bc6-cb6c0686de05", "kind": "drill", "source": "own", "name": "X", "level": "elite"}"#
        let item = try JSONCoding.makeDecoder().decode(ExerciseDTO.self, from: Data(bare.utf8))
        #expect(item.kind == "drill" && item.fields.level == "elite" && item.fields.cues.isEmpty)
        #expect(ExerciseWords.label("elite_athlete") == "Elite athlete")
        #expect(ExerciseWords.label("").isEmpty)
    }

    @Test(arguments: ExerciseField.allCases) func aPatchSendsEachFieldAloneAndClearsIt(field: ExerciseField) throws {
        let full = try JSONCoding.makeDecoder().decode(ExerciseDTO.self, from: Data(Self.pose.utf8)).fields
        var other = ExerciseFields(name: "Other")
        (other.equipment, other.mechanic, other.force) = ("band", "compound", "pull")
        (other.altNames, other.secondaryMuscles) = (["Dog"], ["calves"])
        let change = ExerciseChange(from: full, to: full.taking([field], from: other))
        #expect(change.changed == [field])
        let body = try json(ExercisePatch(change: change))
        #expect(Array(body.keys) == [field.rawValue])
        #expect(change.applied(to: full) == full.taking([field], from: other))
        // From a value to none: `null`, or an empty list, never left out.
        let othersOwn: Set<ExerciseField> = [.equipment, .mechanic, .force, .altNames, .secondaryMuscles]
        let filled = other.taking(Set(ExerciseField.allCases).subtracting(othersOwn), from: full)
        let cleared = ExerciseChange(from: filled, to: filled.taking([field], from: ExerciseFields(name: "Bare")))
        #expect(try json(ExercisePatch(change: cleared)).keys.contains(field.rawValue))
    }

    @Test func anAddSendsItsKindAndClientID() throws {
        let id = UUID()
        let body = try json(WithClientID(body: NewExercise(kind: "pose", fields: ExerciseFields(name: "Mine")), clientID: id))
        #expect(body["kind"] as? String == "pose")
        #expect(body["name"] as? String == "Mine")
        #expect(body["client_id"] as? String == id.uuidString)
    }

    // MARK: Rules

    func problem(kind: String = "exercise", _ change: (inout ExerciseFields) -> Void) -> String? {
        var fields = ExerciseFields(name: "Fine")
        change(&fields)
        do {
            _ = try ExerciseRules.validated(fields, kind: kind)
            return nil
        } catch {
            return error.message
        }
    }

    @Test(arguments: ["", "   ", "\n", "\u{0}", "\u{200B}"]) func aBlankNameIsRefused(name: String) {
        #expect(problem { $0.name = name } == "Give it a name.")
    }

    @Test func lengthsAreCheckedAtEachLimit() {
        #expect(problem { $0.name = String(repeating: "a", count: 100) } == nil)
        #expect(problem { $0.name = String(repeating: "a", count: 101) } != nil)
        // Counted in code points, as the server does: a flag is two.
        #expect(problem { $0.name = String(repeating: "🇫🇷", count: 50) } == nil)
        #expect(problem { $0.name = String(repeating: "🇫🇷", count: 51) } != nil)
        #expect(problem { $0.description = String(repeating: "a", count: 5000) } == nil)
        #expect(problem { $0.description = String(repeating: "a", count: 5001) } != nil)
        for path in [\ExerciseFields.sanskrit, \.breath, \.gaze] {
            #expect(problem { $0[keyPath: path] = String(repeating: "a", count: 200) } == nil)
            #expect(problem { $0[keyPath: path] = String(repeating: "a", count: 201) } != nil)
        }
        for path in [\ExerciseFields.altNames, \.cues, \.modifications, \.avoidIf] {
            #expect(problem { $0[keyPath: path] = Array(repeating: "a", count: 20) + [" "] } == nil)
            #expect(problem { $0[keyPath: path] = Array(repeating: "a", count: 21) } != nil)
            #expect(problem { $0[keyPath: path] = [String(repeating: "a", count: 200)] } == nil)
            #expect(problem { $0[keyPath: path] = [String(repeating: "a", count: 201)] } != nil)
        }
        for (seconds, isFine) in [(0, false), (1, true), (3600, true), (3601, false), (-5, false)] {
            #expect((problem { $0.holdSeconds = seconds } == nil) == isFine)
        }
    }

    @Test func eachKindTakesOnlyItsOwnCategories() {
        for kind in ExerciseWords.kinds {
            for other in ExerciseWords.kinds {
                for category in ExerciseWords.categories(of: other) {
                    #expect((problem(kind: kind) { $0.category = category } == nil) == (kind == other))
                }
            }
        }
    }

    @Test func itsTidiedAsTheServerStoresIt() throws {
        var fields = ExerciseFields(name: " Sled \n push ")
        fields.description = " One\r\nTwo\u{0}\rThree\t "
        fields.cues = ["  Slow  ", "", "\u{7}"]
        fields.sanskrit = "  "
        fields.muscles = ["glutes", "glutes", "calves"]
        fields.secondaryMuscles = ["calves", "lats", "lats"]
        let tidy = try ExerciseRules.validated(fields, kind: "exercise")
        #expect(tidy.name == "Sled push" && tidy.description == "One\nTwo\nThree")
        #expect(tidy.cues == ["Slow"] && tidy.sanskrit == nil)
        #expect(tidy.muscles == ["glutes", "calves"] && tidy.secondaryMuscles == ["lats"])
        #expect(try ExerciseRules.validated(tidy, kind: "exercise") == tidy)
    }

    @Test func howLongItsHeldIsReadAsItsTyped() throws {
        for (typed, seconds) in [("", nil), ("  ", nil), ("30", 30), (" 45 ", 45), ("٣٠", 30), ("0", 0)] as [(String, Int?)] {
            #expect(try ExerciseRules.hold(from: typed) == seconds)
        }
        for typed in ["-5", "1.5", "1,5", "abc", "30s", "½", "99999999999999999999999"] {
            #expect(throws: ExerciseRules.Problem.self) { try ExerciseRules.hold(from: typed) }
        }
        #expect(ExerciseRules.lines(from: "One\n\n  Two \r\nThree") == ["One", "Two", "Three"])
        #expect(ExerciseRules.lines(from: " \n ").isEmpty)
    }

    @Test func theCreditLinksItsSourceAndLicence() throws {
        let pose = try JSONCoding.makeDecoder().decode(ExerciseDTO.self, from: Data(Self.pose.utf8))
        let credit = ExerciseCredit.linked(try #require(pose.attribution))
        #expect(credit.runs.compactMap(\.link?.absoluteString)
            == ["https://github.com/syntithenai/open-yoga-poses", "https://creativecommons.org/licenses/by-sa/4.0/"])
        #expect(String(credit.characters) == pose.attribution)
        #expect(ExerciseCredit.linked("Someone").runs.allSatisfy { $0.link == nil })
    }

    // MARK: Finding

    func found(_ search: String = "", _ change: (inout ExerciseFilter) -> Void = { _ in }) throws -> [String] {
        var filter = ExerciseFilter()
        change(&filter)
        let rows = try FakeTerminatorServer.sampleExercises.map { try CachedExercise(dto: $0) }
        return filter.results(in: rows, search: search).map(\.name)
    }

    @Test func searchingFindsWhatTheServerDoes() throws {
        #expect(try found().count == 8 && found("   ").count == 8)
        #expect(try found().first == "Barbell Squat")  // by name
        #expect(try found("pushup") == ["Push-Up"])
        #expect(try found("PUSH up") == ["Push-Up"])
        #expect(try found("press up") == ["Push-Up"])  // another name
        #expect(try found("savasana") == ["Corpse Pose"])
        #expect(try found("squat barbell") == ["Barbell Squat"])
        #expect(try found("pose").count == 3)
        #expect(try found("pl") == ["Plank"])
        #expect(try found("zzz").isEmpty && found("!?").isEmpty)
    }

    @Test func theClosestNamesComeFirst() throws {
        let rows = try ["Side Plank", "Plank Jack", "Plank"].map {
            try CachedExercise(localID: UUID(), kind: "exercise", fields: ExerciseFields(name: $0))
        }
        #expect(ExerciseFilter().results(in: rows, search: "plank").map(\.name) == ["Plank", "Plank Jack", "Side Plank"])
    }

    @Test func eachFilterNarrowsIt() throws {
        #expect(try found { $0.kind = "pose" }.count == 3)
        #expect(try found { $0.category = "stretching" } == ["Calf Stretch"])
        #expect(try found { $0.muscle = "glutes" } == ["Barbell Squat", "Tree Pose"])  // helping, or most
        #expect(try found { $0.equipment = "body_weight" } == ["Plank", "Push-Up"])
        #expect(try found { $0.level = "expert" }.isEmpty)
        #expect(try found { $0.onlyMine = true }.isEmpty)
        #expect(try found("tree") { $0.muscle = "calves"; $0.kind = "pose" } == ["Tree Pose"])
        #expect(try found("tree") { $0.kind = "exercise" }.isEmpty)
        // "back" isn't a muscle: only a whole one matches.
        #expect(try found { $0.muscle = "back" }.isEmpty)
    }

    @Test func changingTheKindDropsTheOthersCategory() {
        var filter = ExerciseFilter()
        filter.category = "floor"
        filter.kind = "pose"
        #expect(filter.category == "floor")
        filter.kind = "exercise"
        #expect(filter.category == nil)
        filter.kind = nil
        #expect(filter.isEmpty)
    }
}

/// `GET /labels`' `exercises`, copied from the server's `models/exercise.py` and
/// `services/labels.py` (0.91.1): when it changes, copy it here again.
@Suite("Exercises' words are the server's") struct ServerExerciseTests {
    @Test func theWordsMatch() {
        #expect(ExerciseWords.kinds.map(ExerciseWords.kindLabel) == ["Exercise", "Yoga pose"])
        #expect(ExerciseWords.kinds.map(ExerciseWords.icon) == ["ServerIcon/weights", "ServerIcon/yoga"])
        #expect(ExerciseWords.categories(of: "exercise").map(ExerciseWords.label) == [
            "Strength", "Stretching", "Plyometrics", "Powerlifting", "Cardio", "Olympic weightlifting", "Strongman"
        ])
        #expect(ExerciseWords.categories(of: "pose").map(ExerciseWords.label) == [
            "Standing", "Floor", "Arm balance", "Inversion", "Chair", "Breath", "Transition"
        ])
        #expect(ExerciseWords.muscles.map(ExerciseWords.label) == [
            "Abdominals", "Abductors", "Adductors", "Biceps", "Calves", "Chest", "Forearms", "Glutes", "Hamstrings", "Hip flexors",
            "Lats", "Lower back", "Middle back", "Neck", "Quadriceps", "Shoulders", "Traps", "Triceps"
        ])
        #expect(ExerciseWords.equipment.map(ExerciseWords.label) == [
            "Band", "Barbell", "Body weight", "Cable", "Dumbbell", "Exercise ball", "EZ curl bar", "Foam roller", "Kettlebell",
            "Machine", "Medicine ball", "Other"
        ])
        #expect(ExerciseWords.levels.map(ExerciseWords.label) == ["Beginner", "Intermediate", "Expert"])
        #expect(ExerciseWords.mechanics.map(ExerciseWords.label) == ["Compound", "Isolation"])
        #expect(ExerciseWords.forces.map(ExerciseWords.label) == ["Push", "Pull", "Static"])
    }
}

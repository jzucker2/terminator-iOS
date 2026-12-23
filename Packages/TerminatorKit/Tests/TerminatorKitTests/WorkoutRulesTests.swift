import Foundation
import Testing
@testable import TerminatorKit

/// What the server sends and takes for workouts (its 0.92.0), and how sets are typed and shown.
@Suite("Workouts as the server has them") struct WorkoutRulesTests {
    let english = Locale(identifier: "en_US")
    let today = DayKey(rawValue: "2026-12-22")!

    func json(_ value: some Encodable) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: JSONCoding.makeEncoder().encode(value)) as? [String: Any])
    }

    static let sent = """
    {"id": "60deadef-3117-5ed3-9bc6-cb6c0686de05", "name": null, "done_on": "2026-12-20", "note": null, "activity_id": null,
     "entries": [{"id": "60deadef-3117-5ed3-9bc6-cb6c0686de06", "exercise_id": "60deadef-3117-5ed3-9bc6-cb6c0686de07",
      "name": "Barbell Squat", "kind": "exercise", "exercise_deleted": true, "note": null, "attribution": null,
      "sets": [{"reps": 5, "weight_kg": 62.5, "duration_s": null}, {"reps": null, "weight_kg": null, "duration_s": 60}]}],
     "created_at": "2026-12-20T10:00:00.123456Z", "updated_at": "2026-12-20T10:00:00.123456Z", "client_id": null}
    """

    @Test func oneIsReadWholeAndKeptAsItIs() throws {
        let workout = try JSONCoding.makeDecoder().decode(WorkoutDTO.self, from: Data(Self.sent.utf8))
        #expect(workout.fields.doneOn.rawValue == "2026-12-20" && workout.fields.name == nil)
        let entry = try #require(workout.fields.entries.first)
        #expect(entry.exerciseDeleted && entry.sets == [WorkoutSet(reps: 5, weightKg: 62.5), WorkoutSet(durationSeconds: 60)])
        let kept = try JSONCoding.makeDecoder().decode(WorkoutDTO.self, from: JSONCoding.makeEncoder().encode(workout))
        #expect(kept.fields == workout.fields && kept.id == workout.id)
    }

    @Test func aPatchSendsOnlyWhatChangedAndNullsWhatsCleared() throws {
        let old = WorkoutFields(
            name: "A", doneOn: today, note: "B", activityID: UUID(),
            entries: [WorkoutEntry(exerciseID: UUID(), name: "Plank", kind: "exercise", sets: [WorkoutSet(durationSeconds: 60)])]
        )
        #expect(WorkoutChange(from: old, to: old).changed.isEmpty)
        var renamed = old
        renamed.entries[0].name = "Front plank"  // the exercise's new name: not an edit of the workout
        renamed.entries[0].id = UUID()
        #expect(WorkoutChange(from: old, to: renamed).changed.isEmpty)

        let bare = WorkoutFields(doneOn: DayKey(rawValue: "2026-12-21")!)
        let everything = try json(WorkoutPatch(change: WorkoutChange(from: old, to: bare)))
        #expect(Set(everything.keys) == Set(WorkoutField.allCases.map(\.rawValue)))
        for cleared in ["name", "note", "activity_id"] { #expect(everything[cleared] is NSNull) }
        #expect((everything["entries"] as? [Any])?.isEmpty == true)
        for field in WorkoutField.allCases {
            let one = old.taking([field], from: bare)
            #expect(try json(WorkoutPatch(change: WorkoutChange(from: old, to: one))).keys.map(\.self) == [field.rawValue])
        }
    }

    @Test func anEntrySendsOnlyTheExerciseItsSetsAndNote() throws {
        let entry = WorkoutEntry(exerciseID: UUID(), name: "X", kind: "pose", attribution: "Y", sets: [WorkoutSet(reps: 5)])
        let body = try json(NewWorkout(fields: WorkoutFields(doneOn: today, entries: [entry])))
        let sent = try #require((body["entries"] as? [[String: Any]])?.first)
        #expect(Set(sent.keys) == ["exercise_id", "sets"])
        #expect((sent["sets"] as? [[String: Any]])?.first?.keys.map(\.self) == ["reps"])
    }

    // MARK: Rules

    func problem(_ change: (inout WorkoutFields) -> Void) -> String? {
        var fields = WorkoutFields(doneOn: today)
        change(&fields)
        do {
            _ = try WorkoutRules.validated(fields, today: today)
            return nil
        } catch { return error.message }
    }

    func problem(_ set: WorkoutSet) -> String? {
        problem { $0.entries = [WorkoutEntry(exerciseID: UUID(), name: "Squat", kind: "exercise", sets: [set])] }
    }

    @Test func setsAreCheckedAtEachLimit() {
        #expect(problem(WorkoutSet()) == "Squat, set 1: it needs its reps, or how long it was.")
        #expect(problem(WorkoutSet(weightKg: 60)) != nil)
        for (reps, isFine) in [(-1, false), (0, false), (1, true), (10_000, true), (10_001, false)] {
            #expect((problem(WorkoutSet(reps: reps)) == nil) == isFine)
        }
        for (seconds, isFine) in [(0, false), (1, true), (86_400, true), (86_401, false)] {
            #expect((problem(WorkoutSet(durationSeconds: seconds)) == nil) == isFine)
        }
        for (weight, isFine) in [(-0.1, false), (0, true), (1000, true), (1000.1, false), (.nan, false), (.infinity, false)] {
            #expect((problem(WorkoutSet(reps: 1, weightKg: weight)) == nil) == isFine)
        }
    }

    @Test func theRestIsCheckedAtEachLimit() {
        let entry = WorkoutEntry(exerciseID: UUID(), name: "Squat", kind: "exercise")
        #expect(problem { $0.name = String(repeating: "a", count: 100) } == nil)
        #expect(problem { $0.name = String(repeating: "a", count: 101) } != nil)
        #expect(problem { $0.note = String(repeating: "a", count: 2000) } == nil)
        #expect(problem { $0.note = String(repeating: "a", count: 2001) } != nil)
        #expect(problem { $0.entries = Array(repeating: entry, count: 100) } == nil)
        #expect(problem { $0.entries = Array(repeating: entry, count: 101) } != nil)
        for (count, isFine) in [(100, true), (101, false)] {
            var sets = entry
            sets.sets = Array(repeating: WorkoutSet(reps: 1), count: count)
            #expect((problem { $0.entries = [sets] } == nil) == isFine)
        }
        for (count, isFine) in [(500, true), (501, false)] {
            var noted = entry
            noted.note = String(repeating: "a", count: count)
            #expect((problem { $0.entries = [noted] } == nil) == isFine)
        }
        #expect(problem { $0.doneOn = DayKey(rawValue: "2026-12-23")! } == "It can't be after today.")
    }

    @Test func onlyWhatsEditedIsChecked() throws {
        var fields = WorkoutFields(name: "  Leg   day ", doneOn: DayKey(rawValue: "2027-01-01")!)
        fields = try WorkoutRules.validated(fields, changed: [.name], today: today)
        #expect(fields.name == "Leg day")
        #expect(throws: WorkoutRules.Problem.self) { try WorkoutRules.validated(fields, changed: [.doneOn], today: today) }
        fields.name = "  "
        #expect(try WorkoutRules.validated(fields, changed: [.name], today: today).name == nil)
    }

    /// Either side of the date line at one moment, and a zone that isn't one.
    @Test func theDayIsTheAccounts() throws {
        let moment = try #require(ServerDate.parse("2026-12-22T11:30:00Z"))
        #expect(WorkoutRules.day(of: moment, timeZone: "Pacific/Auckland").rawValue == "2026-12-23")
        #expect(WorkoutRules.day(of: moment, timeZone: "Pacific/Pago_Pago").rawValue == "2026-12-22")
        #expect(WorkoutRules.day(of: moment, timeZone: "Nowhere") == DayKey(date: moment))
        #expect(WorkoutRules.day(of: moment, timeZone: nil) == DayKey(date: moment))
    }

    // MARK: Typed and shown

    @Test func aSetIsShownInTheUsersUnits() {
        let metric: [(WorkoutSet, String)] = [
            (WorkoutSet(reps: 5, weightKg: 60), "5 × 60 kg"),
            (WorkoutSet(reps: 5, weightKg: 62.5), "5 × 62.5 kg"),
            (WorkoutSet(reps: 12), "12 reps"), (WorkoutSet(reps: 1), "1 rep"),
            (WorkoutSet(durationSeconds: 45), "45 s"), (WorkoutSet(durationSeconds: 90), "1:30"),
            (WorkoutSet(durationSeconds: 3600), "1:00:00"),
            (WorkoutSet(weightKg: 20, durationSeconds: 60), "1:00 · 20 kg"),
            (WorkoutSet(reps: 8, weightKg: 0, durationSeconds: 30), "8 × 0 kg · 30 s")
        ]
        for (set, text) in metric { #expect(WorkoutRules.text(set, .metric, locale: english) == text) }
        #expect(WorkoutRules.text(WorkoutSet(reps: 5, weightKg: 61.23496995), .imperial, locale: english) == "5 × 135 lb")
    }

    @Test(arguments: [UnitSystem.metric, .imperial], [60.123456789, 61.23496995, 0, 1000, 0.001])
    func aWeightLeftAsItWasIsSentBackExactly(units: UnitSystem, kg: Double) throws {
        var draft = WorkoutSetDraft(WorkoutSet(reps: 5, weightKg: kg), units: units, locale: english)
        draft.reps = "6"
        #expect(try draft.set(units: units, locale: english) == WorkoutSet(reps: 6, weightKg: kg))
        #expect(try draft.copy().set(units: units, locale: english)?.weightKg == kg)
        draft.weight = ""
        #expect(try draft.set(units: units, locale: english) == WorkoutSet(reps: 6))
    }

    @Test func whatsTypedIsReadInItsUnitsAndLanguage() throws {
        func typed(_ reps: String, _ weight: String, _ seconds: String, _ units: UnitSystem = .metric, _ language: String = "en_US") throws
            -> WorkoutSet? {
            var draft = WorkoutSetDraft()
            (draft.reps, draft.weight, draft.seconds) = (reps, weight, seconds)
            return try draft.set(units: units, locale: Locale(identifier: language))
        }
        #expect(try typed("", " ", "") == nil)
        #expect(try typed(" 5 ", "62.5", "") == WorkoutSet(reps: 5, weightKg: 62.5))
        #expect(try typed("5", "62,5", "", .metric, "de_DE") == WorkoutSet(reps: 5, weightKg: 62.5))
        #expect(try typed("٥", "", "٦٠") == WorkoutSet(reps: 5, durationSeconds: 60))
        // What's shown in pounds is what was typed, once it's been kilos and back.
        for pounds in ["135", "2.5", "45", "0.25", "2204.62"] {
            let set = try #require(try typed("5", pounds, "", .imperial))
            #expect(WorkoutRules.weightNumber(try #require(set.weightKg), .imperial, locale: english) == pounds)
            #expect(WorkoutRules.problem(with: set) == nil)
        }
        for typo in [["5.5", "", ""], ["-5", "", ""], ["five", "", ""], ["99999999999999999999", "", ""], ["5", "62,5", ""],
                     ["5", "-1", ""], ["5", "abc", ""], ["", "", "1:30"], ["½", "", ""]] {
            #expect(throws: WorkoutRules.Problem.self) { try typed(typo[0], typo[1], typo[2]) }
        }
    }

    @Test func anEntryIsSavedAsTypedWithoutItsBlankSets() throws {
        let set = WorkoutSet(reps: 5, weightKg: 60.1234)
        let entry = WorkoutEntry(exerciseID: UUID(), name: "Squat", kind: "exercise", sets: [set], note: "N")
        var draft = WorkoutEntryDraft(entry, units: .imperial, locale: english)
        #expect(try draft.typed(units: .imperial, locale: english) == entry)  // unedited: nothing to send
        draft.sets += [draft.sets[0].copy(), WorkoutSetDraft()]
        draft.note = ""
        let typed = try draft.typed(units: .imperial, locale: english)
        #expect(typed.sets == [set, set] && typed.note == nil)
        draft.sets[1].reps = "x"
        do {
            _ = try draft.typed(units: .imperial, locale: english)
            Issue.record("Not a number, and taken")
        } catch { #expect(error.message.hasPrefix("Squat, set 2: ")) }
    }

    @Test func itsTitleAndSummarySayWhatWasDone() {
        func fields(_ sets: [Int], name: String? = nil) -> WorkoutFields {
            WorkoutFields(name: name, doneOn: today, entries: sets.enumerated().map { index, count in
                WorkoutEntry(
                    exerciseID: UUID(), name: "E\(index)", kind: "exercise", sets: Array(repeating: WorkoutSet(reps: 1), count: count)
                )
            })
        }
        #expect(fields([]).title == "Workout" && fields([]).summary == nil)
        #expect(fields([1]).title == "E0" && fields([1]).summary == "1 exercise, 1 set")
        #expect(fields([0, 0]).title == "E0, E1" && fields([0, 0]).summary == "2 exercises")
        #expect(fields([3, 5], name: "Leg day").title == "Leg day" && fields([3, 5]).summary == "2 exercises, 8 sets")
    }
}

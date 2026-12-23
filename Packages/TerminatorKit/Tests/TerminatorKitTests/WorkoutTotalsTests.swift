import Foundation
import Testing
@testable import TerminatorKit

/// What workouts add up to, and how an exercise has gone (the server's 0.93.0).
@Suite("Workout totals and progress")
struct WorkoutTotalsTests {
    typealias Sums = WorkoutTotalsDTO.Sums
    let english = Locale(identifier: "en_US")

    /// In the shape of the server's docs/workouts.md, with made-up values.
    static let totals = """
        {"period": "month", "week_start": "sunday",
         "buckets": [{"start": "2026-10-01", "workouts": 2, "sets": 6, "reps": 40, "volume_kg": 1222.5, "duration_s": 90}],
         "total": {"workouts": 2, "sets": 6, "reps": 40, "volume_kg": 1222.5, "duration_s": 90},
         "muscles": [{"muscle": "chest", "sets": 4, "reps": 22, "volume_kg": 1222.5, "duration_s": 0, "helped_sets": 0},
                     {"muscle": "a_new_one", "sets": 0, "reps": 0, "volume_kg": 0, "duration_s": 0, "helped_sets": 4}],
         "exercises": [{"exercise_id": "7f8f6c1e-0f0d-4b5a-9b0e-3f8f6c1e0f0d", "name": "Bench Press", "kind": "exercise",
                        "exercise_deleted": true, "attribution": null, "workouts": 2, "sets": 4, "reps": 22,
                        "volume_kg": 1222.5, "duration_s": 0}]}
        """

    @Test func theServersTotalsAreRead() throws {
        let read = try JSONCoding.makeDecoder().decode(WorkoutTotalsDTO.self, from: Data(Self.totals.utf8))
        let sums = Sums(workouts: 2, sets: 6, reps: 40, volumeKg: 1222.5, durationSeconds: 90)
        #expect(read.total == sums && read.buckets == [.init(start: DayKey(rawValue: "2026-10-01")!, sums: sums)])
        #expect(read.calendar().firstWeekday == 1)
        #expect(read.muscles.map(\.helpedSets) == [0, 4] && read.muscles[0].sums.workouts == 0)
        #expect(read.exercises[0].exerciseDeleted && read.exercises[0].sums.sets == 4)
        let again = try JSONCoding.makeDecoder().decode(WorkoutTotalsDTO.self, from: JSONCoding.makeEncoder().encode(read))
        #expect(again == read)
    }

    @Test func whatIsAskedFor() {
        let all = API.workoutTotals(period: .year)
        #expect(all.path == "workouts/totals" && all.query == [URLQueryItem(name: "period", value: "year")])
        let some = API.workoutTotals(period: .week, first: DayKey(rawValue: "2026-01-02"), muscle: "chest")
        #expect(some.query.map(\.name) == ["period", "first", "muscle"])
        #expect(some.query.map(\.value) == ["week", "2026-01-02", "chest"])
    }

    @Test(arguments: [
        (WorkoutMeasure.volume, UnitSystem.metric, "4,201 kg", 4200.6), (.volume, .imperial, "9,261 lb", 9260.7),
        (.sets, .metric, "1 set", 1), (.reps, .metric, "1,200 reps", 1200), (.time, .metric, "1:30", 1.5),
        (.workouts, .metric, "2 workouts", 2)
    ]) func eachMeasure(measure: WorkoutMeasure, units: UnitSystem, text: String, amount: Double) {
        let sums = Sums(workouts: 2, sets: 1, reps: 1200, volumeKg: 4200.6, durationSeconds: 90)
        #expect(measure.text(sums, units, locale: english) == text)
        #expect(abs(measure.amount(sums, units) - amount) < 0.1)
        #expect(!measure.axisLabel(units).isEmpty)
    }

    @Test func theSummaryLeavesOutWhatThereIsNoneOf() {
        let some = Sums(workouts: 1, sets: 2, durationSeconds: 45)
        #expect(WorkoutMeasure.summary(some, .metric, locale: english) == "1 workout · 2 sets · 45 s")
        #expect(WorkoutMeasure.summary(Sums(), .metric).isEmpty)
    }

    // MARK: Progress

    func day(_ day: Int, kg: Double? = nil, max: Double? = nil, reps: Int? = nil, seconds: Int? = nil) -> ExerciseProgressDTO.Day {
        .init(
            doneOn: DayKey(rawValue: String(format: "2026-12-%02d", day))!, sets: 1, reps: reps ?? 0, volumeKg: 0,
            durationSeconds: seconds ?? 0, heaviestKg: kg, mostReps: reps, longestSeconds: seconds, oneRepMaxKg: max
        )
    }

    func progress(_ days: [ExerciseProgressDTO.Day]) -> ExerciseProgressDTO { .init(exerciseID: UUID(), days: days) }

    @Test func theChartFollowsWhatMostDaysHave() {
        #expect(progress([]).line == nil)
        #expect(progress([day(1, kg: 50, max: 60, reps: 5)]).line == nil)  // one day is no line
        #expect(progress([day(1, kg: 50, max: 60, reps: 5), day(2, kg: 50, max: 60, reps: 5)]).line == .oneRepMax)
        #expect(progress([day(1, kg: 50, max: 60, reps: 5), day(2, kg: 40, reps: 20)]).line == .heaviest)
        #expect(progress([day(1, seconds: 30), day(2, seconds: 40)]).line == .longest)
        #expect(progress([day(1, reps: 12, seconds: 30), day(2, reps: 9), day(3, reps: 9)]).line == .mostReps)
        #expect(progress([day(1, reps: 12), day(2, seconds: 9)]).line == nil)  // nothing two days share
    }

    @Test func weightsAreInTheUnitsShown() {
        let done = day(1, kg: 45.359237, max: 45.359237, reps: 3, seconds: 7)
        #expect(ExerciseProgressDTO.Line.heaviest.amount(done, .imperial).map { abs($0 - 100) < 0.001 } == true)
        #expect(ExerciseProgressDTO.Line.oneRepMax.amount(done, .metric) == 45.359237)
        #expect(ExerciseProgressDTO.Line.mostReps.amount(done, .imperial) == 3)
        #expect(ExerciseProgressDTO.Line.longest.amount(done, .imperial) == 7)
        #expect(ExerciseProgressDTO.Line.longest.amount(day(1), .metric) == nil)
    }

    // MARK: Against the fake server

    func loggedIn(_ server: FakeTerminatorServer) async throws -> APIClient {
        let api = APIClient(transport: server, credentials: InMemoryCredentialStore())
        try await api.logIn(
            server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
            device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        )
        return api
    }

    static let squat = FakeTerminatorServer.sampleExercises[0], plank = FakeTerminatorServer.sampleExercises[3]

    func workout(_ day: String, _ exercise: ExerciseDTO, _ sets: [WorkoutSet]) -> WorkoutDTO {
        let entry = WorkoutEntry(exerciseID: exercise.id, name: exercise.fields.name, kind: exercise.kind, sets: sets)
        return WorkoutDTO(id: UUID(), fields: WorkoutFields(doneOn: DayKey(rawValue: day)!, entries: [entry]), createdAt: .now)
    }

    @Test func totalsNarrowedByDayAndMuscle() async throws {
        let server = FakeTerminatorServer()
        server.withState {
            $0.workouts = [
                workout("2026-11-30", Self.squat, [WorkoutSet(reps: 5, weightKg: 100)]),
                workout("2026-12-01", Self.squat, [WorkoutSet(reps: 5, weightKg: 100), WorkoutSet(reps: 5)]),
                workout("2026-12-01", Self.plank, [WorkoutSet(durationSeconds: 60)]),
                WorkoutDTO(id: UUID(), fields: WorkoutFields(doneOn: DayKey(rawValue: "2026-12-02")!), createdAt: .now)
            ]
        }
        let api = try await loggedIn(server)
        let all = try await api.send(API.workoutTotals(period: .month))
        #expect(all.buckets.map(\.start.rawValue) == ["2026-11-01", "2026-12-01"])
        #expect(all.total == Sums(workouts: 3, sets: 4, reps: 15, volumeKg: 1000, durationSeconds: 60))  // the empty one isn't counted
        #expect(all.exercises.map(\.name) == ["Barbell Squat", "Plank"])
        #expect(all.muscles.first { $0.muscle == "glutes" }?.helpedSets == 3)
        let december = try await api.send(API.workoutTotals(period: .month, first: DayKey(rawValue: "2026-12-01"), muscle: "quadriceps"))
        #expect(december.total == Sums(workouts: 1, sets: 2, reps: 10, volumeKg: 500))
        #expect(december.muscles.map(\.muscle) == ["quadriceps"])
    }

    @Test func anExercisesBestsAndDays() async throws {
        let server = FakeTerminatorServer()
        server.withState {
            $0.workouts = [
                workout("2026-12-01", Self.squat, [WorkoutSet(reps: 5, weightKg: 60), WorkoutSet(reps: 20)]),
                workout("2026-12-08", Self.squat, [WorkoutSet(reps: 6, weightKg: 60), WorkoutSet(reps: 13, weightKg: 0)])
            ]
        }
        let api = try await loggedIn(server)
        let read = try await api.send(API.exerciseProgress(Self.squat.id))
        #expect(read.days.map(\.oneRepMaxKg) == [70, 72] && read.line == .oneRepMax)
        #expect(read.heaviest?.reps == 6)
        #expect(read.bests(.metric, locale: english).map(\.title) == ["Heaviest set", "Estimated one-rep max", "Most reps in a set"])
        #expect(read.bests(.metric, locale: english).map(\.text) == ["6 × 60 kg", "72 kg", "20 reps"])
        #expect(read.bests(.metric, locale: english).map(\.set) == [nil, "6 × 60 kg", nil])
        await #expect(throws: APIError.self) { try await api.send(API.exerciseProgress(UUID())) }
    }
}

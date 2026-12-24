import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites {
    @MainActor @Suite("Starting a workout from last time") struct WorkoutLastTimeTests {
        let context: ModelContext
        let squat = UUID(), plank = UUID(), sled = UUID()

        init() throws { context = ModelContext(try TerminatorStore.makeContainer(inMemory: true)) }

        private func day(_ number: Int) throws -> DayKey { try #require(DayKey(rawValue: String(format: "2026-03-%02d", number))) }

        private func entry(_ id: UUID, _ name: String, reps: Int?, note: String? = nil, deleted: Bool = false) -> WorkoutEntry {
            WorkoutEntry(
                exerciseID: id, name: name, kind: "exercise", exerciseDeleted: deleted,
                sets: reps.map { [WorkoutSet(reps: $0, weightKg: 61.23)] } ?? [], note: note
            )
        }

        @discardableResult
        private func add(
            _ name: String?, on number: Int, _ entries: [WorkoutEntry], activityID: UUID? = nil, state: SyncState = .synced
        ) throws -> UUID {
            let fields = WorkoutFields(name: name, doneOn: try day(number), activityID: activityID, entries: entries)
            let row = try CachedWorkout(localID: UUID(), fields: fields, createdAt: Date(timeIntervalSince1970: Double(number)))
            row.syncState = state
            context.insert(row)
            try context.save()
            return row.localID
        }

        private func addExercise(_ id: UUID, remoteID: UUID? = nil, state: SyncState = .synced) throws {
            let row = try CachedExercise(localID: id, kind: "exercise", fields: ExerciseFields(name: "E"))
            row.remoteID = remoteID
            row.syncState = state
            context.insert(row)
            try context.save()
        }

        private func reps(_ id: UUID, by number: Int, except: UUID? = nil) throws -> Int? {
            try WorkoutLastTime.sets(of: [id], by: day(number), except: except, in: context)[id]?.sets.first?.reps
        }

        private func titles(limit: Int = 10) throws -> [String] {
            try WorkoutLastTime.startable(limit: limit, in: context).map(\.fields.title)
        }

        // MARK: Which are offered

        @Test func theLatestOfEachNameLatestFirst() throws {
            try add("Legs", on: 1, [entry(squat, "Squat", reps: 1)])
            try add("legs", on: 8, [entry(squat, "Squat", reps: 8)])
            try add(nil, on: 3, [entry(plank, "Plank", reps: 3)])
            try add("Push", on: 5, [entry(squat, "Squat", reps: 5)])
            #expect(try titles() == ["legs", "Push", "Plank"])
            #expect(try titles(limit: 2) == ["legs", "Push"])
        }

        @Test func notOnesWithNothingToDoAgain() throws {
            #expect(try titles().isEmpty)
            try add("Empty", on: 1, [])
            try add("Deleted exercise", on: 2, [entry(sled, "Sled", reps: 1, deleted: true)])
            try add("Being deleted", on: 3, [entry(squat, "Squat", reps: 1)], state: .pendingDelete)
            try add("Not sent", on: 4, [entry(squat, "Squat", reps: 1)], state: .pendingCreate)
            #expect(try titles() == ["Not sent"])
        }

        // MARK: Off the main thread

        /// As the form asks: what's saved shows at once, though read apart from the views' context.
        @Test func aViewsLookupsSeeWhatWasJustSaved() async throws {
            let legs = try add("Legs", on: 1, [entry(squat, "Squat", reps: 1)])
            let push = try add("Push", on: 5, [entry(squat, "Squat", reps: 5)])
            let past = try await WorkoutLastTime.startable(in: context.container)
            #expect(past.map(\.id) == [push, legs] && past.map(\.fields.title) == ["Push", "Legs"])
            let last = try await WorkoutLastTime.sets(of: [squat], by: day(9), except: push, in: context.container)
            #expect(last[squat]?.sets.first?.reps == 1)
        }

        /// Till the new day's are found, the old day's aren't offered: they may be later than it.
        @Test func onlyTheChosenDaysSetsAreOffered() throws {
            let sets = [squat: LastSets(day: try day(5), sets: [WorkoutSet(reps: 19)])]
            let found = LastSetsFound(day: try day(8), sets: sets)
            #expect(try found.offered(on: day(8)) == sets)
            #expect(try found.offered(on: day(7)).isEmpty && found.offered(on: day(9)).isEmpty)
        }

        /// The day or the exercises changed while it looked: it stops, rather than answer for the old ones.
        @Test func aLookupThatsReplacedStops() async throws {
            try add("Legs", on: 1, [entry(squat, "Squat", reps: 1)])
            let (container, squat, last) = (context.container, squat, try day(9))
            let lookup = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try await WorkoutLastTime.sets(of: [squat], by: last, in: container)
            }
            await #expect(throws: CancellationError.self) { try await lookup.value }
            let offered = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try await WorkoutLastTime.startable(in: container)
            }
            await #expect(throws: CancellationError.self) { try await offered.value }
        }

        // MARK: Its exercises

        @Test func itsSetsWithoutItsNotesAsNewEntries() throws {
            let done = [entry(squat, "Squat", reps: 5, note: "Knee hurt"), entry(plank, "Plank", reps: nil)]
            let (entries, leftOut) = try WorkoutLastTime.again(WorkoutFields(doneOn: day(1), entries: done), in: context)
            #expect(entries.map(\.exerciseID) == [squat, plank] && entries.map(\.sets) == done.map(\.sets))
            #expect(entries.allSatisfy { $0.note == nil } && Set(entries.map(\.id)).isDisjoint(with: done.map(\.id)))
            #expect(leftOut.isEmpty)
        }

        /// The server says so, or its delete waits here, whether the library's been read or not. One that
        /// just isn't on this phone stays: the exercises may be older here than the workout.
        @Test(arguments: [false, true]) func deletedExercisesAreLeftOutAndNamed(hasLibrary: Bool) throws {
            let (mine, remote, going, goingRemote) = (UUID(), UUID(), UUID(), UUID())
            try addExercise(squat)
            try addExercise(mine, remoteID: remote)
            try addExercise(going, remoteID: goingRemote, state: .pendingDelete)
            if hasLibrary { context.insert(CachedExerciseLibrary(version: "1")) }
            let done = WorkoutFields(doneOn: try day(1), entries: [
                entry(squat, "Squat", reps: 1), entry(going, "Going", reps: 1), entry(goingRemote, "Going too", reps: 1),
                entry(remote, "Mine", reps: 1), entry(UUID(), "Newer", reps: 1), entry(sled, "Sled", reps: 1, deleted: true)
            ])
            let again = try WorkoutLastTime.again(done, in: context)
            #expect(again.entries.map(\.name) == ["Squat", "Mine", "Newer"] && again.leftOut == ["Going", "Going too", "Sled"])
        }

        // MARK: An exercise's last sets

        @Test func theLatestByThatDayAndNotFromTheSameWorkout() throws {
            try add("A", on: 1, [entry(squat, "Squat", reps: 1)])
            let latest = try add("B", on: 5, [entry(squat, "Squat", reps: 5)])
            try add("No sets", on: 6, [entry(squat, "Squat", reps: nil)])
            try add("Going", on: 7, [entry(squat, "Squat", reps: 7)], state: .pendingDelete)
            #expect(try reps(squat, by: 9) == 5 && reps(squat, by: 5) == 5 && reps(squat, by: 4) == 1)
            #expect(try reps(squat, by: 9, except: latest) == 1)
            #expect(try reps(plank, by: 9) == nil && WorkoutLastTime.sets(of: [], by: day(9), in: context).isEmpty)
        }

        @Test func eachExerciseHasItsOwn() throws {
            try add("A", on: 1, [entry(squat, "Squat", reps: 1), entry(plank, "Plank", reps: 2)])
            try add("B", on: 2, [entry(squat, "Squat", reps: 3)])
            let found = try WorkoutLastTime.sets(of: [squat, plank, sled], by: day(9), in: context)
            #expect(found.mapValues { $0.sets.first?.reps } == [squat: 3, plank: 2])
            #expect(try found[plank]?.day == day(1))
        }

        /// One made here has two ids: the form may have one, and the workout the other.
        @Test func byEitherIDOfAnExercise() throws {
            let (local, remote) = (UUID(), UUID())
            try addExercise(local, remoteID: remote)
            try add("A", on: 1, [entry(local, "Mine", reps: 1)])
            #expect(try reps(local, by: 9) == 1 && reps(remote, by: 9) == 1)
            try add("B", on: 2, [entry(remote, "Mine", reps: 2)])
            #expect(try reps(local, by: 9) == 2 && reps(remote, by: 9) == 2)
        }

        @Test(arguments: [UnitSystem.metric, .imperial]) func fillingInKeepsTheExactWeightAndWhatsTyped(units: UnitSystem) throws {
            let last = LastSets(day: try day(1), sets: [WorkoutSet(reps: 5, weightKg: 61.23), WorkoutSet(durationSeconds: 60)])
            var draft = WorkoutEntryDraft(entry(squat, "Squat", reps: nil), units: units)
            #expect(draft.isBlank)
            draft.fill(with: last, units: units)
            #expect(try draft.typed(units: units).sets == last.sets && !draft.isBlank)
            draft.sets = [WorkoutSetDraft()]
            draft.sets[0].reps = "8"
            draft.fill(with: last, units: units)
            #expect(try draft.typed(units: units).sets == [WorkoutSet(reps: 8)])
        }

        // MARK: An activity's page

        @Test func thoseOfADayWithoutAnActivity() throws {
            let wanted = try add("Free", on: 2, [])
            try add("Taken", on: 2, [], activityID: UUID())
            try add("Going", on: 2, [], state: .pendingDelete)
            for number in [1, 3] { try add("Other day", on: number, []) }
            #expect(try context.fetch(CachedWorkout.withoutActivity(on: day(2))).map(\.localID) == [wanted])
        }
    }
}

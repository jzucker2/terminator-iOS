import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// Starting from a past workout while the workouts are being read.
extension StoreSuites.WorkoutSyncTests {
    /// Picked from a menu shown before a sync changed it, had its exercise deleted, or deleted it.
    @Test func aPastWorkoutIsStartedAsItIsNow() async throws {
        let sled = WorkoutEntry(exerciseID: UUID(), name: "Sled", kind: "exercise", sets: [WorkoutSet(reps: 17)])
        let own = ExerciseDTO(
            id: sled.exerciseID, kind: "exercise", source: ExerciseWords.own, fields: ExerciseFields(name: "Sled"), attribution: nil
        )
        let id = addOnTheWeb("Old")
        func onTheWeb(_ entries: [WorkoutEntry]) {
            server.withState { state in
                for index in state.workouts.indices where state.workouts[index].id == id { state.workouts[index].fields.entries = entries }
            }
        }
        let squat = try entry("Barbell Squat")
        server.withState { $0.exercises.theirs[own.id] = own }
        onTheWeb([squat, sled])
        let engine = try await makeEngine()
        try await engine.refreshWorkouts()
        let offered = try #require(try await WorkoutLastTime.startable(in: container).first { $0.fields.name == "Old" })
        #expect(try WorkoutLastTime.again(offered.id, in: container)?.entries.last?.sets.first?.reps == 17)

        var changed = sled
        changed.sets = [WorkoutSet(reps: 31)]
        onTheWeb([squat, changed])
        try await engine.refreshWorkouts()
        #expect(try WorkoutLastTime.again(offered.id, in: container)?.entries.last?.sets.first?.reps == 31)

        server.withState { $0.exercises.theirs[own.id] = nil }
        try await engine.refreshWorkouts()
        let left = try #require(try WorkoutLastTime.again(offered.id, in: container))
        #expect(left.entries.map(\.name) == ["Barbell Squat"] && left.leftOut == ["Sled"])

        server.isOffline = true
        try await engine.store.deleteWorkout(offered.id)  // hidden till that's sent, then gone
        #expect(try WorkoutLastTime.again(offered.id, in: container) == nil)
        server.isOffline = false
        await engine.sync()
        #expect(try WorkoutLastTime.again(offered.id, in: container) == nil)
    }

    /// The list opened first, and its read ends while the form looks at what's cached; or the form asks itself;
    /// or it can't be read, and once it has been, one look is enough.
    @Test func aFormLooksAgainOnceTheWorkoutsAreRead() async throws {
        server.withState { $0.workouts = [] }
        let id = addOnTheWeb("A")
        let squat = try entry("Barbell Squat")
        server.withState { $0.workouts[0].fields.entries = [squat] }
        try #require(server.withState { $0.workouts.map(\.id) } == [id])
        let engine = try await makeEngine()
        let looks = Looks()
        server.isOffline = true
        await engine.lookAtWorkouts { [container] in await looks.look(container) }
        #expect(await looks.found == [0])
        server.isOffline = false
        server.gate.hold("GET workouts")
        let list = Task { try await engine.readWorkoutsIfMissing() }
        await server.gate.arrival(of: "GET workouts")
        await engine.lookAtWorkouts { [container, server] in
            await looks.look(container)
            server.gate.release("GET workouts")
            _ = try? await list.value
        }
        #expect(await looks.found == [0, 0, 1])
        await engine.lookAtWorkouts { [container] in await looks.look(container) }
        #expect(await looks.found == [0, 0, 1, 1])
    }

    private actor Looks {
        var found: [Int] = []
        func look(_ container: ModelContainer) async {
            found.append((try? await WorkoutLastTime.startable(in: container).count) ?? -1)
        }
    }
}

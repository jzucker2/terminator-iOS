import Foundation
import Testing
@testable import TerminatorKit

/// Reading again what's kept here: a workout not where it was may have moved, or be gone.
extension StoreSuites.TrainingChangesTests {
    private func move(_ name: String, daysAgo: Int) {
        server.withState { state in
            for index in state.workouts.indices where state.workouts[index].fields.name == name {
                state.workouts[index].fields.doneOn = DayKey(date: .now.addingTimeInterval(-Double(daysAgo) * 86400))
            }
        }
    }

    /// The cursor kept after a full pull is from after the move, so no `/changes` brings it.
    @Test(arguments: [1, 2, 3]) func oneMovedFurtherBackThanWhatsReadStays(which: Int) async throws {
        for ago in 1...10 { addWorkout("\(ago)", daysAgo: ago) }
        let engine = try await makeEngine(pageSize: 3)
        await engine.sync()
        move("\(which)", daysAgo: 200)
        let sent = await requests { await engine.sync(.everything) }
        #expect(sent.count { $0.hasPrefix("GET workouts/") } == 1)
        await engine.sync()
        #expect(try workouts() == ["1", "2", "3", "4"])
        let moved = try #require(try fetch(CachedWorkout.self).first { $0.fields.name == "\(which)" })
        #expect(moved.fields.doneOn == DayKey(date: .now.addingTimeInterval(-200 * 86400)))
    }

    /// Asking fails: it's still here, and the next sync asks again.
    @Test func oneThatCouldntBeAskedForIsntLost() async throws {
        for ago in 1...10 { addWorkout("\(ago)", daysAgo: ago) }
        let engine = try await makeEngine(pageSize: 3)
        await engine.sync()
        move("1", daysAgo: 200)
        server.withState { $0.failingRoutes["GET workouts/"] = 503 }
        #expect(await engine.sync(.everything).outcome != .succeeded)
        #expect(try workouts().contains("1"))
        server.withState { $0.failingRoutes = [:] }
        await engine.sync(.everything)
        #expect(try workouts() == ["1", "2", "3", "4"])
    }

    /// At most 20 are asked for one by one; with more, the rest of the list tells.
    @Test(arguments: [20, 21]) func manyDeletedArentEachAskedFor(count: Int) async throws {
        for ago in 1...60 { addWorkout("\(ago)", daysAgo: ago) }
        let engine = try await makeEngine(pageSize: 30)
        await engine.sync()
        server.withState { $0.workouts.removeAll { Int($0.fields.name ?? "").map { $0 <= count } ?? false } }
        let sent = await requests { await engine.sync(.everything) }
        #expect(sent.count { $0.hasPrefix("GET workouts/") } == (count == 20 ? 20 : 0))
        #expect(try workouts().allSatisfy { Int($0).map { $0 > count } ?? false })
        #expect(try workouts().contains("30"))
    }
}

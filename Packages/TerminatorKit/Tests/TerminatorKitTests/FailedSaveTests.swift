import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

private extension SyncStore {
    var hasUnsavedChanges: Bool { modelContext.hasChanges }
}

extension StoreSuites {
    /// An add the phone couldn't save (its storage full, say), then Save tapped again: the form keeps
    /// the add's id, so what wasn't saved must not be taken for one already added.
    @Suite("An add that couldn't be saved", .serialized)
    struct FailedSaveTests {
        enum Add: CaseIterable { case injury, checkIn, measurement, exercise, workout, routine }

        private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

        private func add(_ kind: Add, to store: SyncStore, injury: UUID, id: UUID) async throws {
            let today = DayKey(date: .now)
            switch kind {
            case .injury: try await store.addInjury(InjuryFields(name: "Knee", startedOn: today), localID: id)
            case .checkIn: try await store.checkIn(injury, CheckInFields(checkedOn: today, pain: 3), localID: id)
            case .measurement:
                try await store.addMeasurement(NewMeasurement(kind: .waist, value: 80, unit: "cm", measuredAt: .now), localID: id)
            case .exercise: try await store.addExercise(kind: "exercise", ExerciseFields(name: "Mine"), localID: id)
            case .workout: try await store.addWorkout(WorkoutFields(name: "Arms", doneOn: today), localID: id)
            case .routine: try await store.addRoutine(RoutineFields(name: "Arms"), localID: id)
            }
        }

        @Test(arguments: Add.allCases) func savingAgainDoesntSayItWorked(kind: Add) async throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "Test.store")
            let injury = UUID()
            let working = await SyncStore.make(container: try TerminatorStore.makeContainer(url: url))
            try await working.addInjury(InjuryFields(name: "Calf", startedOn: DayKey(date: .now)), localID: injury)

            // The same store, where every save fails.
            let failing = await SyncStore.make(container: try TerminatorStore.makeContainer(url: url, allowsSave: false))
            let id = UUID()
            for _ in 0..<2 {
                await #expect(throws: (any Error).self) { try await add(kind, to: failing, injury: injury, id: id) }
                #expect(await !failing.hasUnsavedChanges)
            }
            // Where it can be saved, it's added, once.
            for _ in 0..<2 { try await add(kind, to: working, injury: injury, id: id) }
            let context = ModelContext(try TerminatorStore.makeContainer(url: url))
            #expect(try context.fetchCount(FetchDescriptor<PendingOperation>()) == 2)  // the injury's, and this
        }
    }
}

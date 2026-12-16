import Foundation
import SwiftData
import TerminatorKit
import Testing
@testable import Terminator

/// A model no schema version has, to make saved data none of them matches.
@Model final class ShapeNoVersionHas {
    var value = 0
    init() {}
}

/// Saved data the app can't open: one that matches no schema version (it offers to start over)
/// and one that's locked until the phone's first unlock (it waits).
extension AppModelTests {
    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func configuration(store: URL, protectedData: ProtectedData? = nil) -> AppConfiguration {
        var configuration = AppConfiguration.fake(server: server)
        configuration.inMemoryStore = false
        configuration.storeURL = store
        if let protectedData { configuration.protectedData = protectedData }
        return configuration
    }

    private func activityCount(in container: ModelContainer) throws -> Int {
        try ModelContext(container).fetchCount(FetchDescriptor<CachedActivity>())
    }

    @Test func savedDataNoVersionMatchesStartsOverOnDiskAndRefills() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = folder.appending(path: "Terminator.store")
        do {
            let context = ModelContext(try ModelContainer(for: ShapeNoVersionHas.self, configurations: ModelConfiguration(url: store)))
            context.insert(ShapeNoVersionHas())
            try context.save()
        }

        let model = AppModel(configuration: configuration(store: store))
        #expect(model.storeProblem == .matchesNoVersion)
        #expect(model.storeCouldNotOpen)  // the alert offering to start over
        #expect(model.container.configurations.first?.isStoredInMemoryOnly == true)
        #expect(model.containerGeneration == 0)
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")

        await model.startOverWithNewSavedData()
        #expect(model.containerGeneration == 1)  // the views are made again on the new one
        #expect(model.storeProblem == nil)
        #expect(!model.storeCouldNotOpen)
        #expect(model.container.configurations.first?.isStoredInMemoryOnly == false)
        #expect(FileManager.default.fileExists(atPath: TerminatorStore.setAsideURL(for: store).path(percentEncoded: false)))

        // The new saved data refilled from the server, through the new engine, and is on disk:
        // it opens again, as at the next launch.
        #expect(try activityCount(in: model.container) > 0)
        let reopened = TerminatorStore.makeAppContainer(inMemory: false, at: store)
        #expect(reopened.problem == nil)
        #expect(try activityCount(in: reopened.container) > 0)
    }

    @Test func savedDataLockedUntilTheFirstUnlockIsWaitedFor() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // A file that can't be read stands in for one that's locked.
        let store = folder.appending(path: "Terminator.store")
        try Data("locked".utf8).write(to: store)
        let unlock = AsyncStream<Void>.makeStream()
        let locked = ProtectedData(becameAvailable: { for await _ in unlock.stream { return } })

        let model = AppModel(configuration: configuration(store: store, protectedData: locked))
        #expect(model.storeProblem == .unreadable)
        #expect(model.waitsForUnlock)
        #expect(!model.storeCouldNotOpen)  // no alert: it isn't lasting

        let starting = Task { await model.start() }
        // The phone is unlocked: the file can be read now (here, it's replaced by none, so a new
        // store is made), and the start goes on with it on disk.
        try FileManager.default.removeItem(at: store)
        unlock.continuation.yield()
        await starting.value
        #expect(model.containerGeneration == 1)
        #expect(!model.waitsForUnlock)
        #expect(model.storeProblem == nil)
        #expect(model.container.configurations.first?.isStoredInMemoryOnly == false)
        #expect(model.phase == .loggedOut)
    }

    @Test func savedDataUnreadableAtLaunchButReadableByTheStartIsOpenedAgain() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = folder.appending(path: "Terminator.store")
        try Data("locked".utf8).write(to: store)
        // The phone is unlocked (the wait returns at once), as if it was unlocked while the
        // store was being opened: the file couldn't be read then, but it can by the start.
        let unlocked = ProtectedData(becameAvailable: {})

        let model = AppModel(configuration: configuration(store: store, protectedData: unlocked))
        #expect(model.storeProblem == .unreadable)
        try FileManager.default.removeItem(at: store)  // readable now
        await model.start()
        #expect(model.storeProblem == nil)
        #expect(model.container.configurations.first?.isStoredInMemoryOnly == false)
    }

    @Test func startingOverTwiceAtOnceStartsOverOnce() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = folder.appending(path: "Terminator.store")
        do {
            let context = ModelContext(try ModelContainer(for: ShapeNoVersionHas.self, configurations: ModelConfiguration(url: store)))
            context.insert(ShapeNoVersionHas())
            try context.save()
        }
        let model = AppModel(configuration: configuration(store: store))
        await model.start()

        // As from two windows' alerts: the second finds one under way and does nothing.
        async let first: Void = model.startOverWithNewSavedData()
        async let second: Void = model.startOverWithNewSavedData()
        _ = await (first, second)
        #expect(model.containerGeneration == 1)
        // The copy set aside is still the unreadable store, not the new one.
        #expect(TerminatorStore.makeAppContainer(inMemory: false, at: TerminatorStore.setAsideURL(for: store)).problem == .matchesNoVersion)
        #expect(TerminatorStore.makeAppContainer(inMemory: false, at: store).problem == nil)
    }

    @Test func savedDataThatStaysUnreadableRunsFromMemoryAfterOneMoreTry() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = folder.appending(path: "Terminator.store")
        try Data("not a store".utf8).write(to: store)
        let unlocked = ProtectedData(becameAvailable: {})

        // A damaged file: it can't be read with the phone unlocked either.
        let model = AppModel(configuration: configuration(store: store, protectedData: unlocked))
        #expect(model.storeProblem == .unreadable)
        await model.start()
        #expect(model.storeProblem == .unreadable)
        #expect(!model.waitsForUnlock)
        #expect(!model.storeCouldNotOpen)  // no alert: a later launch may open it
        #expect(model.phase == .loggedOut)
        #expect(model.container.configurations.first?.isStoredInMemoryOnly == true)
    }
}

import Foundation
import SwiftData
import TerminatorKit
import Testing
@testable import Terminator

/// Settings › Developer's "Break saved data": the next launch finds saved data no version
/// matches, as a real one would be, and it's refused while changes wait to be sent.
extension AppModelTests {
    private func onDisk(_ store: URL, defaults: UserDefaults) -> AppConfiguration {
        var configuration = AppConfiguration.fake(server: server)
        configuration.inMemoryStore = false
        configuration.storeURL = store
        configuration.developerDefaults = defaults
        return configuration
    }

    @Test func breakingSavedDataShowsStartOverAtTheNextLaunchOnce() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = folder.appending(path: "Terminator.store")
        let defaults = try #require(UserDefaults(suiteName: "break-\(UUID().uuidString)"))

        do {
            let model = AppModel(configuration: onDisk(store, defaults: defaults))
            #expect(model.storeProblem == nil)
            await model.start()
            try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
            try await model.askToBreakSavedData(defaults: defaults)
        }

        // The next launch: the saved data matches no version, and the alert offers to start over.
        let next = AppModel(configuration: onDisk(store, defaults: defaults))
        #expect(next.storeProblem == .matchesNoVersion)
        #expect(next.storeCouldNotOpen)
        await next.start()
        await next.startOverWithNewSavedData()
        #expect(next.storeProblem == nil)

        // Once only: the launch after opens the new saved data.
        #expect(AppModel(configuration: onDisk(store, defaults: defaults)).storeProblem == nil)
    }

    @Test func breakingSavedDataIsRefusedWhileChangesWait() async throws {
        let defaults = try #require(UserDefaults(suiteName: "break-\(UUID().uuidString)"))
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        server.isOffline = true
        try await model.setPreferences(PreferencesUpdate(units: "imperial"))

        await #expect(throws: AppModel.BreakRefusal.changesWaiting(1)) {
            try await model.askToBreakSavedData(defaults: defaults)
        }
        #expect(!TerminatorStore.breakIsAsked(defaults: defaults))
    }

    /// A launch that can't make the break (the phone still locked: here, a folder it can't write
    /// in) makes it when the store is opened again after the unlock, in the same launch.
    @Test func aBreakTheLockStoppedIsMadeWhenTheStoreOpensAfterTheUnlock() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path(percentEncoded: false))
            try? FileManager.default.removeItem(at: folder)
        }
        let store = folder.appending(path: "Terminator.store")
        try Data("locked".utf8).write(to: store)
        let defaults = try #require(UserDefaults(suiteName: "break-\(UUID().uuidString)"))
        TerminatorStore.askToBreak(defaults: defaults)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path(percentEncoded: false))

        var configuration = onDisk(store, defaults: defaults)
        configuration.protectedData = ProtectedData(becameAvailable: {})
        let model = AppModel(configuration: configuration)
        #expect(model.storeProblem == .unreadable)
        #expect(TerminatorStore.breakIsAsked(defaults: defaults))  // not made yet

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path(percentEncoded: false))
        await model.start()
        #expect(model.storeProblem == .matchesNoVersion)
        #expect(model.storeCouldNotOpen)  // the alert offering to start over
        #expect(!TerminatorStore.breakIsAsked(defaults: defaults))
    }
}

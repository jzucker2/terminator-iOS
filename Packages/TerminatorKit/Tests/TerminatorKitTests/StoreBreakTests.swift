import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

extension StoreSuites {
    /// Settings › Developer's "Break saved data": asked for, made once at the next launch, and
    /// then the store matches no version, as a real one would.
    @Suite("Breaking saved data for testing", .serialized)
    struct StoreBreakTests {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let defaults = UserDefaults(suiteName: "StoreBreakTests-\(UUID().uuidString)")!

        var store: URL { folder.appending(path: "Terminator.store") }

        /// A store of the current shape on disk, holding something, as the app's would.
        func savedStore() throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let context = ModelContext(try TerminatorStore.makeContainer(url: store))
            context.insert(SyncIssue(message: "Saved before the break"))
            try context.save()
        }

        @Test func notAskedItLeavesTheStoreAlone() throws {
            defer { try? FileManager.default.removeItem(at: folder) }
            try savedStore()
            #expect(TerminatorStore.breakIfAsked(defaults: defaults, at: store) == .notBroken)
            #expect(TerminatorStore.makeAppContainer(inMemory: false, at: store).problem == nil)
        }

        @Test func askedItBreaksTheStoreOnceAndItMatchesNoVersion() throws {
            defer { try? FileManager.default.removeItem(at: folder) }
            try savedStore()
            TerminatorStore.askToBreak(defaults: defaults)
            #expect(TerminatorStore.breakIsAsked(defaults: defaults))

            #expect(TerminatorStore.breakIfAsked(defaults: defaults, at: store) == .broke)
            #expect(!TerminatorStore.breakIsAsked(defaults: defaults))  // once only
            #expect(TerminatorStore.makeAppContainer(inMemory: false, at: store).problem == .matchesNoVersion)

            // Starting over opens a new one of the current shape.
            _ = try TerminatorStore.startOver(at: store)
            #expect(TerminatorStore.makeAppContainer(inMemory: false, at: store).problem == nil)
        }

        @Test func aChangeQueuedAfterTheAskStopsTheBreak() throws {
            defer { try? FileManager.default.removeItem(at: folder) }
            try savedStore()
            TerminatorStore.askToBreak(defaults: defaults)
            do {
                // Queued after the ask: offline, before the next launch.
                let context = ModelContext(try TerminatorStore.makeContainer(url: store))
                context.insert(try PendingOperation(operation: .deleteDay(day: DayKey(rawValue: "2026-12-18")!)))
                try context.save()
            }
            #expect(TerminatorStore.breakIfAsked(defaults: defaults, at: store) == .refusedChangesWaiting)
            #expect(!TerminatorStore.breakIsAsked(defaults: defaults))  // forgotten: ask again once sent
            let opened = TerminatorStore.makeAppContainer(inMemory: false, at: store)
            #expect(opened.problem == nil)
            #expect(try ModelContext(opened.container).fetchCount(FetchDescriptor<PendingOperation>()) == 1)
        }

        @Test func aStoreNotThereYetIsBrokenToo() throws {
            defer { try? FileManager.default.removeItem(at: folder) }
            TerminatorStore.askToBreak(defaults: defaults)
            #expect(TerminatorStore.breakIfAsked(defaults: defaults, at: store) == .broke)
            #expect(TerminatorStore.makeAppContainer(inMemory: false, at: store).problem == .matchesNoVersion)
        }
    }
}

import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// A model no schema version has, to make a store none of them matches.
@Model final class UnknownShape {
    var value = 0
    init() {}
}

extension StoreSuites {
    @Suite("Opening the app's store") struct AppContainerTests {
        @Test func saysWhetherAStoreMatchesNoVersionOrCouldntBeRead() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }

            // A new store opens, and again after saving.
            let good = folder.appending(path: "Good.store")
            #expect(TerminatorStore.makeAppContainer(inMemory: false, at: good).problem == nil)
            #expect(TerminatorStore.makeAppContainer(inMemory: false, at: good).problem == nil)

            // One of a shape no version matches can't be opened: the app runs from memory, says
            // why, and leaves the file as it is.
            let unknown = folder.appending(path: "Unknown.store")
            do {
                let context = ModelContext(try ModelContainer(
                    for: UnknownShape.self, configurations: ModelConfiguration(url: unknown)
                ))
                context.insert(UnknownShape())
                try context.save()
            }
            let opened = TerminatorStore.makeAppContainer(inMemory: false, at: unknown)
            #expect(opened.problem == .matchesNoVersion)
            #expect(opened.container.configurations.first?.isStoredInMemoryOnly == true)
            #expect(FileManager.default.fileExists(atPath: unknown.path))

            // A store of a known version matches one, and a file that can't be read (here, not
            // a store at all, as a locked one can't be read) isn't taken for one that matches
            // none: it's one a later try may open.
            #expect(!TerminatorStore.storeMatchesNoVersion(at: good))
            let locked = folder.appending(path: "Locked.store")
            try Data("not a store".utf8).write(to: locked)
            let fallback = TerminatorStore.makeAppContainer(inMemory: false, at: locked)
            #expect(fallback.container.configurations.first?.isStoredInMemoryOnly == true)
            #expect(fallback.problem == .unreadable)
        }

        @Test func startingOverSetsTheStoreAsideAndOpensANewOne() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let store = folder.appending(path: "Terminator.store")
            let aside = TerminatorStore.setAsideURL(for: store)
            #expect(aside.lastPathComponent == "Terminator.unreadable.store")

            func saveUnknownShape() throws {
                let context = ModelContext(try ModelContainer(
                    for: UnknownShape.self, configurations: ModelConfiguration(url: store)
                ))
                context.insert(UnknownShape())
                try context.save()
            }
            try saveUnknownShape()
            #expect(TerminatorStore.makeAppContainer(inMemory: false, at: store).problem == .matchesNoVersion)

            // A new store on disk in its place, which saves and opens again; the old one aside.
            let container = try TerminatorStore.startOver(at: store)
            #expect(container.configurations.first?.isStoredInMemoryOnly == false)
            let context = ModelContext(container)
            context.insert(try PendingOperation(operation: .renameActivity(activityID: UUID(), name: "Lunch Run", onStrava: false)))
            try context.save()
            #expect(TerminatorStore.makeAppContainer(inMemory: false, at: store).problem == nil)
            #expect(TerminatorStore.storeMatchesNoVersion(at: aside))

            // Starting over again replaces the copy set aside before (here, with the good store
            // just made): only the latest is kept.
            _ = try TerminatorStore.startOver(at: store)
            #expect(!TerminatorStore.storeMatchesNoVersion(at: aside))
            let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
            #expect(kept.filter { $0.contains("unreadable") }.allSatisfy { $0.hasPrefix("Terminator.unreadable.store") })
        }
    }
}

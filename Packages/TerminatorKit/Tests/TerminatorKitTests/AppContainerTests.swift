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
        @Test func aStoreNoVersionMatchesFallsBackToMemoryAndSaysSo() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }

            // A new store opens, and again after saving.
            let good = folder.appending(path: "Good.store")
            #expect(!TerminatorStore.makeAppContainer(inMemory: false, at: good).couldNotOpen)
            #expect(!TerminatorStore.makeAppContainer(inMemory: false, at: good).couldNotOpen)

            // One of a shape no version matches can't be opened: the app runs from memory and
            // says so, and leaves the file as it is.
            let unknown = folder.appending(path: "Unknown.store")
            do {
                let context = ModelContext(try ModelContainer(
                    for: UnknownShape.self, configurations: ModelConfiguration(url: unknown)
                ))
                context.insert(UnknownShape())
                try context.save()
            }
            let opened = TerminatorStore.makeAppContainer(inMemory: false, at: unknown)
            #expect(opened.couldNotOpen)
            #expect(opened.container.configurations.first?.isStoredInMemoryOnly == true)
            #expect(FileManager.default.fileExists(atPath: unknown.path))
        }
    }
}

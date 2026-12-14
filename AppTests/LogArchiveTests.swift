import Foundation
import Testing
@testable import Terminator

/// The logs kept for "the launch before", each launch played by a new archive on one folder.
@Suite("LogArchive")
struct LogArchiveTests {
    let folder = URL.temporaryDirectory.appending(path: "LogArchiveTests-\(UUID().uuidString)")

    @Test func theFirstLaunchHasNoLaunchBefore() async {
        #expect(await LogArchive(folder: folder).earlierLaunch() == nil)
    }

    @Test func whatALaunchSavedIsTheNextOnesLaunchBefore() async throws {
        let first = LogArchive(folder: folder)
        await first.startLaunch()
        await first.saveThisLaunch()

        let earlier = try #require(await LogArchive(folder: folder).earlierLaunch())
        #expect(earlier.hasPrefix("(That launch began "))
    }

    @Test func aLaunchThatSavedNothingLeavesNoLaunchBefore() async {
        let first = LogArchive(folder: folder)
        await first.startLaunch()
        await first.saveThisLaunch()
        await LogArchive(folder: folder).startLaunch()  // never went to the background

        // Not the first launch's logs, which are two launches old now.
        #expect(await LogArchive(folder: folder).earlierLaunch() == nil)
    }
}

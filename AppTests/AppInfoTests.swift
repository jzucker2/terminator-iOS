import Foundation
import Testing
@testable import Terminator

/// The addresses About and Developer open: the app's docs site (docs.yml publishes it), its
/// roadmap page there, the server's docs, and the release notes on GitHub.
@MainActor
struct AppInfoTests {
    @Test func theDocsLinksOpenTheSitesPages() {
        #expect(AppInfo.docsSite.absoluteString == "https://jzucker2.github.io/terminator-iOS/")
        #expect(AppInfo.roadmap.absoluteString == "https://jzucker2.github.io/terminator-iOS/roadmap.html")
        #expect(AppInfo.serverDocs.absoluteString == "https://jzucker2.github.io/terminator/")
    }

    @Test func whatsNewOpensThisVersionsRelease() {
        #expect(AppInfo.releaseNotes.absoluteString
            == "https://github.com/jzucker2/terminator-iOS/releases/tag/v\(AppInfo.version)")
    }
}

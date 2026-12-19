import Foundation
import SwiftData
import TerminatorKit
import Testing
@testable import Terminator

/// The web app's "Open in the app" links (the server's 0.75.0), an injury's course opening an
/// activity, and "Open on the server" hidden when the server has no web app.
extension AppModelTests {
    private func loggedIn() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
    }

    private func link(_ page: String, server: String = "http://localhost:8847", version: Int = 1) -> URL {
        var components = URLComponents(string: "terminator://open")!
        components.queryItems = [
            .init(name: "v", value: "\(version)"), .init(name: "server", value: server), .init(name: "page", value: page)
        ]
        return components.url!
    }

    /// Each page opens its screen: a cached activity on Activities, an injury and gear on Profile,
    /// measurements on Health, the rotation on Home and Totals over Activities.
    @Test func eachLinkOpensItsScreen() async throws {
        try await loggedIn()
        let activity = server.withState { $0.activities[0].id }
        await model.open(link("activities/\(activity.uuidString.lowercased())"))
        #expect(model.selectedTab == .activities && model.selectedActivityID == activity)
        #expect(!server.requests.contains("GET activities/\(activity.uuidString.lowercased())"))  // cached: not read

        let injury = UUID()
        await model.open(link("injuries/\(injury.uuidString.lowercased())"))
        #expect(model.selectedTab == .profile && model.openedInjuryID == injury)

        await model.open(link("gear/g12345"))
        #expect(model.selectedTab == .profile && model.openedGearID == "g12345" && model.openedInjuryID == nil)

        await model.open(link("measurements"))
        #expect(model.selectedTab == .health)
        await model.open(link("rotation"))
        #expect(model.selectedTab == .home)
        await model.open(link("totals"))
        #expect(model.selectedTab == .activities && model.showsTotals)
        #expect(model.notice == nil)
    }

    /// An activity older than the cache is read from the server and stored, then opens.
    @Test func anActivityNotCachedIsReadFromTheServer() async throws {
        try await loggedIn()
        let old = server.withState { state in
            var old = state.activities[0]
            old.id = UUID()
            old.startDate = .now - 86400 * 3000
            state.activities.append(old)
            return old.id
        }
        await model.open(link("activities/\(old.uuidString.lowercased())"))
        #expect(server.requests.contains("GET activities/\(old.uuidString.lowercased())"))
        #expect(model.selectedActivityID == old && model.openingActivityID == nil)
        let stored = try model.container.mainContext.fetch(FetchDescriptor<CachedActivity>(predicate: #Predicate { $0.remoteID == old }))
        #expect(stored.count == 1)
    }

    /// One the server no longer has says so, and nothing stays selected.
    @Test func anActivityGoneFromTheServerSaysSo() async throws {
        try await loggedIn()
        await model.openActivity(UUID())
        #expect(model.selectedActivityID == nil && model.openingActivityID == nil)
        #expect(model.notice?.contains("isn't on the server") == true)
    }

    /// A link for another server, a newer version, or a page without a screen opens nothing.
    @Test func aLinkThatCantOpenSaysWhy() async throws {
        try await loggedIn()
        await model.open(link("totals", server: "https://other.example.com"))
        #expect(model.notice?.contains("other.example.com") == true && !model.showsTotals)
        model.notice = nil
        await model.open(link("totals", version: 2))
        #expect(model.notice?.contains("Update the app") == true && !model.showsTotals)
        model.notice = nil
        await model.open(link("settings"))
        #expect(model.notice?.contains("no screen") == true)
    }

    /// Logged out, a link says to log in first; it doesn't log in or open anything.
    @Test func aLinkWhileLoggedOutAsksToLogIn() async {
        await model.start()
        await model.open(link("totals"))
        #expect(model.phase == .loggedOut && model.loginMessage?.contains("Log in") == true)
    }

    /// `web_app` false hides "Open on the server"; a log out forgets it, for the next server.
    @Test func aServerWithoutItsWebAppHidesItsLinks() async throws {
        UserDefaults.standard.removeObject(forKey: AppModel.webAppKey)
        defer { UserDefaults.standard.removeObject(forKey: AppModel.webAppKey) }
        server.withState { $0.webApp = false }
        try await loggedIn()
        await model.loadClientConfig()
        #expect(!model.serverHasWebApp)
        await model.logOut()
        #expect(model.serverHasWebApp)
    }
}

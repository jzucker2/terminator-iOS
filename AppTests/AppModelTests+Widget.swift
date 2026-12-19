import Foundation
import TerminatorKit
import Testing
@testable import Terminator

/// The widget's snapshot: written after a sync, gone at log out, and its tap opening Home.
extension AppModelTests {
    /// A model like the suite's that writes the widget's snapshot to `url`.
    private func widgetModel(url: URL) async throws -> AppModel {
        var configuration = AppConfiguration.fake(server: server)
        configuration.widgetSnapshotURL = url
        let model = AppModel(configuration: configuration)
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        return model
    }

    @Test func aSyncWritesTheWidgetsSnapshotAndALogOutDeletesIt() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "widget-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let model = try await widgetModel(url: url)
        await model.refresh()
        let snapshot = try #require(WidgetSnapshot.read(from: url))
        #expect(snapshot.stepGoal == server.withState { $0.user.dailyStepGoal })
        #expect(snapshot.isToday(.now))

        await model.logOut()
        #expect(WidgetSnapshot.read(from: url) == nil)
        await model.updateWidget()  // logged out: writes nothing
        #expect(WidgetSnapshot.read(from: url) == nil)
    }

    @Test func theWidgetsTapOpensHome() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        model.selectedTab = .activities
        model.showsRecords = true  // a sheet over every tab, which would hide Home
        await model.open(URL(string: "terminator://home")!)
        #expect(model.selectedTab == .home)
        #expect(!model.showsRecords)
        #expect(model.notice == nil)  // not read as a broken login link
    }
}

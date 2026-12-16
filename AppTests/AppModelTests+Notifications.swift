import Foundation
import TerminatorKit
import Testing
@testable import Terminator

/// Settings › Notifications' switches for each kind, read from the server and changed there.
extension AppModelTests {
    @Test func eachKindOfNotificationIsReadAndSwitchedOnTheServer() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let kinds = try #require(try await model.notificationKinds())
        #expect(kinds.allSatisfy { $0.isOn })
        let shoes = kinds.first { $0.kind == .runShoes }
        #expect(shoes?.lastSent != nil)  // the fake server sent one
        let changed = try await model.setNotifications(.yoga, on: false)
        #expect(changed?.first { $0.kind == .yoga }?.isOn == false)
        #expect(server.withState { $0.user.notifyYoga } == false)
        server.withState { $0.user.notifyRunShoes = nil }  // as a server older than 0.51.0
        #expect(try await model.notificationKinds() == nil)
    }
}

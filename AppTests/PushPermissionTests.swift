import Testing
import UserNotifications

@testable import Terminator

struct PushPermissionTests {
    @Test("Settings asks, sends to iOS Settings, or shows the switches", arguments: [
        (UNAuthorizationStatus.notDetermined, PushPermission.notAsked),
        (.denied, .denied),
        (.authorized, .allowed),
        (.provisional, .allowed),
        (.ephemeral, .allowed)
    ])
    func followsWhatIOSAllows(status: UNAuthorizationStatus, permission: PushPermission) {
        #expect(PushPermission(status) == permission)
    }

    @Test func registersWhenTurnedOnWhileWatching() {
        #expect(PushPermission.becameAllowed(from: .denied, to: .allowed))
        #expect(PushPermission.becameAllowed(from: .notAsked, to: .allowed))
        #expect(!PushPermission.becameAllowed(from: nil, to: .allowed))  // launch registered
        #expect(!PushPermission.becameAllowed(from: .allowed, to: .allowed))
        #expect(!PushPermission.becameAllowed(from: .notAsked, to: .denied))
    }
}

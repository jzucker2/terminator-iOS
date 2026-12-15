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
}

import TerminatorKit
import UIKit

// What this phone says of itself to the server.
extension AppModel {
    func deviceInfo() -> DeviceInfo {
        DeviceInfo(
            name: UIDevice.current.name, appVersion: Self.appVersion,
            pushToken: PushRegistrar.lastToken, pushSandbox: PushRegistrar.isSandbox,
            // This install's id, so a login retried after a lost answer gets the same device back.
            // Apple's own: kept while any of the developer's apps stays installed. Nil only
            // briefly after a restart, before the first unlock, when a login then goes without.
            clientID: UIDevice.current.identifierForVendor?.uuidString
        )
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(version) (\(build))"
    }
}

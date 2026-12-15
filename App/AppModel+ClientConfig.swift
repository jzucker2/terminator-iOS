import Foundation
import TerminatorKit

extension AppModel {
    /// Reads the server's feature switches (`GET /client-config`, its 0.46.0) as defaults for
    /// those in Settings › Developer: what's set on this phone still wins (``FeatureFlag``). If
    /// the server can't be reached, what it said last stays. A server from before 0.46.0
    /// answers 404 and sets nothing, so the app's defaults apply.
    func loadClientConfig() async {
        guard phase == .loggedIn else { return }
        let actionsBefore = FeatureFlag.notificationActions.isEnabled()
        do {
            let config = try await api.send(API.clientConfig())
            FeatureFlag.applyServer(config.features)
        } catch APIError.http(status: 404, _) {
            FeatureFlag.forgetServer()
        } catch {
            return  // offline or failing: keep what it said last
        }
        // The notification categories say whether actions are on (the extension reads them).
        if usesPush, FeatureFlag.notificationActions.isEnabled() != actionsBefore {
            PushRegistrar.registerCategories()
        }
    }
}

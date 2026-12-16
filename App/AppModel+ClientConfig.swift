import Foundation
import TerminatorKit

extension AppModel {
    /// Reads the server's feature switches (`GET /client-config`, its 0.46.0) as defaults for
    /// those in Settings › Developer: what's set on this phone still wins (``FeatureFlag``). If
    /// the server can't be reached, what it said last stays. A server from before 0.46.0
    /// answers 404 and sets nothing, so the app's defaults apply.
    func loadClientConfig() async {
        guard phase == .loggedIn else { return }
        let session = sessionNumber
        let answer: ClientFeatures?
        do {
            answer = try await api.send(API.clientConfig()).features
        } catch APIError.http(status: 404, _) {
            answer = nil
        } catch {
            return  // offline or failing: keep what it said last
        }
        // An answer for a session that has ended (logged out, or out and in again) is stale:
        // applied now, it would bring back switches the log out forgot.
        guard phase == .loggedIn, sessionNumber == session else { return }
        if let answer {
            FeatureFlag.applyServer(answer)
        } else {
            FeatureFlag.forgetServer()
        }
        applyFeatureSwitches()
        // Observers started while Health sync was off; starting them again is harmless.
        await startHealthObservers()
    }

    /// Reads the user's name presets (`GET /users/me/name-presets`) for the Rename sheet. Offline
    /// or failing, the last answer stays; an answer for a session that has ended is dropped.
    func loadNamePresets() async {
        guard phase == .loggedIn else { return }
        let session = sessionNumber
        guard let presets = try? await api.send(API.namePresets()),
              phase == .loggedIn, sessionNumber == session else { return }
        namePresets = presets
    }

    /// Makes what's running match the switches, after they change without a relaunch.
    func applyFeatureSwitches() {
        readHealthState()
        // The notification categories say whether actions are on (the extension reads them).
        if usesPush { PushRegistrar.registerCategoriesIfChanged() }
    }
}

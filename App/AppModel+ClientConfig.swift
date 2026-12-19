import Foundation
import TerminatorKit

extension AppModel {
    /// Reads the server's feature switches (`GET /client-config`, its 0.46.0) as defaults for
    /// those in Settings › Developer: what's set on this phone still wins (``FeatureFlag``). If
    /// the server can't be reached, what it said last stays.
    func loadClientConfig() async {
        guard phase == .loggedIn else { return }
        let session = sessionNumber
        // Offline or failing: keep what it said last.
        guard let answer = try? await api.send(API.clientConfig()),
              // An answer for a session that has ended (logged out, or out and in again) is
              // stale: applied now, it would bring back switches the log out forgot.
              phase == .loggedIn, sessionNumber == session else { return }
        // A server older than 0.75.0 doesn't say whether it has its web app: the links show.
        serverHasWebApp = answer.webApp ?? true
        UserDefaults.standard.set(serverHasWebApp, forKey: Self.webAppKey)
        FeatureFlag.applyServer(answer.features)
        applyFeatureSwitches()
        // Observers started while Health sync was off; starting them again is harmless.
        await startHealthObservers()
    }

    /// Reads the user's name presets (`GET /users/me/name-presets`) for the Rename sheet. Offline
    /// or failing, the last answer stays; an answer for a session that has ended is dropped.
    func loadNamePresets() async {
        guard phase == .loggedIn else { return }
        let session = sessionNumber
        let changes = namePresetsChanges
        guard let presets = try? await api.send(API.namePresets()),
              phase == .loggedIn, sessionNumber == session, namePresetsChanges == changes else { return }
        namePresets = presets
    }

    /// Makes what's running match the switches, after they change without a relaunch.
    func applyFeatureSwitches() {
        readHealthState()
        // The notification categories say whether actions are on (the extension reads them).
        if usesPush { PushRegistrar.registerCategoriesIfChanged() }
    }
}

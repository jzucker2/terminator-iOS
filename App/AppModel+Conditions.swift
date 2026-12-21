import Foundation
import TerminatorKit

/// Weather and air quality (the server's 0.84.0, terminator-iOS#67): each activity's from every
/// source the server asked, on its page; the three switches that turn the lookups on, in
/// Settings, through the outbox like any preference; and "Look up missing".
extension AppModel {
    /// Where the server's last `conditions` (`GET /client-config`, its 0.86.0) is kept, as JSON:
    /// Settings shows only the sources it has set up. Forgotten at log out, as the next server
    /// may have others; until it answers, Settings shows all three.
    static let conditionsKey = "server.conditions"

    /// Reads an activity's weather and air quality and keeps the answer on it, so its page shows
    /// them offline too. They aren't in a pull (`GET /changes`), and the server looks them up
    /// after the activity syncs, so the page reads them each time it opens. Offline, or failing,
    /// what's kept stays.
    func loadConditions(_ activityID: UUID) async {
        guard phase == .loggedIn, !isOffline, let store = engine?.store else { return }
        let session = sessionNumber
        guard let conditions = try? await api.send(API.activityConditions(activityID)),
              // Logged out meanwhile: the answer is the last user's.
              session == sessionNumber else { return }
        try? await store.applyConditions(conditions, to: activityID)
    }

    /// Asks the server to look up what's missing for recent outdoor activities (online only),
    /// and says what came of it.
    func lookUpMissingConditions() async -> String {
        do {
            let job = try await api.send(API.lookUpMissingConditions())
            return job.alreadyQueued
                ? "Already looking them up. Each activity shows them once found."
                : "Looking them up. Each activity shows them once found; older ones take longer."
        } catch {
            return error.localizedDescription
        }
    }

    /// Keeps the server's `conditions` for Settings.
    static func keepConditions(_ conditions: ClientConditions) {
        UserDefaults.standard.set(try? JSONCoding.makeEncoder().encode(conditions), forKey: conditionsKey)
    }

    /// What the server said it offers, from `data` as kept; nil before its first answer.
    static func offeredConditions(_ data: Data?) -> ClientConditions? {
        data.flatMap { try? JSONCoding.makeDecoder().decode(ClientConditions.self, from: $0) }
    }

    /// What log out forgets of the server's answers: the next server may set its switches
    /// differently, have its web app or not, and offer other sources.
    static func forgetServerAnswers() {
        FeatureFlag.forgetServer()
        UserDefaults.standard.removeObject(forKey: webAppKey)
        UserDefaults.standard.removeObject(forKey: conditionsKey)
    }
}

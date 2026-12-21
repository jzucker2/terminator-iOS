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
    /// then follows its job, which ends once it has queued the lookups (not once they're done),
    /// to say what it queued. What Settings shows is ``conditionsLookup``, kept here so it's
    /// still there after leaving Settings; logging out forgets it.
    func lookUpMissingConditions() async {
        let session = sessionNumber
        conditionsLookup = ConditionsLookupState(running: true)
        let job: ConditionsLookupQueued
        do {
            job = try await api.send(API.lookUpMissingConditions())
        } catch {
            guard session == sessionNumber else { return }
            conditionsLookup = ConditionsLookupState(message: error.localizedDescription)
            return
        }
        guard session == sessionNumber else { return }
        conditionsLookup?.message = job.alreadyQueued
            ? "Already looking them up. Each activity shows them once found."
            : "Looking them up. Each activity shows them once found; older ones take longer."
        let said = await followLookup(job.jobID, session: session)
        guard session == sessionNumber else { return }
        if let said { conditionsLookup?.message = said }
        conditionsLookup?.running = false
    }

    /// What the job came to: what it queued, or why it failed; nil if it's still waiting after
    /// a minute or so, or gone (what was said already stands).
    private func followLookup(_ jobID: String, session: Int) async -> String? {
        for _ in 0..<lookupPolls {
            do {
                try await Task.sleep(for: lookupPollInterval)
            } catch {
                return nil
            }
            guard session == sessionNumber else { return nil }
            let status: JobStatusDTO
            do {
                status = try await api.send(API.job(jobID))
            } catch APIError.http(status: 404, _) {
                return nil
            } catch {
                continue  // offline or a hiccup: ask again at the next turn
            }
            switch status.status {
            case "finished":
                return status.lookup?.message
            case "failed", "stopped", "canceled":
                return "Couldn't look them up: \(status.error ?? "the server's job stopped"). Try again later."
            default:
                continue
            }
        }
        return nil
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

/// Where "Look up missing weather and air quality" stands, for Settings.
struct ConditionsLookupState: Equatable {
    /// Being asked for, or its job followed: the button waits.
    var running = false
    var message: String?
}

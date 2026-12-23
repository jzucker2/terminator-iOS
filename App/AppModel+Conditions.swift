import Foundation
import TerminatorKit

/// Weather and air quality (the server's 0.84.0, terminator-iOS#67): each activity's from every
/// source the server asked, on its page; the three switches that turn the lookups on, in
/// Settings, through the outbox like any preference; and "Look up missing", followed until its
/// lookups are done (the server's 0.88.0, terminator-iOS#78).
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
    /// then follows it in two steps: its job, which ends once it has queued the lookups, to say
    /// what it queued; then the lookups themselves (the server's 0.88.0), to say how far they've
    /// got and, once done, what they found. What Settings shows is ``conditionsLookup``, kept
    /// here so it's still there after leaving Settings; logging out forgets it.
    func lookUpMissingConditions() async {
        guard conditionsLookup?.running != true else { return }  // tapped twice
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
        switch await followLookup(job.jobID, session: session) {
        case .failed(let said):
            guard session == sessionNumber else { return }
            conditionsLookup?.message = said
        case .queued(let said):
            guard session == sessionNumber else { return }
            if let said { conditionsLookup?.message = said }
            await followLookups(session: session)
        }
        guard session == sessionNumber else { return }
        conditionsLookup?.running = false
    }

    /// Picks up lookups still under way when Settings opens: those of a press made before the
    /// app opened (or this login began), or those it stopped following here before they were
    /// done ("look back here later"). Followed until done, and then what they found replaces
    /// the line that said to look back. With none followed here, lookups that are done, or no
    /// press at all (`404`), show nothing, since what they found is on each activity and a press
    /// days old would say nothing new.
    func resumeConditionsLookup() async {
        let earlier = conditionsLookup
        guard earlier == nil || earlier?.unfinished == true, earlier?.running != true,
              phase == .loggedIn, !isOffline else { return }
        let session = sessionNumber
        guard let progress = try? await api.send(API.conditionsLookupProgress()), session == sessionNumber,
              conditionsLookup == earlier, earlier != nil || !progress.done else { return }
        conditionsLookup = ConditionsLookupState(running: !progress.done, message: earlier?.message, progress: progress.message)
        guard !progress.done else { return }
        await followLookups(session: session, waitingFirst: true)
        guard session == sessionNumber else { return }
        conditionsLookup?.running = false
    }

    /// What the press's job came to.
    private enum LookupJobEnd {
        /// It queued them: what it queued, or nil when that's unknown (still waiting after a
        /// minute or so, or gone), and what was said already stands.
        case queued(String?)
        /// It failed: why.
        case failed(String)
    }

    private func followLookup(_ jobID: String, session: Int) async -> LookupJobEnd {
        for _ in 0..<lookupPolls {
            do {
                try await Task.sleep(for: lookupPollInterval)
            } catch {
                return .queued(nil)
            }
            guard session == sessionNumber else { return .queued(nil) }
            let status: JobStatusDTO
            do {
                status = try await api.send(API.job(jobID))
            } catch APIError.http(status: 404, _) {
                return .queued(nil)
            } catch {
                continue  // offline or a hiccup: ask again at the next turn
            }
            switch status.status {
            case "finished":
                return .queued(status.lookup?.message)
            case "failed", "stopped", "canceled":
                return .failed("Couldn't look them up: \(status.error ?? "the server's job stopped"). Try again later.")
            default:
                continue
            }
        }
        return .queued(nil)
    }

    /// Follows the lookups until they're done, saying how far they've got, for up to
    /// `lookupProgressPolls` asks (ten minutes): a long history waits on each source's rate,
    /// and Settings then says to look back later. Stops at a `404` (nothing to follow) or a
    /// log out; offline or a hiccup asks again at the next turn. Lookups it stops following
    /// before they're done are marked `unfinished`, so opening Settings again picks them up.
    /// `waitingFirst` when the progress was just asked for.
    private func followLookups(session: Int, waitingFirst: Bool = false) async {
        for turn in 0..<lookupProgressPolls {
            if turn > 0 || waitingFirst {
                do {
                    try await Task.sleep(for: lookupProgressInterval)
                } catch {
                    return
                }
            }
            guard session == sessionNumber else { return }
            let progress: ConditionsLookupProgress
            do {
                progress = try await api.send(API.conditionsLookupProgress())
            } catch APIError.http(status: 404, _) {
                return
            } catch {
                continue
            }
            guard session == sessionNumber else { return }
            conditionsLookup?.progress = progress.message
            if progress.done { return }
        }
        guard session == sessionNumber else { return }
        conditionsLookup?.unfinished = true
        if let progress = conditionsLookup?.progress {
            conditionsLookup?.progress = progress + " The rest go on: look back here later."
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

/// Where "Look up missing weather and air quality" stands, for Settings.
struct ConditionsLookupState: Equatable {
    /// Being asked for, or its job or lookups followed: the button waits.
    var running = false
    /// What the press did: queued, already queued, or why it failed.
    var message: String?
    /// How far its lookups have got, and once done what they found.
    var progress: String?
    /// Its lookups were no longer followed before they were done: opening Settings asks again.
    var unfinished = false
}

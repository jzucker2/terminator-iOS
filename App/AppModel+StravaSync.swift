import Foundation
import TerminatorKit

/// A full Strava sync the user started from Settings: the server pulls every activity from Strava
/// again, as linking Strava does (`POST /strava/sync?full=true`), for when its copy has fallen
/// behind or was changed on Strava's site. It's a job on the server, which the app follows
/// (`GET /jobs/{id}`) while it's open, whatever screen is, and pulls from once it's finished;
/// the server also sends "sync finished" to whoever turned it on.
extension AppModel {
    /// Whether Settings shows the button: to the server's admins only (`GET /users/me`'s
    /// `is_superuser`, the server's 0.71.0), since a full sync can take hours of the Strava
    /// requests every user of the server shares, and the server refuses anyone else one.
    static func mayStartFullStravaSync(_ profile: CachedProfile?) -> Bool {
        profile?.isSuperuser == true
    }

    /// Asks the server for a full sync. One already queued or running is followed instead: the
    /// server answers with it again rather than queueing another, and says whether it gets
    /// everything (`full`, its 0.73.0).
    func startFullStravaSync() async {
        guard stravaSync?.isUnderWay != true else { return }
        let session = sessionNumber
        stravaSync = StravaSyncState(sending: true)
        let state = await askForFullStravaSync()
        guard session == sessionNumber else { return }  // logged out meanwhile
        stravaSync = state
        guard state.jobID != nil else { return }
        stravaSyncFollower?.cancel()
        stravaSyncFollower = Task { await followStravaSync() }
    }

    /// `POST /strava/sync?full=true`, and what Settings is to show of its answer. `again`: asked
    /// by the app itself, after an ordinary update that was under way.
    private func askForFullStravaSync(again: Bool = false) async -> StravaSyncState {
        do {
            let job = try await api.send(API.syncStrava(full: true))
            return StravaSyncState(
                jobID: job.jobID, progress: StravaSyncProgress(status: job.status), full: job.full, askedAgain: again
            )
        } catch APIError.http(status: 403, _) {
            // No longer an admin since the last pull: the next one hides the button.
            return StravaSyncState(message: "Only the server's admins can get everything from Strava again.")
        } catch APIError.http(status: 404, _) {
            return StravaSyncState(message: "No Strava account is linked. Link one in the server's web app, under Settings.")
        } catch {
            return StravaSyncState(message: error.localizedDescription)
        }
    }

    /// Follows the job until it's over, then pulls what changed. When the job was an ordinary
    /// update already under way rather than a full sync (the server queues one sync at a time),
    /// it asks for the full sync again once that's done, once, and follows that. Run by
    /// `startFullStravaSync`, not by Settings, so leaving Settings doesn't stop it; logging out
    /// cancels it. In the background it waits with the app, and coming back pulls anyway.
    func followStravaSync() async {
        let session = sessionNumber
        while let jobID = stravaSync?.jobID, let progress = stravaSync?.progress {
            if progress.isOver {
                guard stravaSync?.asksAgain == true else { return }
                stravaSync?.sending = true
                let again = await askForFullStravaSync(again: true)
                guard session == sessionNumber, stravaSync?.jobID == jobID else { return }
                stravaSync = again
                continue
            }
            do {
                try await Task.sleep(for: stravaSyncPollInterval)
            } catch {
                return  // logged out, or another sync started
            }
            let status: JobStatusDTO?
            do {
                status = try await api.send(API.job(jobID))
            } catch APIError.http(status: 404, _) {
                status = nil
            } catch {
                continue  // offline or a hiccup: ask again at the next turn
            }
            guard session == sessionNumber, stravaSync?.jobID == jobID else { return }
            let next = status.map { StravaSyncProgress(status: $0.status) } ?? .gone
            stravaSync?.progress = next
            if let full = status?.full { stravaSync?.full = full }
            // Gone most likely means finished a while ago: pull either way.
            if next == .finished || next == .gone { await refresh() }
        }
    }
}

/// Where "Get everything from Strava again" stands.
struct StravaSyncState: Equatable {
    var sending = false
    var jobID: String?
    var progress: StravaSyncProgress?
    /// Whether the job followed gets everything, as the server says (nil until it does): false
    /// is an ordinary update that was already under way.
    var full: Bool?
    /// This job was asked for by the app itself, once that update was done.
    var askedAgain = false
    /// Why it couldn't start.
    var message: String?

    /// Being asked for, or on the server and not over: the button waits.
    var isUnderWay: Bool { sending || !(progress?.isOver ?? true) }

    /// What Settings says under the button.
    var text: String? { message ?? progress?.message(full: full, askedAgain: askedAgain) }

    /// An ordinary update that was under way is done: time to ask for everything, unless the app
    /// has already asked again once (it doesn't go on asking while updates keep coming first).
    var asksAgain: Bool {
        full == false && !askedAgain && (progress == .finished || progress == .gone)
    }
}

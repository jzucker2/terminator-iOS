import Foundation
import TerminatorKit

/// A full Strava sync the user started from Settings: the server pulls every activity from Strava
/// again, as linking Strava does (`POST /strava/sync?full=true`), for when its copy has fallen
/// behind or was changed on Strava's site. It's a job on the server, which the app follows
/// (`GET /jobs/{id}`) while it's open, whatever screen is, and pulls from once it's finished;
/// the server also sends "sync finished" to whoever turned it on.
extension AppModel {
    /// Whether Settings shows the button. Only the server's admins should start a full sync (it
    /// can take hours of Strava requests), but `GET /users/me` doesn't say who's an admin yet,
    /// so nobody sees it until the server sends `is_superuser`: terminator#96.
    var mayStartFullStravaSync: Bool { false }

    /// Asks the server for a full sync. One already queued or running is followed instead: the
    /// server answers with it again rather than queueing another.
    func startFullStravaSync() async {
        guard stravaSync?.isUnderWay != true else { return }
        let session = sessionNumber
        stravaSync = StravaSyncState(sending: true)
        let state: StravaSyncState
        do {
            let job = try await api.send(API.syncStrava(full: true))
            state = StravaSyncState(jobID: job.jobID, progress: StravaSyncProgress(status: job.status), joined: job.alreadyQueued)
        } catch APIError.http(status: 404, _) {
            state = StravaSyncState(message: "No Strava account is linked. Link one in the server's web app, under Settings.")
        } catch {
            state = StravaSyncState(message: error.localizedDescription)
        }
        guard session == sessionNumber else { return }  // logged out meanwhile
        stravaSync = state
        guard state.jobID != nil else { return }
        stravaSyncFollower?.cancel()
        stravaSyncFollower = Task { await followStravaSync() }
    }

    /// Follows the job until it's over, then pulls what changed. Run by `startFullStravaSync`, not
    /// by Settings, so leaving Settings doesn't stop it; logging out cancels it. In the
    /// background it waits with the app, and coming back pulls anyway.
    func followStravaSync() async {
        let session = sessionNumber
        while let jobID = stravaSync?.jobID, stravaSync?.progress?.isOver == false {
            do {
                try await Task.sleep(for: stravaSyncPollInterval)
            } catch {
                return  // logged out, or another sync started
            }
            let next: StravaSyncProgress
            do {
                next = StravaSyncProgress(status: try await api.send(API.job(jobID)).status)
            } catch APIError.http(status: 404, _) {
                next = .gone
            } catch {
                continue  // offline or a hiccup: ask again at the next turn
            }
            guard session == sessionNumber, stravaSync?.jobID == jobID else { return }
            stravaSync?.progress = next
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
    /// The server answered with a sync already queued or running, which may not be a full one.
    var joined = false
    /// Why it couldn't start.
    var message: String?

    /// Being asked for, or on the server and not over: the button waits.
    var isUnderWay: Bool { sending || !(progress?.isOver ?? true) }

    /// What Settings says under the button.
    var text: String? { message ?? progress?.message(joined: joined) }
}

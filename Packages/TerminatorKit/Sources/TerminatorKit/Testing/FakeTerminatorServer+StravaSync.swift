import Foundation

// `POST /strava/sync` and `GET /jobs/{id}`, as the server answers them (its routes/strava.py
// `sync` and routes/jobs.py `get_job`), with its words. A sync job moves on one step each time
// it's read (queued, then started, then finished), so a test sees it go through each without
// waiting; `stravaSyncFails` makes it fail instead of finishing. Each says whether it gets
// everything (`full`, the server's 0.73.0): a test queues an ordinary update to see one that
// doesn't.
extension FakeTerminatorServer {
    func routeStravaSync(url: URL, state: inout State) throws -> (Int, Data?) {
        let full = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "full" }?.value == "true"
        // The server's 0.71.0: a full one is its admins' only, refused before anything else.
        if full && !state.user.isSuperuser {
            return (403, try encoder.encode(["detail": "Requires a superuser"]))
        }
        guard state.stravaLinked else {
            return (404, try encoder.encode(["detail": "No Strava account linked"]))
        }
        // One queued or running is answered again, full or not, as the server's `enqueue_once`.
        if let waiting = state.stravaSyncs.last, ["queued", "started"].contains(state.jobs[waiting.jobID]) {
            let job = JobAccepted(
                jobID: waiting.jobID, status: state.jobs[waiting.jobID] ?? "queued", alreadyQueued: true, full: waiting.full
            )
            return (202, try encoder.encode(job))
        }
        let id = "strava-sync-\(state.stravaSyncs.count + 1)"
        state.stravaSyncs.append(FakeStravaSync(jobID: id, full: full))
        state.jobs[id] = "queued"
        return (202, try encoder.encode(JobAccepted(jobID: id, status: "queued", alreadyQueued: false, full: full)))
    }

    func routeJob(_ id: String, state: inout State) throws -> (Int, Data?) {
        guard let status = state.jobs[id] else {
            return (404, try encoder.encode(["detail": "Job not found"]))
        }
        let next: String = switch status {
        case "queued": "started"
        case "started": state.stravaSyncFails ? "failed" : "finished"
        default: status
        }
        state.jobs[id] = next
        let error = status == "failed" ? "StravaError: Strava answered 503" : nil
        // Null for jobs that aren't syncs, as the server's.
        let full = state.stravaSyncs.first { $0.jobID == id }?.full
        // A lookup's result once it's finished, as the server's (null before).
        let lookup = id == state.conditions.lookupJobID && status == "finished" ? state.conditions.lookupResult : nil
        return (200, try encoder.encode(JobStatusDTO(jobID: id, status: status, error: error, full: full, lookup: lookup)))
    }
}

/// A Strava sync the fake server was asked for.
public struct FakeStravaSync: Sendable, Equatable {
    public var jobID: String
    public var full: Bool

    public init(jobID: String, full: Bool) {
        self.jobID = jobID
        self.full = full
    }
}

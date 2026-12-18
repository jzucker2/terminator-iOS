import Foundation

// `POST /strava/sync` and `GET /jobs/{id}`, as the server answers them (its routes/strava.py
// `sync` and routes/jobs.py `get_job`), with its words. A sync job moves on one step each time
// it's read (queued, then started, then finished), so a test sees it go through each without
// waiting; `stravaSyncFails` makes it fail instead of finishing.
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
            let job = JobAccepted(jobID: waiting.jobID, status: state.jobs[waiting.jobID] ?? "queued", alreadyQueued: true)
            return (202, try encoder.encode(job))
        }
        let id = "strava-sync-\(state.stravaSyncs.count + 1)"
        state.stravaSyncs.append(FakeStravaSync(jobID: id, full: full))
        state.jobs[id] = "queued"
        return (202, try encoder.encode(JobAccepted(jobID: id, status: "queued", alreadyQueued: false)))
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
        return (200, try encoder.encode(JobStatusDTO(jobID: id, status: status, error: error)))
    }
}

/// A Strava sync the fake server was asked for.
public struct FakeStravaSync: Sendable, Equatable {
    public var jobID: String
    public var full: Bool
}

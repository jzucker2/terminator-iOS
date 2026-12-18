import Foundation

// `POST /activities/{id}/fetch-details` and `/details-job`, as the server answers them (its
// routes/activities.py `fetch_details` and `queue_details`, the server's 0.68.0), with its words.
extension FakeTerminatorServer {
    func routeDetails(_ id: String, queued: Bool, state: inout State) throws -> (Int, Data?) {
        guard let index = state.activities.firstIndex(where: { $0.id.uuidString.lowercased() == id }) else {
            return (404, try encoder.encode(["detail": "Activity not found"]))
        }
        let activity = state.activities[index]
        if queued {
            guard !state.detailsBooked else {
                return (429, try encoder.encode(["detail": "Background full details are booked for the next two days; try again later"]))
            }
            // One waiting is answered again, as the server's queue does while it hasn't run.
            let waiting = state.detailsJobs.contains(activity.id)
            if !waiting { state.detailsJobs.append(activity.id) }
            return (202, try encoder.encode(JobAccepted(jobID: "details-\(id)", status: "scheduled", alreadyQueued: waiting)))
        }
        guard !state.stravaRateLimited else {
            return (429, try encoder.encode(["detail": "Strava's rate limit is used up; try again later"]))
        }
        state.activities[index].detailsFetchedAt = .now
        return (200, try encoder.encode(Self.served(state.activities[index], state: state)))
    }
}

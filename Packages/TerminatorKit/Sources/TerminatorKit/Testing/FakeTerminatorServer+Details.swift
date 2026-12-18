import Foundation

// `GET /activities/{id}`, `POST /activities/{id}/fetch-details` and `/details-job`, as the server
// answers them (its routes/activities.py `get_activity`, `fetch_details` and `queue_details`), with
// its words. The state's activities keep their `details` as Strava would give them; only these
// routes send them (in `raw`), as the server's do.
extension FakeTerminatorServer {
    func routeActivity(_ id: String, state: State) throws -> (Int, Data?) {
        guard let activity = state.activities.first(where: { $0.id.uuidString.lowercased() == id }) else {
            return (404, try encoder.encode(["detail": "Activity not found"]))
        }
        return (200, try encoder.encode(Self.served(activity, state: state, withDetails: true)))
    }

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
        Self.fillDetails(&state.activities[index], fetchedAt: .now)
        return (200, try encoder.encode(Self.served(state.activities[index], state: state, withDetails: true)))
    }

    /// What fetching an activity's full details gives it: made up from its distance and time.
    static func fillDetails(_ activity: inout ActivityDTO, fetchedAt: Date) {
        activity.detailsFetchedAt = fetchedAt
        let seconds = Double(activity.movingTimeSeconds ?? 0)
        activity.caloriesKcal = activity.caloriesKcal ?? (seconds / 60 * 11).rounded()
        activity.perceivedExertion = activity.perceivedExertion ?? 6
        activity.averageTempC = activity.averageTempC ?? 14.5
        if activity.details?.isEmpty ?? true {
            activity.details = sampleDetails(meters: activity.distanceMeters ?? 0, seconds: seconds)
        }
    }

    /// Laps, splits and best efforts at an even pace, as a device would record them.
    static func sampleDetails(meters: Double, seconds: Double) -> ActivityDetails {
        guard meters > 0, seconds > 0 else { return ActivityDetails() }
        let speed = meters / seconds
        func splits(every length: Double) -> [ActivityDetails.Split] {
            let count = Int((meters / length).rounded(.up))
            return (0..<count).map { index in
                let distance = min(length, meters - Double(index) * length)
                // A little slower uphill, faster down, so the rows differ.
                let rise = index.isMultiple(of: 2) ? 6.0 : -4.0
                return ActivityDetails.Split(
                    split: index + 1, distanceMeters: distance, movingTimeSeconds: (distance / speed).rounded(),
                    elapsedTimeSeconds: (distance / speed).rounded() + 2, averageSpeed: speed,
                    averageHeartrate: 150 + Double(index % 3), elevationDifferenceMeters: rise
                )
            }
        }
        let thirds = (1...3).map { lap in
            ActivityDetails.Lap(
                name: "Lap \(lap)", lapIndex: lap, distanceMeters: meters / 3, movingTimeSeconds: (seconds / 3).rounded(),
                elapsedTimeSeconds: (seconds / 3).rounded() + 20, averageSpeed: speed, averageHeartrate: 140 + Double(lap * 6),
                elevationGainMeters: 12
            )
        }
        let efforts: [(String, Double)] = [
            ("400m", 400), ("1/2 mile", 804.67), ("1K", 1000), ("1 mile", 1609.34), ("5K", 5000), ("10K", 10000)
        ]
        let best = efforts.filter { $0.1 <= meters }.map { name, distance in
            ActivityDetails.BestEffort(
                name: name, distanceMeters: distance, movingTimeSeconds: (distance / speed * 0.97).rounded(),
                elapsedTimeSeconds: (distance / speed * 0.97).rounded(), prRank: name == "5K" ? 1 : nil
            )
        }
        return ActivityDetails(laps: thirds, splitsMetric: splits(every: 1000), splitsStandard: splits(every: 1609.34), bestEfforts: best)
    }
}

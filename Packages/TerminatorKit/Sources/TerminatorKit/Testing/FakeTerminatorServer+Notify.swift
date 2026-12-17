import Foundation

// `POST /activities/{id}/notify`, as the server answers it (its routes/activities.py
// `notify_again` and services/push.py `resend_refusal`), with its words, in its order.
extension FakeTerminatorServer {
    func routeNotifyAgain(_ id: String, state: inout State) throws -> (Int, Data?) {
        guard let activity = state.activities.first(where: { $0.id.uuidString.lowercased() == id }) else {
            return (404, try encoder.encode(["detail": "Activity not found"]))
        }
        let refusal: (Int, String)? = switch SampleKind.forSport(activity.sportType) {
        case nil:
            (422, "Its sport type gets no notifications.")
        // The fake's presets are all for `Workout` (its `GET /users/me/name-presets`).
        case .workout? where activity.sportType != "Workout" || state.presets.isEmpty:
            (409, "Nothing to offer: you have no name presets for its sport type.")
        case _ where !state.sendsNotifications:
            (503, "This server isn't sending notifications.")
        case _ where !state.devices.contains(where: \.hasPushToken):
            (409, "None of your phones can get notifications.")
        default:
            nil
        }
        if let (status, detail) = refusal {
            return (status, try encoder.encode(["detail": detail]))
        }
        // One waiting is answered again, as the server's queue does while it hasn't run.
        let waiting = state.notifiedAgain.last == activity.id
        if !waiting { state.notifiedAgain.append(activity.id) }
        return (202, try encoder.encode(JobAccepted(jobID: "notify-\(id)", status: "queued", alreadyQueued: waiting)))
    }
}

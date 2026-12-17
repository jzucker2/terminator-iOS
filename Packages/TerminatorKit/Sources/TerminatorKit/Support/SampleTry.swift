import Foundation

/// A sample notification's buttons, tried without changing anything. A sample is of a real
/// activity, so its button sends the real request with `?dry_run=true` (the server's 0.51.0):
/// the server runs every check and answers with the activity as it would be, or refuses as it
/// would, and stores nothing. The app says what came back.
public enum SampleTry {
    /// The dry run a button stands for, or nil for one that only opens the activity (or a
    /// rename with nothing typed).
    public static func endpoint(
        for action: PushAction, activityID: UUID, payload: PushPayload
    ) -> Endpoint<ActivityDTO>? {
        switch action {
        case let .rename(name):
            guard ActivityName.isValid(name) else { return nil }
            let rename = ActivityRename(name: name, strava: payload.renameOnStrava)
            return API.renameActivity(activityID, rename, dryRun: true)
        case let .preset(name):
            let rename = ActivityRename(name: name, strava: payload.renameOnStrava, preset: true)
            return API.renameActivity(activityID, rename, dryRun: true)
        case let .shoes(gearID):
            return API.editActivity(activityID, ActivityEdit(gearID: gearID), dryRun: true)
        case .open:
            return nil
        }
    }

    /// Tries the button and says what the server answered, or nil when there's nothing to try.
    public static func run(
        _ action: PushAction, activityID: UUID, payload: PushPayload, api: APIClient
    ) async -> String? {
        guard let endpoint = endpoint(for: action, activityID: activityID, payload: payload) else { return nil }
        do {
            return summary(of: action, answer: try await api.send(endpoint), payload: payload)
        } catch {
            return summary(of: error)
        }
    }

    static let nothingChanged = "Nothing changed: it was a sample."

    /// What the server said it would do.
    public static func summary(of action: PushAction, answer: ActivityDTO, payload: PushPayload) -> String {
        switch action {
        case .shoes(let gearID):
            let gear = answer.gearID ?? gearID
            let name = payload.shoes.first { $0.id == gear }?.name ?? "those shoes"
            return "The server would set its shoes to \(name). \(nothingChanged)"
        default:
            return "The server would rename it to “\(answer.displayName)”. \(nothingChanged)"
        }
    }

    /// Why it wasn't tried, or why the server would refuse it.
    public static func summary(of error: Error) -> String {
        if case let .http(_, detail?) = error as? APIError {
            return "The server would refuse it: \(detail) \(nothingChanged)"
        }
        return couldNotAsk(error)
    }

    private static func couldNotAsk(_ error: Error) -> String {
        "Couldn't ask the server: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) " + nothingChanged
    }
}

import Foundation

/// Where a Strava sync the user started stands, from its job's state on the server
/// (`GET /jobs/{id}`), with what Settings says about it.
public enum StravaSyncProgress: Equatable, Sendable {
    case waiting, running, finished, failed, stopped
    /// The server no longer has the job: it keeps a finished one only for a while.
    case gone

    /// From RQ's name for a job's state.
    public init(status: String) {
        self = switch status {
        case "started": .running
        case "finished": .finished
        case "failed": .failed
        case "stopped", "canceled": .stopped
        default: .waiting  // queued, deferred, scheduled: not begun
        }
    }

    /// Nothing more will happen to it, so there's no need to ask again.
    public var isOver: Bool {
        switch self {
        case .waiting, .running: false
        case .finished, .failed, .stopped, .gone: true
        }
    }

    /// What Settings says. `joined`: the server answered with a sync already queued or running
    /// (`already_queued`), which it does even when that one isn't full, and doesn't say which, so
    /// it isn't said to be getting everything.
    public func message(joined: Bool = false) -> String {
        switch self {
        case .waiting where joined, .running where joined:
            "A sync was already under way on the server, so this follows it. It may not get everything: "
                + "once it's done, start this again if anything's still missing."
        case .finished where joined: "The sync that was under way is done. If anything's still missing, start this again."
        case .waiting: "Waiting its turn on the server."
        case .running:
            "Getting every activity from Strava again. This can take a while: Strava lets the server ask for only so many at a time."
        case .finished: "Done: every activity is as Strava has it."
        case .failed: "It didn't finish. Try again later."
        case .stopped: "It was stopped on the server."
        case .gone: "The server no longer has this sync: it most likely finished."
        }
    }
}

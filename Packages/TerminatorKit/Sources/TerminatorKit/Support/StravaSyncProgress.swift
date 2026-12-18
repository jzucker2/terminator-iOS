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

    /// What Settings says. `full`: whether the sync followed gets everything, as the server says
    /// (nil until it does). False is an ordinary update that was already under way when
    /// everything was asked for, which the app follows and then asks again (`askedAgain`, once).
    public func message(full: Bool? = true, askedAgain: Bool = false) -> String {
        switch self {
        case .waiting where full == false, .running where full == false:
            askedAgain
                ? "An update from Strava is under way again. Once it's done, start this again to get everything."
                : "An update from Strava was already under way. Once it's done, this asks for everything."
        case .finished where full == false, .gone where full == false:
            askedAgain
                ? "The update that was under way is done, but it didn't get everything. Start this again."
                : "The update that was under way is done. Asking for everything now."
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

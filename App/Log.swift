import OSLog
import TerminatorKit

/// The app's loggers, by area. Read them in Console.app (filter on the subsystem) or with
/// `log stream --predicate 'subsystem == "terminator"'`. Debug messages are kept only with
/// Settings › Developer › Verbose logging on; nothing logged includes health data or tokens.
enum Log {
    static let subsystem = "terminator"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let sync = Logger(subsystem: subsystem, category: "sync")
    static let health = Logger(subsystem: subsystem, category: "health")
    static let push = Logger(subsystem: subsystem, category: "push")

    static var isVerbose: Bool { FeatureFlag.verboseLogging.isEnabled() }
}

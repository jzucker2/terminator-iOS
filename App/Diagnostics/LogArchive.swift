import Foundation
import OSLog
import TerminatorKit

/// The app's logs for a bug report. iOS lets an app read only its own logs from the current
/// launch (`OSLogStore` with `.currentProcessIdentifier`), so each time the app goes to the
/// background this launch's logs are saved to a file; at the next launch that file becomes "the
/// launch before". A launch that crashed in the foreground is covered up to when it last went
/// to the background.
///
/// Values the app logs as private come back as `<private>`, and the saved file is redacted
/// (``Redaction``) like the report, so nothing sensitive is kept on disk either.
actor LogArchive {
    static let shared = LogArchive()

    private let folder: URL
    private var thisLaunch: URL { folder.appending(path: "this-launch.log") }
    private var lastLaunch: URL { folder.appending(path: "last-launch.log") }
    private var started = false

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Logs")) {
        self.folder = folder
    }

    /// At launch: what the launch before saved becomes "the launch before".
    func startLaunch() {
        guard !started else { return }
        started = true
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        guard files.fileExists(atPath: thisLaunch.path()) else { return }
        try? files.removeItem(at: lastLaunch)
        try? files.moveItem(at: thisLaunch, to: lastLaunch)
    }

    /// Saves this launch's logs so far (when going to the background).
    func saveThisLaunch() {
        startLaunch()
        let text = Redaction.redact(currentLines().suffix(BugReport.logLimit).map(\.formatted).joined(separator: "\n"))
        try? text.write(to: thisLaunch, atomically: true, encoding: .utf8)
    }

    /// This launch's log lines, oldest first.
    func currentLines() -> [LogLine] {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier),
              let entries = try? store.getEntries(matching: NSPredicate(format: "subsystem == %@", Log.subsystem))
        else { return [] }
        return entries.compactMap { entry in
            guard let log = entry as? OSLogEntryLog else { return nil }
            return LogLine(date: log.date, category: log.category, level: Self.name(of: log.level), message: log.composedMessage)
        }
    }

    /// The launch before's logs, if it saved any.
    func earlierLaunch() -> String? {
        startLaunch()
        return try? String(contentsOf: lastLaunch, encoding: .utf8)
    }

    private static func name(of level: OSLogEntryLog.Level) -> String {
        switch level {
        case .debug: "debug"
        case .info: "info"
        case .notice: "notice"
        case .error: "error"
        case .fault: "fault"
        default: "log"
        }
    }
}

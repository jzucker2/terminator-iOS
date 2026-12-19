import Foundation
import SwiftData

/// A model no schema version has, to save a store none of them matches: for testing Start Over
/// (the tests, and Settings › Developer on a phone). Never in any schema.
@Model final class ShapeNoVersionHas {
    var value = 0
    init() {}
}

/// Settings › Developer's "Break saved data", for testing Start Over on a phone (0.9.0's
/// recovery), where no store matches no version by itself. It asks for the break; the next
/// launch makes it before the store is opened (``breakIfAsked(defaults:at:)``), and from there
/// nothing is faked: the open fails, the store is found to match no version, and the real alert
/// shows.
extension TerminatorStore {
    static let breakKey = "developer.breakSavedDataAtNextLaunch"

    /// Asks for the store to be broken at the next launch.
    public static func askToBreak(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: breakKey)
    }

    /// Whether a break waits for the next launch.
    public static func breakIsAsked(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: breakKey)
    }

    /// What ``breakIfAsked(defaults:at:)`` did.
    public enum BreakOutcome: Sendable, Equatable {
        /// None was asked for, or it couldn't be made yet (the phone still locked): the next
        /// launch tries again.
        case notBroken
        case broke
        /// Changes were queued after it was asked for: breaking the store would lose them, so it
        /// wasn't, and the request is forgotten (ask again once they're sent).
        case refusedChangesWaiting
    }

    /// At launch, before the store is opened: if a break was asked for, replaces the store at
    /// `url` with one no version matches. The request is forgotten once it's done, so it happens
    /// once; if it couldn't be (the phone still locked, so the files can't be written), the next
    /// launch tries again. Settings refuses the request while changes wait, but one can be queued
    /// after it (offline, before the next launch), so the store is asked again here.
    @discardableResult
    public static func breakIfAsked(defaults: UserDefaults = .standard, at url: URL) -> BreakOutcome {
        guard breakIsAsked(defaults: defaults) else { return .notBroken }
        if hasQueuedChanges(at: url) {
            defaults.removeObject(forKey: breakKey)
            return .refusedChangesWaiting
        }
        do {
            try plantStoreNoVersionMatches(at: url)
            defaults.removeObject(forKey: breakKey)
            return .broke
        } catch {
            return .notBroken
        }
    }

    /// Whether the store at `url` holds changes waiting to be sent. False when there's none, or it
    /// can't be opened: then nothing could send what it holds anyway.
    static func hasQueuedChanges(at url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)),
              let container = try? makeContainer(url: url) else { return false }
        return ((try? ModelContext(container).fetchCount(FetchDescriptor<PendingOperation>())) ?? 0) > 0
    }

    /// Replaces the store at `url` with one saved in a shape no schema version has (also for the
    /// app's tests of Start Over). What was in it is gone: the cache, which the next pull brings back from the server (the setting refuses
    /// while changes are waiting to be sent, so none is lost).
    public static func plantStoreNoVersionMatches(at url: URL) throws {
        let files = FileManager.default
        // SQLite keeps a store in up to three files.
        for suffix in ["", "-wal", "-shm"] {
            let file = URL(filePath: url.path(percentEncoded: false) + suffix)
            if files.fileExists(atPath: file.path(percentEncoded: false)) { try files.removeItem(at: file) }
        }
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let container = try ModelContainer(for: ShapeNoVersionHas.self, configurations: ModelConfiguration(url: url))
        let context = ModelContext(container)
        context.insert(ShapeNoVersionHas())
        try context.save()
    }
}

import BackgroundTasks
import Foundation
import TerminatorKit

/// iOS's continued processing task around a backfill of older Health data (iOS 26): asked for
/// when the user starts one, it lets the backfill go on after they leave the app, with its
/// progress shown by iOS. The work itself runs in the app either way (``AppModel``); this only
/// keeps the app running and shows how far it is. If iOS won't run it now, the backfill goes on
/// while the app is open, and carries on from where it got to next time.
@MainActor
final class HealthBackfillTask {
    /// The wildcard in Info.plist's `BGTaskSchedulerPermittedIdentifiers` is this, then `.*`:
    /// each backfill gets an identifier of its own, as one can be registered only once.
    static var identifierPrefix: String { "\(Bundle.main.bundleIdentifier ?? "terminator").healthBackfill" }

    private var task: BGContinuedProcessingTask?
    private var latest: HealthBackfillProgress
    private var finished: Bool?
    private let onExpired: @MainActor () -> Void

    private init(progress: HealthBackfillProgress, onExpired: @escaping @MainActor () -> Void) {
        latest = progress
        self.onExpired = onExpired
    }

    /// Asks iOS to run the backfill as a continued task, now. Nil when it won't (too busy, or
    /// not on this device): the backfill then runs while the app is open.
    static func begin(_ progress: HealthBackfillProgress, onExpired: @escaping @MainActor () -> Void) async -> HealthBackfillTask? {
        let identifier = "\(identifierPrefix).\(UUID().uuidString)"
        let handle = HealthBackfillTask(progress: progress, onExpired: onExpired)
        // On the main queue, so the handler can hand the task to the handle at once.
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated {
                guard let task = task as? BGContinuedProcessingTask else {
                    task.setTaskCompleted(success: false)
                    return
                }
                handle.attach(task)
            }
        }
        guard registered else {
            Log.health.error("The backfill's background task wasn't registered")
            return nil
        }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle(progress))
        request.strategy = .fail  // now or not at all: queued, it could start after the work ended
        do {
            try await BGTaskScheduler.shared.submitTaskRequest(request)
            return handle
        } catch {
            Log.health.notice("The backfill runs only while the app is open: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    static let title = "Sending older Health data"

    static func subtitle(_ progress: HealthBackfillProgress) -> String {
        "\(progress.daysDone) of \(progress.totalDays) days"
    }

    private func attach(_ task: BGContinuedProcessingTask) {
        self.task = task
        task.expirationHandler = { [weak self] in
            // iOS stops it (the user cancelled it, or the phone needs the time): the work stops
            // where it is, its progress kept.
            Task { @MainActor in self?.onExpired() }
        }
        show(latest)
        if let finished { task.setTaskCompleted(success: finished) }  // ended before iOS started it
    }

    /// A step done.
    func show(_ progress: HealthBackfillProgress) {
        latest = progress
        guard let task else { return }
        task.progress.totalUnitCount = Int64(progress.totalDays)
        task.progress.completedUnitCount = Int64(progress.daysDone)
        task.updateTitle(Self.title, subtitle: Self.subtitle(progress))
    }

    /// The backfill ended: done, stopped or failed.
    func finish(success: Bool) {
        guard finished == nil else { return }
        finished = success
        task?.setTaskCompleted(success: success)
    }
}

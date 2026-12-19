import Foundation
import TerminatorKit

/// Sending older Health data (Settings › Apple Health, 0.30.0): daily totals further back than
/// the week every upload sends. ``HealthSync`` does the work and keeps its progress; this starts
/// and stops it, inside iOS's continued task when iOS allows one (``HealthBackfillTask``).
///
/// A backfill is one task from its start to its end (``healthBackfillWork``), so Stop stops it
/// whenever it's tapped, while it's still starting too. What it hears back is dropped once a log
/// out or a reset of local data has moved ``healthBackfillGeneration`` on, so neither can be undone
/// by an answer that comes after it.
extension AppModel {
    /// Starts a backfill `range` back, in place of any before it. Marked running from the start,
    /// so a second tap (another range, or Continue) can't start another meanwhile.
    func startHealthBackfill(_ range: HealthBackfillRange) async {
        guard let health, phase == .loggedIn, !isBackfillingHealth else { return }
        await runHealthBackfill { try await health.startBackfill(range) }
    }

    /// Runs the saved backfill from where it got to, and returns when it ends.
    func continueHealthBackfill() async {
        guard health != nil, phase == .loggedIn, !isBackfillingHealth, let progress = healthBackfill, !progress.isDone else { return }
        await runHealthBackfill(starting: nil)
    }

    /// Stops the backfill under way where it is; "Continue" carries on from there.
    func stopHealthBackfill() {
        healthBackfillWork?.cancel()
    }

    /// Forgets the backfill (a log out, a reset of local data): stops one under way, and drops
    /// whatever it hears back from now on.
    func forgetHealthBackfill() {
        healthBackfillGeneration += 1
        healthBackfillWork?.cancel()
        healthBackfill = nil
        healthBackfillError = nil
    }

    /// The backfill's task: `starting` first if given (a new one), then the saved one's days.
    private func runHealthBackfill(starting: (@Sendable () async throws -> HealthBackfillProgress)?) async {
        guard let health else { return }
        isBackfillingHealth = true
        defer { isBackfillingHealth = false }
        healthBackfillError = nil
        let generation = healthBackfillGeneration
        let work = Task { @MainActor [weak self] in
            guard let self else { return }
            if let starting {
                do {
                    let started = try await starting()
                    guard healthBackfillGeneration == generation else { return }
                    healthBackfill = started
                } catch {
                    guard healthBackfillGeneration == generation, !Task.isCancelled else { return }
                    if error is CancellationError {
                        if !healthChoices.sending.contains(.dailyTotals) {
                            healthBackfillError = "Switch on a daily total to send older days."
                        }
                    } else {
                        healthBackfillError = error.localizedDescription
                    }
                    return
                }
            }
            guard !Task.isCancelled, let progress = healthBackfill, !progress.isDone else { return }
            await sendBackfill(progress, with: health, generation: generation)
        }
        healthBackfillWork = work
        await work.value
        if healthBackfillWork == work { healthBackfillWork = nil }
    }

    private func sendBackfill(_ progress: HealthBackfillProgress, with health: HealthSync, generation: Int) async {
        let background = await HealthBackfillTask.begin(progress) { [weak self] in self?.stopHealthBackfill() }
        do {
            let done = try await health.backfill { progress in
                await MainActor.run { [weak self] in
                    guard let self, healthBackfillGeneration == generation else { return }
                    healthBackfill = progress
                    background?.show(progress)
                }
            }
            background?.finish(success: true)
            if let done, healthBackfillGeneration == generation { healthBackfill = done }
        } catch is CancellationError {
            background?.finish(success: false)  // stopped: carries on next time
        } catch {
            background?.finish(success: false)
            Log.health.error("Backfill stopped: \(error.localizedDescription, privacy: .public)")
            if healthBackfillGeneration == generation { healthBackfillError = error.localizedDescription }
        }
    }
}

import Foundation
import TerminatorKit

/// Sending older Health data (Settings › Apple Health, 0.30.0): daily totals further back than
/// the week every upload sends. ``HealthSync`` does the work and keeps its progress; this starts
/// and stops it, inside iOS's continued task when iOS allows one (``HealthBackfillTask``).
extension AppModel {
    /// Starts a backfill `range` back, in place of any before it. Marked running from the start,
    /// so a second tap (another range, or Continue) can't start another meanwhile.
    func startHealthBackfill(_ range: HealthBackfillRange) async {
        guard let health, phase == .loggedIn, !isBackfillingHealth else { return }
        isBackfillingHealth = true
        defer { isBackfillingHealth = false }
        healthBackfillError = nil
        let session = sessionNumber
        do {
            let started = try await health.startBackfill(range)
            guard sessionNumber == session else { return }  // logged out meanwhile: it saved nothing
            healthBackfill = started
        } catch is CancellationError {
            if sessionNumber == session, !healthChoices.sending.contains(.dailyTotals) {
                healthBackfillError = "Switch on a daily total to send older days."
            }
            return
        } catch {
            if sessionNumber == session { healthBackfillError = error.localizedDescription }
            return
        }
        await runHealthBackfill()
    }

    /// Runs the saved backfill from where it got to, and returns when it ends.
    func continueHealthBackfill() async {
        guard !isBackfillingHealth else { return }
        isBackfillingHealth = true
        defer { isBackfillingHealth = false }
        await runHealthBackfill()
    }

    /// The backfill's work, with ``isBackfillingHealth`` already set by the caller.
    private func runHealthBackfill() async {
        guard let health, phase == .loggedIn, let progress = healthBackfill, !progress.isDone else { return }
        healthBackfillError = nil
        let session = sessionNumber
        let work = Task { @MainActor [weak self] in
            let background = await HealthBackfillTask.begin(progress) { self?.stopHealthBackfill() }
            do {
                let done = try await health.backfill { progress in
                    await MainActor.run {
                        guard let self, self.sessionNumber == session else { return }
                        self.healthBackfill = progress
                        background?.show(progress)
                    }
                }
                background?.finish(success: true)
                if let done, self?.sessionNumber == session { self?.healthBackfill = done }
            } catch is CancellationError {
                background?.finish(success: false)  // stopped: carries on next time
            } catch {
                background?.finish(success: false)
                Log.health.error("Backfill stopped: \(error.localizedDescription, privacy: .public)")
                if self?.sessionNumber == session { self?.healthBackfillError = error.localizedDescription }
            }
        }
        healthBackfillWork = work
        await work.value
        if healthBackfillWork == work { healthBackfillWork = nil }
    }

    /// Stops the backfill under way where it is; "Continue" carries on from there.
    func stopHealthBackfill() {
        healthBackfillWork?.cancel()
    }
}

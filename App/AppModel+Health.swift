import Foundation
import TerminatorKit

// Apple Health: connecting, the user's switches for what it sends (Settings › Apple Health),
// and uploads. The `healthSync` feature switch says whether any of it is there; the user's
// switches (``HealthSyncChoices``) say what's read and sent.
extension AppModel {
    /// Watches what the switches send, in place of what was watched before; nothing when the
    /// sync is off.
    func startHealthObservers() async {
        guard let health else { return }
        guard FeatureFlag.healthSync.isEnabled(), healthChoices.sendsAnything else {
            await health.stopObserving()
            return
        }
        await health.startObserving(healthChoices.sending) { [weak self] in
            await self?.uploadHealth()
        }
    }

    func uploadHealth() async {
        guard phase == .loggedIn, let health, FeatureFlag.healthSync.isEnabled(), healthChoices.sendsAnything else { return }
        isUploadingHealth = true
        defer { isUploadingHealth = false }
        do {
            let summary = try await health.upload()  // what the saved switches send
            if summary.samples + summary.days > 0 { UserDefaults.standard.set(true, forKey: Self.healthReadSomethingKey) }
            lastHealthUpload = summary
            if summary.samples + summary.deleted + summary.days > 0 {
                await refresh()  // pull what was stored, so the Health tab shows it
            }
        } catch is CancellationError {
            // Stopped by a log out or reset: nothing to report.
        } catch {
            Log.health.error("Upload failed: \(error.localizedDescription, privacy: .public)")
            lastHealthUpload = HealthUploadSummary(error: error.localizedDescription)
        }
    }

    private static let healthReadSomethingKey = "health.readSomething"

    /// Whether anything ever came from Health on this phone: an upload with nothing in it then is
    /// only nothing new, not reading refused.
    var healthEverReadSomething: Bool { UserDefaults.standard.bool(forKey: Self.healthReadSomethingKey) }

    /// Reads Health's connection and sync switch again (``isHealthConnected``).
    func readHealthState() {
        isHealthConnected = health?.isConnected ?? false
        isHealthSyncEnabled = FeatureFlag.healthSync.isEnabled()
        healthChoices = .saved()
    }

    /// Asks Health for what the switches send (nothing else), then watches and sends it. With
    /// nothing on (switched off before, on this phone), connecting turns the sync back on: asking
    /// for nothing would leave the button doing nothing.
    func connectHealth() async throws {
        guard let health else { return }
        if !healthChoices.sendsAnything {
            healthChoices = HealthSyncChoices()
            healthChoices.save()
        }
        try await health.requestAuthorization(for: healthChoices.sending)
        readHealthState()
        await startHealthObservers()
        await uploadHealth()
    }

    /// "Sync with Apple Health": off, nothing is read, watched or sent; back on, it carries on
    /// from where it stopped.
    func setHealthSync(on: Bool) async {
        healthChoices.isOn = on
        await applyHealthChoices()
    }

    /// One group's switch. Turned on, Health is asked about its types first: they may not have
    /// been asked about when Health was connected.
    func setHealthSync(_ group: HealthSyncGroup, on: Bool) async throws {
        healthSwitchIntents[group] = on
        // Asked first: if Health fails, the switch stays off.
        if on, isHealthConnected, let health {
            try await health.requestAuthorization(for: [group])
            // Switched off again while Health asked: the later choice stands.
            guard healthSwitchIntents[group] == true else { return }
        }
        healthChoices.set(group, on: on)
        await applyHealthChoices()
    }

    private func applyHealthChoices() async {
        healthChoices.save()
        await startHealthObservers()
        await uploadHealth()  // what was switched on, from where it stopped
    }

    /// Each kind's `keep_within` (the server's 0.71.0), remembered for offline. Once per login
    /// and launch: it changes only with the server.
    func loadMeasurementKinds() async {
        guard !keepLimitsLoaded else { return }
        let session = sessionNumber
        guard let kinds = try? await api.send(API.measurementKinds()), session == sessionNumber else { return }
        keepLimitsLoaded = true
        keepLimits = MeasurementKeepLimits(kinds: kinds)
        keepLimits.save()
    }
}

import Foundation
import TerminatorKit

// Apple Health: connecting, the user's switches for what it sends (Settings › Apple Health),
// and uploads. The `healthSync` feature switch says whether any of it is there; the user's
// switches (``HealthSyncChoices``) say what's read and sent.
extension AppModel {
    /// Watches what the switches send, in place of what was watched before, and has HealthKit
    /// wake the app for it with "Upload in the background" on; nothing when the sync or
    /// "Upload automatically" is off.
    func startHealthObservers() async {
        guard let health else { return }
        guard FeatureFlag.healthSync.isEnabled(), healthChoices.watches else {
            await health.stopObserving()
            return
        }
        await health.startObserving(healthChoices.sendingKinds, wakesApp: healthChoices.wakesApp) { [weak self] in
            await self?.uploadHealth(automatically: true)
        }
    }

    /// Sends what's new in Health. `automatically` for an upload nobody asked for (an observer,
    /// a background refresh, a switch turned on), which "Upload automatically" off stops; "Send
    /// now" and pulling to refresh on Health still send.
    func uploadHealth(automatically: Bool = false) async {
        guard phase == .loggedIn, let health, FeatureFlag.healthSync.isEnabled(), healthChoices.sendsAnything else { return }
        guard !automatically || healthChoices.uploadsAutomatically else { return }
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
        healthBackfill = .saved()
    }

    /// Asks Health for what the switches send (nothing else), then watches and sends it. With
    /// nothing on (switched off before, on this phone), connecting turns the sync back on: asking
    /// for nothing would leave the button doing nothing.
    func connectHealth() async throws {
        guard let health else { return }
        if !healthChoices.sendsAnything {
            // What's sent back on; when uploads happen stays as chosen.
            healthChoices = HealthSyncChoices(
                uploadsAutomatically: healthChoices.uploadsAutomatically, uploadsInBackground: healthChoices.uploadsInBackground
            )
            healthChoices.save()
        }
        try await health.requestAuthorization(for: healthChoices.sendingKinds)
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

    /// One group's switch. Turned on, Health is asked about its kinds' types first: they may not
    /// have been asked about when Health was connected.
    func setHealthSync(_ group: HealthSyncGroup, on: Bool) async throws {
        var next = healthChoices
        next.set(group, on: true)
        try await askHealth(for: group.kinds.filter(next.sends), id: group.id, on: on)
        guard healthSwitchIntents[group.id] == on else { return }
        healthChoices.set(group, on: on)
        await applyHealthChoices()
    }

    /// One kind's switch, likewise.
    func setHealthSync(_ kind: HealthSyncKind, on: Bool) async throws {
        var next = healthChoices
        next.set(kind, on: true)
        // Steps back on bring running steps with them, if their switch is on.
        let asked = [kind] + (kind == HealthSyncKind.steps ? [HealthSyncKind.runningSteps] : [])
        try await askHealth(for: asked.filter(next.sends), id: kind.id, on: on)
        guard healthSwitchIntents[kind.id] == on else { return }
        healthChoices.set(kind, on: on)
        await applyHealthChoices()
    }

    /// Asks Health about what a switch turned on sends, before it's turned on: if Health fails,
    /// the switch stays off. Switched off again while Health asked, the later choice stands.
    private func askHealth(for kinds: [HealthSyncKind], id: String, on: Bool) async throws {
        healthSwitchIntents[id] = on
        guard on, isHealthConnected, let health, !kinds.isEmpty else { return }
        try await health.requestAuthorization(for: kinds)
    }

    /// "Upload automatically", and "Upload in the background" under it.
    func setHealthUploads(automatically: Bool? = nil, inBackground: Bool? = nil) async {
        if let automatically { healthChoices.uploadsAutomatically = automatically }
        if let inBackground { healthChoices.uploadsInBackground = inBackground }
        await applyHealthChoices()
    }

    private func applyHealthChoices() async {
        healthChoices.save()
        await startHealthObservers()
        await uploadHealth(automatically: true)  // what was switched on, from where it stopped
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

import SwiftData
import SwiftUI
import TerminatorKit
import UIKit

/// Settings › Notifications. The server's switches only do something once iOS allows
/// notifications, so until then this asks for them, or, once they're refused (iOS won't ask
/// twice), points to iOS Settings. The switches are the cached profile's and change offline,
/// through the outbox (0.22.0); a test or sample needs the network.
struct NotificationSettingsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Query private var profiles: [CachedProfile]
    @Binding var message: String?
    /// Nil while it's being read.
    @State private var permission: PushPermission?
    /// A test or sample is being asked for: a second tap would say the first is already on its way.
    @State private var isSending = false

    private var profile: CachedProfile? { profiles.first }

    var body: some View {
        Section {
            switch permission {
            case nil:
                ProgressView()
            case .notAsked:
                Button("Allow notifications") {
                    Task { await askForPermission() }
                }
                .accessibilityIdentifier("settings.notifications.allow")
            case .denied:
                Button("Turn on in iOS Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
                .accessibilityIdentifier("settings.notifications.openSettings")
            case .allowed:
                switches
            }
        } header: {
            Text("Notifications")
        } footer: {
            Text(footer)
        }
        .task { await readPermission() }
        // Back from iOS Settings, where it may have been turned on or off.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await readPermission() } }
        }
    }

    @ViewBuilder private var switches: some View {
        Toggle("New activities", isOn: Binding(
            get: { profile?.notifyNewActivities ?? false },
            set: { enabled in
                Task {
                    do { try await model.setNotifications(enabled: enabled) } catch {
                        message = error.localizedDescription
                    }
                }
            }
        ))
        .disabled(profile == nil)  // not pulled yet: there's nothing to change
        .accessibilityIdentifier("settings.notifications.newActivities")
        Toggle("For every activity", isOn: Binding(
            get: { profile?.notifyAlways ?? false },
            set: { change(PreferencesUpdate(notifyAlways: $0)) }
        ))
        .disabled(profile?.notifyNewActivities != true)
        if let everyRun = profile?.notifyRunAlways {
            // Runs only; with "For every activity" on it changes nothing, so it waits.
            Toggle("For every run", isOn: Binding(get: { everyRun }, set: { change(.everyRun($0)) }))
                .disabled(profile?.notifyNewActivities != true || profile?.notifyAlways == true)
                .accessibilityIdentifier("settings.notifications.everyRun")
        }
        ForEach(profile?.notificationKinds ?? []) { setting in
            Toggle(isOn: Binding(get: { setting.isOn }, set: { change(.notifications(setting.kind, on: $0)) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(setting.kind.title)
                    Text(setting.lastSent.map { "Last sent \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Not sent yet")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(profile?.notifyNewActivities != true)
            .accessibilityIdentifier("settings.notifications.\(setting.kind.rawValue)")
        }
        standalone
        NotSentYetLabel(.notifications)
        Button("Send a test notification") { send(nil) }
            .disabled(isSending)
        // A real activity's notifications, every button offered, to try them without a new one.
        Menu("Send a sample") {
            ForEach(SampleKind.allCases) { kind in
                Button("Sample \(kind.rawValue)") { send(kind) }
            }
        }
        .disabled(isSending)
        .accessibilityIdentifier("settings.notifications.sample")
    }

    /// The server's 0.68.0's two, once pulled: not about a new activity, so not under "New
    /// activities".
    @ViewBuilder private var standalone: some View {
        if let profile, let syncDone = profile.notifySyncDone, let checkIn = profile.checkInReminders,
           let hour = profile.checkInReminderHour {
            kindToggle(.syncDone, isOn: syncDone, lastSent: profile.syncDoneNotifiedAt, update: PreferencesUpdate.syncDone)
            kindToggle(.checkIn, isOn: checkIn, lastSent: profile.checkInNotifiedAt, update: PreferencesUpdate.checkInReminders)
            if checkIn {
                Picker("Remind at", selection: Binding(get: { hour }, set: { change(.checkInReminder(hour: $0)) })) {
                    ForEach(Array(UserDTO.checkInReminderHours), id: \.self) { hour in
                        Text(Self.hourName(hour)).tag(hour)
                    }
                }
                .accessibilityIdentifier("settings.notifications.checkInHour")
            }
        }
    }

    private func kindToggle(
        _ kind: StandaloneNotification, isOn: Bool, lastSent: Date?, update: @escaping @Sendable (Bool) -> PreferencesUpdate
    ) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { change(update($0)) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                Text(lastSent.map { "Last sent \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Not sent yet")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("settings.notifications.\(kind.rawValue)")
    }

    /// An hour of the day as the phone writes times (19:00, or 7 PM). In the account's time zone
    /// on the server (its `time_zone`, else the server's), which the app doesn't show yet: the
    /// footer says so.
    static func hourName(_ hour: Int) -> String {
        var components = DateComponents()
        components.hour = hour
        components.minute = 0
        guard let date = Calendar.current.date(from: components) else { return "\(hour):00" }
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// Shown at once from the cache and queued; sent when the network's there.
    private func change(_ update: PreferencesUpdate) {
        Task {
            do { try await model.setPreferences(update) } catch {
                message = error.localizedDescription
            }
        }
    }

    private func send(_ sample: SampleKind?) {
        guard !isSending else { return }
        isSending = true
        Task {
            defer { isSending = false }
            do {
                let job = try await model.sendTestPush(sample: sample)
                let what = sample.map { "Sample \($0.rawValue) notification" } ?? "Test notification"
                message = job.alreadyQueued
                    ? "A test or sample is already on its way: wait for it, then try again."
                    : "\(what) queued: it should arrive in a moment."
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private var footer: String {
        switch permission {
        case .notAsked:
            "Allow notifications to hear when a run, workout or yoga session arrives, and pick its shoes "
                + "or rename it from the notification."
        case .denied:
            "Notifications are off for Terminator in iOS Settings. Turn them on there to choose which ones you get."
        case .allowed, nil:
            "When a run, workout or yoga session arrives: pick its shoes or rename it from the notification. "
                + "Off “For every activity”, only when something is missing; “For every run” sends a run's "
                + "every time, so you can check its shoes. Each kind can be turned off on its own. "
                + "A sample sends your newest one's "
                + "notifications, every button offered, to try them: the server says what one would do, "
                + "and nothing changes. A Strava sync finishing and the injury check-in reminder have their own "
                + "switches; the reminder goes at that hour in your time zone (Preferences), only on a day with a current "
                + "injury you haven't checked in on. Switches change offline; a test or sample needs the network."
        }
    }

    private func readPermission() async {
        // UI tests and previews don't use push: show the switches, which talk to the server.
        guard model.usesPush else {
            permission = .allowed
            return
        }
        permission = await PushPermission.current()
        if permission == .allowed {
            // Register every time it's seen allowed, rather than guessing whether launch did
            // (it doesn't when notifications were off then, and a token can change): APNs answers
            // from its cache, and the app sends the server the token it gets.
            await PushRegistrar.registerIfAuthorized()
        }
    }

    private func askForPermission() async {
        do {
            _ = try await PushRegistrar.requestAuthorization()
        } catch {
            message = error.localizedDescription
        }
        await readPermission()
    }
}

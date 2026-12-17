import SwiftData
import SwiftUI
import TerminatorKit
import UIKit

/// Settings › Notifications. The server's switches only do something once iOS allows
/// notifications, so until then this asks for them, or, once they're refused (iOS won't ask
/// twice), points to iOS Settings.
struct NotificationSettingsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Query private var profiles: [CachedProfile]
    @Binding var message: String?
    /// Nil while it's being read.
    @State private var permission: PushPermission?
    /// Each kind's switch, read from the server (nil: not yet, or offline).
    @State private var kinds: [NotificationKindSetting]?
    /// "For every run" (`notify_run_always`), read with the kinds (nil: not yet, or offline).
    @State private var everyRun: Bool?
    @State private var savingEveryRun = false
    /// Goes up with each switch changed, so a read that started before one is dropped.
    @State private var kindChanges = 0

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
        // Read here, on the section, which is always drawn: on the switches' own list, empty until
        // read, it would never run.
        .task { await readKinds() }
        // Back from iOS Settings, where it may have been turned on or off.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await readPermission() } }
        }
    }

    /// Each kind's switches from the server. What's shown stays when the read fails or is
    /// cancelled (leaving Settings), and when a switch changed while it was on its way: its answer
    /// is older than that change.
    private func readKinds() async {
        let changesBefore = kindChanges
        guard let read = try? await model.notificationSwitches(), !Task.isCancelled, kindChanges == changesBefore else { return }
        kinds = read.kinds
        everyRun = read.everyRun
    }

    /// Shown at once; put back, with the server's error, if it refuses.
    private func setEveryRun(_ on: Bool) {
        guard !savingEveryRun else { return }
        savingEveryRun = true
        kindChanges += 1  // a read already on its way is older than this
        let before = everyRun
        everyRun = on
        Task {
            defer { savingEveryRun = false }
            do {
                everyRun = try await model.setNotifyEveryRun(on)
            } catch {
                everyRun = before
                message = error.localizedDescription
            }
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
        .accessibilityIdentifier("settings.notifications.newActivities")
        Toggle("For every activity", isOn: Binding(
            get: { profile?.notifyAlways ?? false },
            set: { always in
                Task {
                    do { try await model.updatePreferences(PreferencesUpdate(notifyAlways: always)) } catch {
                        message = error.localizedDescription
                    }
                }
            }
        ))
        .disabled(profile?.notifyNewActivities != true)
        if let everyRun {
            // Runs only; with "For every activity" on it changes nothing, so it waits.
            Toggle("For every run", isOn: Binding(get: { everyRun }, set: { setEveryRun($0) }))
                .disabled(profile?.notifyNewActivities != true || profile?.notifyAlways == true || savingEveryRun)
                .accessibilityIdentifier("settings.notifications.everyRun")
        }
        NotificationKindSwitches(
            enabled: profile?.notifyNewActivities == true, kinds: $kinds, changes: $kindChanges, message: $message
        )
        Button("Send a test notification") { send(nil) }
        // A real activity's notifications, every button offered, to try them without a new one.
        Menu("Send a sample") {
            ForEach(SampleKind.allCases) { kind in
                Button("Sample \(kind.rawValue)") { send(kind) }
            }
        }
        .accessibilityIdentifier("settings.notifications.sample")
    }

    private func send(_ sample: SampleKind?) {
        Task {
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
                + "and nothing changes. Needs the network."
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

/// A switch for each kind of notification (a run's shoes, its name, a workout's preset, yoga's
/// name), each saying when one was last sent. Read from the server as they show: offline, there
/// are none.
private struct NotificationKindSwitches: View {
    @Environment(AppModel.self) private var model
    let enabled: Bool
    @Binding var kinds: [NotificationKindSetting]?
    @Binding var changes: Int
    @Binding var message: String?
    /// A change is on its way: the switches wait for it, so answers can't arrive out of order.
    @State private var saving = false

    var body: some View {
        ForEach(kinds ?? []) { setting in
            Toggle(isOn: Binding(get: { setting.isOn }, set: { set(setting.kind, on: $0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(setting.kind.title)
                    Text(setting.lastSent.map { "Last sent \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Not sent yet")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(!enabled || saving)
            .accessibilityIdentifier("settings.notifications.\(setting.kind.rawValue)")
        }
    }

    private func set(_ kind: NotificationKind, on: Bool) {
        guard !saving else { return }
        saving = true
        changes += 1  // a read already on its way is older than this
        let before = kinds
        if let index = kinds?.firstIndex(where: { $0.kind == kind }) { kinds?[index].isOn = on }  // at once
        Task {
            defer { saving = false }
            do {
                kinds = try await model.setNotifications(kind, on: on)
            } catch {
                kinds = before
                message = error.localizedDescription
            }
        }
    }
}

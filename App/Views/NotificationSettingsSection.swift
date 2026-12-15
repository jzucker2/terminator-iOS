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
        Button("Send a test notification") {
            Task {
                do {
                    let job = try await model.sendTestPush()
                    message = "Test notification queued (\(job.status))."
                } catch {
                    message = error.localizedDescription
                }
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
                + "Off “For every activity”, only when something is missing. Needs the network."
        }
    }

    private func readPermission() async {
        // UI tests and previews don't use push: show the switches, which talk to the server.
        guard model.usesPush else {
            permission = .allowed
            return
        }
        let previous = permission
        permission = await PushPermission.current()
        if PushPermission.becameAllowed(from: previous, to: permission)
            || (permission == .allowed && PushRegistrar.lastToken == nil) {
            // Turned on in iOS Settings (or just now), or allowed with no token yet: register with
            // APNs, so this phone gets a token, and the server it, without waiting for a launch.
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

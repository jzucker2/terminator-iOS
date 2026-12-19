import SwiftUI
import TerminatorKit
import UIKit

/// Settings › Apple Health, gated on Health's permission as iOS's Notifications are: "Connect
/// Apple Health" until it's been asked; then the switches, with a way to iOS's settings when
/// nothing comes back (Health never says whether reading was refused, only that it was asked).
struct HealthSettingsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Binding var message: String?

    var body: some View {
        if model.health != nil {
            Section {
                if model.isHealthConnected {
                    switches
                } else {
                    Button("Connect Apple Health") {
                        Task {
                            do { try await model.connectHealth() } catch { message = error.localizedDescription }
                        }
                    }
                    .accessibilityIdentifier("settings.health.connect")
                }
            } header: {
                Text("Apple Health")
            } footer: {
                Text("What's switched on goes to your server only; what's off isn't read. "
                    + "Allow or stop reading each kind in the Health app's Sharing settings.")
            }
        }
    }

    @ViewBuilder private var switches: some View {
        let choices = model.healthChoices
        Toggle("Sync with Apple Health", isOn: Binding(
            get: { choices.isOn },
            set: { on in Task { await model.setHealthSync(on: on) } }
        ))
        .accessibilityIdentifier("settings.health.sync")
        if choices.isOn {
            ForEach(HealthSyncGroup.allCases) { group in
                Toggle(isOn: Binding(
                    get: { choices.isSwitchedOn(group) },
                    set: { on in
                        Task {
                            do { try await model.setHealthSync(group, on: on) } catch { message = error.localizedDescription }
                        }
                    }
                )) {
                    Text(group.title)
                    Text(group.detail)
                }
                .accessibilityIdentifier("settings.health.\(group.rawValue)")
            }
            NavigationLink {
                HealthKindsView(message: $message)
            } label: {
                LabeledContent("Choose kinds", value: "\(choices.sendingKinds.count) of \(HealthSyncKind.allCases.count)")
            }
            .accessibilityIdentifier("settings.health.kinds")
            Toggle(isOn: Binding(
                get: { choices.uploadsAutomatically },
                set: { on in Task { await model.setHealthUploads(automatically: on) } }
            )) {
                Text("Upload automatically")
                Text("Sends new Health data whenever the app runs. Off, only Send now sends.")
            }
            .accessibilityIdentifier("settings.health.automatic")
            if choices.uploadsAutomatically {
                Toggle(isOn: Binding(
                    get: { choices.uploadsInBackground },
                    set: { on in Task { await model.setHealthUploads(inBackground: on) } }
                )) {
                    Text("Upload in the background")
                    Text("Lets Health wake the app to send, at most hourly.")
                }
                .accessibilityIdentifier("settings.health.background")
            }
            if choices.sendsAnything {
                sendNow
                HealthBackfillRows()
            }
        }
    }

    @ViewBuilder private var sendNow: some View {
        Button {
            Task { await model.uploadHealth() }
        } label: {
            HStack {
                Text("Send Apple Health data now")
                if model.isUploadingHealth {
                    Spacer()
                    ProgressView()
                }
            }
        }
        if let upload = model.lastHealthUpload {
            if let error = upload.error {
                Text(error).foregroundStyle(.red)
            } else if upload.samples + upload.days + upload.deleted == 0, !model.healthEverReadSomething {
                // Asked, and nothing comes back: most likely reading wasn't allowed.
                Text("Nothing came from Apple Health. If you didn't allow reading, allow it in Settings: "
                    + "Health, Data Access & Devices, Terminator.")
                    .foregroundStyle(.secondary)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            } else {
                Text("Sent \(upload.samples) samples, \(upload.days) daily totals and "
                    + "\(upload.deleted) deletions \(upload.finishedAt.formatted(.relative(presentation: .named))).")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

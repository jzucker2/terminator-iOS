import SwiftData
import SwiftUI
import TerminatorKit

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Query private var profiles: [CachedProfile]
    @Query private var pending: [PendingOperation]
    @Query(sort: \SyncIssue.createdAt, order: .reverse) private var issues: [SyncIssue]
    @State private var confirmingLogOut = false
    @State private var confirmingLogOutEverywhere = false
    @State private var message: String?
    @State private var deletingAccount = false
    @State private var reportingBug = false

    private var profile: CachedProfile? { profiles.first }

    var body: some View {
        NavigationStack {
            Form {
                accountSection
                syncSection
                notificationsSection
                healthSection
                Section {
                    NavigationLink("Devices") { DevicesView() }
                    NavigationLink("About") { AboutView() }
                        .accessibilityIdentifier("settings.about")
                    Button("Report a bug…") { reportingBug = true }
                        .accessibilityIdentifier("settings.reportBug")
                    NavigationLink("Developer") { DeveloperSettingsView() }
                }
                if let message {
                    Section { Text(message).foregroundStyle(.secondary) }
                }
                Section {
                    Button("Log out", role: .destructive) { confirmingLogOut = true }
                        .accessibilityIdentifier("settings.logout")
                    Button("Log out everywhere", role: .destructive) { confirmingLogOutEverywhere = true }
                        .accessibilityIdentifier("settings.logoutEverywhere")
                    Button("Delete account…", role: .destructive) { deletingAccount = true }
                        .accessibilityIdentifier("settings.deleteAccount")
                } footer: {
                    Text("Terminator \(AppModel.appVersion)")
                }
            }
            .navigationTitle("Settings")
            // Alerts, with Cancel spelled out: a confirmation dialog shows as a popover on iPad,
            // which has no Cancel button.
            .alert("Log out?", isPresented: $confirmingLogOut) {
                Button("Cancel", role: .cancel) {}
                Button("Log out", role: .destructive) { Task { await model.logOut() } }
                    .accessibilityIdentifier("settings.logout.confirm")
            } message: {
                Text(logOutWarning)
            }
            .alert("Log out everywhere?", isPresented: $confirmingLogOutEverywhere) {
                Button("Cancel", role: .cancel) {}
                Button("Log out everywhere", role: .destructive) {
                    Task {
                        do { try await model.logOutEverywhere() } catch { message = error.localizedDescription }
                    }
                }
                .accessibilityIdentifier("settings.logoutEverywhere.confirm")
            } message: {
                Text("Ends every login you have: other phones, browsers and API tokens. API keys aren't affected.")
            }
            .sheet(isPresented: $deletingAccount) { DeleteAccountSheet() }
            .sheet(isPresented: $reportingBug) { BugReportView() }
        }
    }

    private var logOutWarning: String {
        let base = "This phone stops getting notifications, and its saved data is removed."
        guard !pending.isEmpty else { return base }
        return base + " \(pending.count) change(s) haven't been sent yet and will be lost."
    }

    private var accountSection: some View {
        Section("Account") {
            LabeledContent("Email", value: profile?.email ?? "…")
            if let name = profile?.fullName {
                LabeledContent("Name", value: name)
            }
            LabeledContent("Server", value: model.serverURL?.absoluteString ?? "…")
            LabeledContent("Units", value: profile?.units.capitalized ?? "…")
        }
    }

    private var syncSection: some View {
        Section {
            LabeledContent("Status") {
                Label(
                    model.isOffline ? "Offline" : "Online",
                    systemImage: model.isOffline ? "wifi.slash" : "checkmark.circle"
                )
            }
            if let synced = profile?.lastSyncedAt {
                LabeledContent("Last synced") {
                    Text(synced, format: .relative(presentation: .named))
                }
            }
            LabeledContent("Changes waiting", value: "\(pending.count)")
            Button {
                Task { await model.refresh() }
            } label: {
                HStack {
                    Text("Sync now")
                    if model.isSyncing {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(model.isSyncing)
            ForEach(issues) { issue in
                Label(issue.message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if !issues.isEmpty {
                Button("Dismiss problems") { Task { await model.dismissSyncIssues() } }
            }
        } header: {
            Text("Sync")
        } footer: {
            Text("Changes you make offline are kept on this phone and sent in order when the server can be reached.")
        }
    }

    private var notificationsSection: some View {
        Section {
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
        } header: {
            Text("Notifications")
        } footer: {
            Text("When a run, workout or yoga session arrives: pick its shoes or rename it from the notification. "
                + "Off “For every activity”, only when something is missing. Needs the network.")
        }
    }

    @ViewBuilder private var healthSection: some View {
        if let health = model.health {
            Section {
                if health.isConnected {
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
                        } else {
                            Text("Sent \(upload.samples) samples, \(upload.days) daily totals and "
                                + "\(upload.deleted) deletions \(upload.finishedAt.formatted(.relative(presentation: .named))).")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Button("Connect Apple Health") {
                        Task {
                            do { try await model.connectHealth() } catch { message = error.localizedDescription }
                        }
                    }
                }
            } header: {
                Text("Apple Health")
            } footer: {
                Text("Weight, body measurements and daily totals go to your server only. "
                    + "Allow or stop reading each kind in the Health app's Sharing settings.")
            }
        }
    }
}

/// Asks for the password again, as the server does, before deleting the account for good.
struct DeleteAccountSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var isWorking = false
    @State private var confirming = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("This deletes your account and everything of yours on the server for good: activities, gear, "
                        + "injuries, body measurements, devices and settings. Your activities on Strava aren't touched.")
                }
                Section("Your password") {
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .accessibilityIdentifier("deleteAccount.password")
                }
                if let error {
                    Text(error).foregroundStyle(.red)
                }
                Section {
                    Button(role: .destructive) {
                        confirming = true
                    } label: {
                        HStack {
                            Text("Delete my account")
                            if isWorking {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(password.isEmpty || isWorking)
                    .accessibilityIdentifier("deleteAccount.submit")
                }
            }
            // The last chance: it can't be undone.
            .alert("Delete your account?", isPresented: $confirming) {
                Button("Cancel", role: .cancel) {}
                Button("Delete account", role: .destructive) { Task { await delete() } }
                    .accessibilityIdentifier("deleteAccount.confirm")
            } message: {
                Text("Everything of yours on the server is deleted for good. This can't be undone.")
            }
            .navigationTitle("Delete account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private func delete() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await model.deleteAccount(password: password)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Switches and tools for testing: feature switches, the login, and the local cache.
struct DeveloperSettingsView: View {
    @Environment(AppModel.self) private var model
    @Query private var pending: [PendingOperation]
    @State private var flags: [FeatureFlag: Bool] = [:]
    @State private var confirmingReset = false
    @State private var confirmingSwitch = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                ForEach(FeatureFlag.allCases) { flag in
                    Toggle(flag.title, isOn: Binding(
                        get: { flags[flag] ?? flag.isEnabled() },
                        set: { enabled in
                            flag.set(enabled)
                            flags[flag] = enabled
                        }
                    ))
                }
            } header: {
                Text("Feature switches")
            } footer: {
                Text("Kept on this phone. Some take effect at the next launch.")
            }

            Section("Login") {
                LabeledContent("Server", value: model.serverURL?.absoluteString ?? "…")
                Button("Refresh login tokens") {
                    Task {
                        do {
                            try await model.refreshLogin()
                            message = "Got new login tokens."
                        } catch {
                            message = error.localizedDescription
                        }
                    }
                }
                Button("Switch server…") { confirmingSwitch = true }
            }

            Section {
                Button("Reset local data", role: .destructive) { confirmingReset = true }
            } header: {
                Text("Local data")
            } footer: {
                Text("Forgets what's saved on this phone and downloads it again. You stay logged in.")
            }

            if let message {
                Section { Text(message).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Developer")
        .confirmationDialog("Reset local data?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) {
                Task {
                    await model.resetLocalData()
                    message = "Local data reset."
                }
            }
        } message: {
            Text(pending.isEmpty
                ? "Everything is downloaded again from the server."
                : "\(pending.count) change(s) haven't been sent yet and will be lost.")
        }
        .confirmationDialog("Switch server?", isPresented: $confirmingSwitch, titleVisibility: .visible) {
            Button("Log out", role: .destructive) { Task { await model.logOut() } }
        } message: {
            Text(pending.isEmpty
                ? "You'll be logged out, then you can log in to another server."
                : "You'll be logged out. \(pending.count) change(s) haven't been sent yet and will be lost.")
        }
    }
}

/// The user's phone app logins, from the server. Needs the network.
struct DevicesView: View {
    @Environment(AppModel.self) private var model
    @State private var devices: [DeviceDTO] = []
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        List {
            if let error {
                Text(error).foregroundStyle(.red)
            }
            ForEach(devices) { device in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(device.name).font(.headline)
                        if device.current {
                            Text("This phone").font(.caption).foregroundStyle(.tint)
                        }
                    }
                    Text("Last seen \(device.lastSeenAt.formatted(.relative(presentation: .named)))"
                        + (device.hasPushToken ? " · notifications on" : ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .deleteDisabled(device.current)
            }
            .onDelete { offsets in
                let removed = offsets.map { devices[$0] }
                Task { await remove(removed) }
            }
        }
        .overlay {
            if loading { ProgressView() }
        }
        .navigationTitle("Devices")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        defer { loading = false }
        do {
            devices = try await model.api.send(API.devices())
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func remove(_ removed: [DeviceDTO]) async {
        for device in removed {
            do {
                _ = try await model.api.send(API.removeDevice(device.id))
            } catch {
                self.error = error.localizedDescription
            }
        }
        await load()
    }
}

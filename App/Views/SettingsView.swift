import SwiftData
import SwiftUI
import TerminatorKit

/// Settings, opened from the Profile tab's toolbar (inside its navigation stack).
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Query private var profiles: [CachedProfile]
    @Query private var pending: [PendingOperation]
    /// Workouts only on this phone. Counted, not queried: with a filtered `@Query` here, on a screen
    /// a `navigationDestination` opens, SwiftUI made this view again without end (0.48.0).
    @State private var refused = 0
    @Query(sort: \SyncIssue.createdAt, order: .reverse) private var issues: [SyncIssue]
    @State private var confirmingLogOut = false
    @State private var confirmingLogOutEverywhere = false
    @State private var message: String?
    @State private var deletingAccount = false
    @State private var changingPassword = false
    @State private var reportingBug = false

    private var profile: CachedProfile? { profiles.first }

    var body: some View {
        Form {
            accountSection
            PreferencesSection(message: $message)
            syncSection
            NotificationSettingsSection(message: $message)
            StretchSettingsSection(message: $message)
            ConditionsSettingsSection(message: $message)
            HealthSettingsSection(message: $message)
            MeasurementGoalsSection(message: $message)
            Section {
                NavigationLink("Devices") { DevicesView() }
                if InviteView.isShown(for: profile) {
                    NavigationLink("Invite someone") { InviteView() }
                        .accessibilityIdentifier("settings.invite")
                }
                NavigationLink("About") { AboutView() }
                    .accessibilityIdentifier("settings.about")
                Button("Report a bug…") { reportingBug = true }
                    .accessibilityIdentifier("settings.reportBug")
                NavigationLink("Developer") { DeveloperSettingsView() }
            }
            CrashReportsSection()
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
        .task(id: pending.count) { refused = await model.refusedWorkouts() }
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
        .sheet(isPresented: $changingPassword) { ChangePasswordSheet() }
        .sheet(isPresented: $reportingBug) { BugReportView() }
    }

    private var logOutWarning: String {
        let base = "This phone stops getting notifications, and its saved data is removed."
        let unsent = pending.count + refused
        guard unsent > 0 else { return base }
        return base + " \(unsent) change(s) haven't been sent yet and will be lost."
    }

    private var accountSection: some View {
        Section("Account") {
            LabeledContent("Email", value: profile?.email ?? "…")
            if let name = profile?.fullName {
                LabeledContent("Name", value: name)
            }
            LabeledContent("Server", value: model.serverURL?.absoluteString ?? "…")
            Button("Change password…") { changingPassword = true }
                .accessibilityIdentifier("settings.changePassword")
        }
    }

    private var syncSection: some View {
        Section {
            // One Text, icon inline: a Label as a LabeledContent's value is laid out as a row of
            // its own on iOS 27, leaving a tall blank gap under Status.
            LabeledContent("Status") {
                Text("\(Image(systemName: model.isOffline ? "wifi.slash" : "checkmark.circle")) \(model.isOffline ? "Offline" : "Online")")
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
            SavedDataRow()
            if AppModel.mayStartFullStravaSync(profile) {
                StravaFullSyncRows()
            }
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
            Text("Changes you make offline are kept on this phone and sent in order when the server can be reached."
                + (AppModel.mayStartFullStravaSync(profile)
                    ? " Getting everything from Strava again is for when the server's copy is behind, or was changed on Strava's site."
                    : ""))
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
    @State private var refused = 0  // as in SettingsView
    @State private var changes = 0
    @State private var confirmingReset = false
    @State private var confirmingSwitch = false
    @State private var confirmingBreak = false
    @State private var message: String?

    private static func describe(_ source: FeatureFlag.Source) -> String {
        switch source {
        case .phone: "Set on this phone"
        case .server: "From the server"
        case .appDefault: "The app's default"
        }
    }

    private static let localDataFooter = "Reset forgets what's saved on this phone and downloads it again. You stay "
        + "logged in. Break saved data is for testing: at the next launch the app can't read its saved data, and offers to start over."

    private static let docsFooter = "How the app is built and tested, and what the server it talks to offers. "
        + "They open in Safari."

    private static let breakExplanation = "For testing Start Over. What's saved on this phone is replaced with data "
        + "no version of the app can read, then downloaded again once you start over."

    private func breakSavedData() async {
        do {
            try await model.askToBreakSavedData()
            message = "At the next launch the saved data will be unreadable. Close the app from the app switcher, then open it."
        } catch {
            switch error {
            case .changesWaiting(let count):
                message = "\(count) change(s) haven't been sent yet. Send them first, so starting over can't lose them."
            }
        }
    }

    var body: some View {
        Form {
            Section {
                ForEach(FeatureFlag.allCases) { flag in
                    Toggle(isOn: Binding(
                        get: { flag.isEnabled() },
                        set: { enabled in
                            flag.set(enabled)
                            model.applyFeatureSwitches()
                            changes += 1
                        }
                    )) {
                        Text(flag.title)
                        Text(Self.describe(flag.source()))
                    }
                    .accessibilityIdentifier("developer.flag.\(flag.serverName)")
                }
                .id(changes)  // redraws the captions after a change
                if FeatureFlag.allCases.contains(where: { $0.source() == .phone }) {
                    Button("Use the server's switches") {
                        FeatureFlag.allCases.forEach { $0.clearPhoneSetting() }
                        model.applyFeatureSwitches()
                        changes += 1
                    }
                    .accessibilityIdentifier("developer.flags.reset")
                }
            } header: {
                Text("Feature switches")
            } footer: {
                Text("A switch set here wins over the server's. Some take effect at the next launch.")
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
                Button("Break saved data…", role: .destructive) { confirmingBreak = true }
                    .accessibilityIdentifier("developer.breakSavedData")
            } header: {
                Text("Local data")
            } footer: {
                Text(Self.localDataFooter)
            }

            // Below the actions, so what one did shows next to them, above the links.
            if let message {
                Section { Text(message).foregroundStyle(.secondary) }
            }

            Section {
                Link("This app's docs", destination: AppInfo.docsSite)
                    .accessibilityIdentifier("developer.docs")
                Link("The server's docs", destination: AppInfo.serverDocs)
                    .accessibilityIdentifier("developer.serverDocs")
            } header: {
                Text("Docs")
            } footer: {
                Text(Self.docsFooter)
            }
        }
        .navigationTitle("Developer")
        .task(id: pending.count) { refused = await model.refusedWorkouts() }
        .confirmationDialog("Reset local data?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) {
                Task {
                    await model.resetLocalData()
                    message = "Local data reset."
                }
            }
        } message: {
            Text(pending.isEmpty && refused == 0
                ? "Everything is downloaded again from the server."
                : "\(pending.count + refused) change(s) haven't been sent yet and will be lost.")
        }
        .confirmationDialog("Break saved data?", isPresented: $confirmingBreak, titleVisibility: .visible) {
            Button("Break at next launch", role: .destructive) { Task { await breakSavedData() } }
        } message: {
            Text(Self.breakExplanation)
        }
        .confirmationDialog("Switch server?", isPresented: $confirmingSwitch, titleVisibility: .visible) {
            Button("Log out", role: .destructive) { Task { await model.logOut() } }
        } message: {
            Text(pending.isEmpty && refused == 0
                ? "You'll be logged out, then you can log in to another server."
                : "You'll be logged out. \(pending.count + refused) change(s) haven't been sent yet and will be lost.")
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

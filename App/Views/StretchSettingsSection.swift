import SwiftData
import SwiftUI
import TerminatorKit

/// Settings › Post-run stretch (the server's 0.56.0): whether a run with no stretch after it
/// counts as missing one (and gets a reminder), and how long the stretch can wait. The cached
/// profile's, like the notification switches: it changes offline, through the outbox (0.22.0).
struct StretchSettingsSection: View {
    @Environment(AppModel.self) private var model
    @Query private var profiles: [CachedProfile]
    @Binding var message: String?

    /// Nil until the first pull after 0.22.0.
    private var settings: StretchSettings? { profiles.first?.stretch }

    var body: some View {
        Section {
            if let settings {
                Toggle(isOn: Binding(get: { settings.isOn }, set: { change(.stretch(on: $0)) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(StretchSettings.title)
                        Text(settings.lastSent.map { "Last reminder \($0.formatted(date: .abbreviated, time: .shortened))" }
                            ?? "No reminder yet")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("settings.stretch")
                Picker("Within", selection: Binding(
                    get: { settings.windowHours },
                    set: { change(.stretchWindow(hours: $0)) }
                )) {
                    ForEach(Array(UserDTO.stretchWindowRange), id: \.self) { hours in
                        Text(hours == 1 ? "1 hour" : "\(hours) hours").tag(hours)
                    }
                }
                .disabled(!settings.isOn)
                .accessibilityIdentifier("settings.stretch.window")
                if profiles.first?.waitsToBeSent(.stretch) == true { NotSentYetLabel() }
            } else {
                Text("Shows after the next sync.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Post-run stretch")
        } footer: {
            Text("A workout with “stretch” in its name, started within this long after a run ends, is its stretch. "
                + "Until there is one, the run needs a stretch, and a notification reminds you about an hour after it. "
                + "Off, no run needs one.")
        }
    }

    /// Shown at once from the cache and queued; which runs miss a stretch follows with the next
    /// pull after it's sent.
    private func change(_ update: PreferencesUpdate) {
        Task {
            do { try await model.setPreferences(update) } catch {
                message = error.localizedDescription
            }
        }
    }
}

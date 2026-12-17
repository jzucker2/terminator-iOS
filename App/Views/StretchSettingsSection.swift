import SwiftUI
import TerminatorKit

/// Settings › Post-run stretch (the server's 0.56.0): whether a run with no stretch after it
/// counts as missing one (and gets a reminder), and how long the stretch can wait. Read from the
/// server as it shows, like the notification switches: offline, there's nothing to change.
struct StretchSettingsSection: View {
    @Environment(AppModel.self) private var model
    @Binding var message: String?
    /// Nil while it's being read, or offline.
    @State private var settings: StretchSettings?
    /// Whether a read has finished (or failed): until then it's loading, not offline.
    @State private var readOnce = false
    /// Goes up with each change, so a read that started before one is dropped.
    @State private var changes = 0
    /// A change is on its way: the controls wait for it, so answers can't arrive out of order.
    @State private var saving = false

    var body: some View {
        Section {
            if let settings {
                Toggle(isOn: Binding(get: { settings.isOn }, set: { on in change(.stretch(on: on)) { $0.isOn = on } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(StretchSettings.title)
                        Text(settings.lastSent.map { "Last reminder \($0.formatted(date: .abbreviated, time: .shortened))" }
                            ?? "No reminder yet")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(saving)
                .accessibilityIdentifier("settings.stretch")
                Picker("Within", selection: Binding(
                    get: { settings.windowHours },
                    set: { hours in change(.stretchWindow(hours: hours)) { $0.windowHours = hours } }
                )) {
                    ForEach(Array(UserDTO.stretchWindowRange), id: \.self) { hours in
                        Text(hours == 1 ? "1 hour" : "\(hours) hours").tag(hours)
                    }
                }
                .disabled(saving || !settings.isOn)
                .accessibilityIdentifier("settings.stretch.window")
            } else if readOnce {
                Text("Needs the network.")
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        } header: {
            Text("Post-run stretch")
        } footer: {
            Text("A workout with “stretch” in its name, started within this long after a run ends, is its stretch. "
                + "Until there is one, the run needs a stretch, and a notification reminds you about an hour after it. "
                + "Off, no run needs one.")
        }
        .task { await read() }
    }

    private func read() async {
        let changesBefore = changes
        let read = try? await model.stretchSettings()
        guard !Task.isCancelled else { return }
        readOnce = true
        guard let read, changes == changesBefore else { return }
        settings = read
    }

    /// Shows the change at once, sends it, and shows what the server says; back as it was if
    /// it's refused.
    private func change(_ update: PreferencesUpdate, shown: (inout StretchSettings) -> Void) {
        guard !saving, var shownNow = settings else { return }
        saving = true
        changes += 1  // a read already on its way is older than this
        let before = settings
        shown(&shownNow)
        settings = shownNow
        Task {
            defer { saving = false }
            do {
                settings = try await model.setStretch(update)
            } catch {
                settings = before
                message = error.localizedDescription
            }
        }
    }
}

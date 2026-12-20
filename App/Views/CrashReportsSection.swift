import SwiftUI
import TerminatorKit

/// Settings' "Send crash reports": iOS's reports of a crash or a hang (MetricKit), sent to the
/// server's admins as bug reports. Off until turned on. What iOS reports goes in every bug
/// report the user makes either way.
struct CrashReportsSection: View {
    @Environment(AppModel.self) private var model
    /// Nil until read: the setting is kept with the reports, not in UserDefaults.
    @State private var isOn: Bool?
    /// The last change's save: each waits for the one before (only its save, never a send), so
    /// quick taps are saved in order and turning it off is saved at once.
    @State private var saving: Task<Void, Never>?

    var body: some View {
        Section {
            Toggle("Send crash reports", isOn: Binding(
                get: { isOn ?? false },
                set: { on in
                    isOn = on
                    let before = saving
                    let save = Task {
                        await before?.value
                        await model.saveSendsCrashReports(on)
                    }
                    saving = save
                    if on {
                        Task {
                            await save.value
                            await model.sendCrashReports()  // what's waiting, beside the next change
                        }
                    }
                }
            ))
            .disabled(isOn == nil)
            .accessibilityIdentifier("settings.crashReports")
        } footer: {
            Text("When iOS reports that the app crashed or hung (it does about once a day), send that to the "
                + "server's admins as a bug report: where in the app it happened, the app's and the phone's versions "
                + "and the facts a bug report has. No logs or health data, and at most \(DiagnosticsStore.sentPerDay) a day.")
        }
        .task { isOn = await model.diagnostics.sendsAutomatically }
    }
}

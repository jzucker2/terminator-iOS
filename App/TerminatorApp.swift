import BackgroundTasks
import SwiftData
import SwiftUI
import TerminatorKit

@main
struct TerminatorApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    static let refreshTaskID = "\(Bundle.main.bundleIdentifier ?? "terminator").refresh"

    var body: some Scene {
        WindowGroup {
            AppRoot(model: appDelegate.model)
                .onOpenURL { url in
                    Task { await appDelegate.model.open(url) }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Task { await appDelegate.model.refresh() }
                // Asked for here too, so there's one waiting even if the app is suspended before
                // the request below is taken.
                Task { await scheduleRefresh() }
            case .background:
                // submitTaskRequest is async: ask iOS for time to finish it before suspending.
                let time = BackgroundTask()
                time.begin(named: "Schedule refresh")
                Task {
                    await scheduleRefresh()
                    time.end()
                }
                LogArchive.saveInBackground()  // for the next bug report
            default:
                break
            }
        }
        .backgroundTask(.appRefresh(Self.refreshTaskID)) {
            await scheduleRefresh()
            await appDelegate.model.backgroundRefresh()
        }
    }

    /// Asks iOS for a background refresh in about an hour (it decides when).
    private func scheduleRefresh() async {
        guard FeatureFlag.backgroundRefresh.isEnabled() else { return }
        #if targetEnvironment(simulator)
        // The simulator has no background tasks: asking always fails there.
        Log.app.debug("Background refresh isn't available in the simulator.")
        #else
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        do {
            try await BGTaskScheduler.shared.submitTaskRequest(request)
        } catch {
            // Background refresh off in Settings, or too many requests: the app still syncs when opened.
            Log.app.error("Couldn't schedule a background refresh: \(error.localizedDescription, privacy: .public)")
        }
        #endif
    }
}

/// The app's views on the model's cache. The cache is replaced when the saved data starts over
/// or opens after the phone's first unlock, and the views are made again on the new one, so no
/// query keeps reading the old.
private struct AppRoot: View {
    let model: AppModel

    var body: some View {
        RootView()
            .environment(model)
            .modelContainer(model.container)
            .id(ObjectIdentifier(model.container))
    }
}

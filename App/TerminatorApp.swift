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
            RootView()
                .environment(appDelegate.model)
                .modelContainer(appDelegate.model.container)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Task { await appDelegate.model.refresh() }
            case .background:
                Task { await scheduleRefresh() }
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
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        do {
            try await BGTaskScheduler.shared.submitTaskRequest(request)
        } catch {
            // Background refresh off in Settings, or too many requests: the app still syncs when opened.
            Log.app.error("Couldn't schedule a background refresh: \(error.localizedDescription, privacy: .public)")
        }
    }
}

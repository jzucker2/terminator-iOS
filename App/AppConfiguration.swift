import Foundation
import SwiftData
import TerminatorKit
import UIKit

/// What the app runs against: the real server, keychain and HealthKit, or (for UI tests and
/// previews) the fake server and an in-memory store.
struct AppConfiguration {
    var transport: any HTTPTransport
    var credentials: any CredentialStore
    var inMemoryStore: Bool
    /// Apple Health, where the phone has it: HealthKit, or a fake for tests.
    var healthSource: (any HealthSource)?
    var usesPush: Bool
    /// Where the store is kept: the app's own place unless a test gives one.
    var storeURL: URL?
    /// A wait until the phone's protected data (the store's file) can be read.
    var protectedData = ProtectedData.device
    /// Where the last `GET /changes` cursor is kept: UserDefaults, or memory for the fake server
    /// (a new one each launch, which wouldn't know a cursor from the last).
    var changesCursors = ChangesCursors(defaults: .standard)
    /// Where the widget's snapshot is written (``WidgetSnapshot``): the app group's container, or
    /// nil for none (the fake server's runs, so a UI test never replaces the phone's widget).
    var widgetSnapshotURL: URL?
    /// Where Developer's "Break saved data" is asked for (``TerminatorStore/askToBreak(defaults:)``).
    var developerDefaults = UserDefaults.standard
    /// Where Activities' filter is remembered, or nil to forget it (the fake server's runs, so a
    /// UI test starts with every activity).
    var filterDefaults: UserDefaults? = .standard
    /// MetricKit's reports and "Send crash reports": the phone's own, or a new one in a folder
    /// of its own for the fake server, so a test never sees the phone's.
    var diagnostics = DiagnosticsStore.shared

    static let uiTestingArgument = "-ui-testing"
    /// With `-ui-testing`: log in at launch, for UI tests that aren't about logging in.
    static let uiTestingLoggedInArgument = "-ui-testing-logged-in"
    /// With `-ui-testing`: the fake server has nothing for today (no activity, no steps), for
    /// what Home says on a quiet day.
    static let uiTestingQuietDayArgument = "-ui-testing-quiet-day"

    /// Whether the app runs for UI tests (against the fake server).
    static var isUITesting: Bool {
        ProcessInfo.processInfo.arguments.contains(uiTestingArgument)
    }

    static func current(arguments: [String] = ProcessInfo.processInfo.arguments) -> AppConfiguration {
        if arguments.contains(uiTestingArgument) {
            let server = FakeTerminatorServer()
            if arguments.contains(uiTestingQuietDayArgument) {
                server.withState { state in
                    let calendar = Calendar.current
                    state.activities.removeAll { $0.startDate.map(calendar.isDateInToday) ?? false }
                    state.days.removeAll { $0.day == DayKey(date: .now) }
                }
            }
            return .fake(server: server)
        }
        return AppConfiguration(
            transport: URLSessionTransport(), credentials: KeychainCredentialStore(), inMemoryStore: false,
            healthSource: HealthKitSource.isAvailable ? HealthKitSource() : nil, usesPush: true,
            widgetSnapshotURL: WidgetSnapshot.url()
        )
    }

    /// The app's container. First, if Developer's "Break saved data" asked for it, the store on
    /// disk is replaced with one no version matches, so this open finds it as it would a real one.
    func openStore() -> (container: ModelContainer, problem: TerminatorStore.StoreProblem?) {
        if !inMemoryStore {
            switch TerminatorStore.breakIfAsked(defaults: developerDefaults, at: storeURL ?? TerminatorStore.storeURL) {
            case .broke: Log.app.notice("Broke the saved data, as asked in Settings › Developer")
            case .refusedChangesWaiting: Log.app.notice("Didn't break the saved data: changes were waiting to be sent")
            case .notBroken: break
            }
        }
        return TerminatorStore.makeAppContainer(inMemory: inMemoryStore, at: storeURL)
    }

    static func fake(
        server: FakeTerminatorServer = FakeTerminatorServer(), credentials: Credentials? = nil
    ) -> AppConfiguration {
        AppConfiguration(
            transport: server, credentials: InMemoryCredentialStore(credentials), inMemoryStore: true,
            healthSource: nil, usesPush: false, changesCursors: .inMemory(), filterDefaults: nil,
            diagnostics: DiagnosticsStore(folder: .temporaryDirectory.appending(path: "diagnostics-\(UUID().uuidString)"))
        )
    }
}

/// A wait until the phone's protected data can be read. Before the first unlock after a restart
/// it can't, so a launch in the background then can't open the store.
struct ProtectedData {
    /// Returns once it's available (at once if it already is).
    var becameAvailable: @MainActor () async -> Void

    static let device = ProtectedData(
        becameAvailable: {
            // Listening before looking, so an unlock between the two isn't missed.
            let unlocks = NotificationCenter.default.notifications(named: UIApplication.protectedDataDidBecomeAvailableNotification)
            guard !UIApplication.shared.isProtectedDataAvailable else { return }
            for await _ in unlocks { return }
        }
    )
}

extension DiagnosticsStore {
    /// The phone's, kept with the app's other files (not the cache: logging out keeps it).
    static let shared = DiagnosticsStore(folder: .applicationSupportDirectory.appending(path: "Diagnostics"))
}

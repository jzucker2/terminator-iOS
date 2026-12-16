import Foundation
import TerminatorKit
import UIKit

/// What the app runs against: the real server, keychain and HealthKit, or (for UI tests and
/// previews) the fake server and an in-memory store.
struct AppConfiguration {
    var transport: any HTTPTransport
    var credentials: any CredentialStore
    var inMemoryStore: Bool
    var usesHealthKit: Bool
    var usesPush: Bool
    /// Where the store is kept: the app's own place unless a test gives one.
    var storeURL: URL?
    /// Whether the phone's protected data (the store's file) can be read yet.
    var protectedData = ProtectedData.device

    static let uiTestingArgument = "-ui-testing"
    /// With `-ui-testing`: log in at launch, for UI tests that aren't about logging in.
    static let uiTestingLoggedInArgument = "-ui-testing-logged-in"

    static func current(arguments: [String] = ProcessInfo.processInfo.arguments) -> AppConfiguration {
        if arguments.contains(uiTestingArgument) {
            return .fake()
        }
        return AppConfiguration(
            transport: URLSessionTransport(), credentials: KeychainCredentialStore(), inMemoryStore: false,
            usesHealthKit: HealthSyncService.isAvailable, usesPush: true
        )
    }

    static func fake(
        server: FakeTerminatorServer = FakeTerminatorServer(), credentials: Credentials? = nil
    ) -> AppConfiguration {
        AppConfiguration(
            transport: server, credentials: InMemoryCredentialStore(credentials), inMemoryStore: true,
            usesHealthKit: false, usesPush: false
        )
    }
}

/// Whether the phone's protected data can be read, and a wait until it can. Before the first
/// unlock after a restart it can't, so a launch in the background then can't open the store.
struct ProtectedData {
    var isAvailable: @MainActor () -> Bool
    /// Returns once it's available (at once if it already is).
    var becameAvailable: @MainActor () async -> Void

    static let device = ProtectedData(
        isAvailable: { UIApplication.shared.isProtectedDataAvailable },
        becameAvailable: {
            // Listening before looking, so an unlock between the two isn't missed.
            let unlocks = NotificationCenter.default.notifications(named: UIApplication.protectedDataDidBecomeAvailableNotification)
            guard !UIApplication.shared.isProtectedDataAvailable else { return }
            for await _ in unlocks { return }
        }
    )
}

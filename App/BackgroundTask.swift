import UIKit

/// One request to iOS for time in the background, ended once: when the work is done, or when
/// iOS says time is up (whichever comes first).
@MainActor
final class BackgroundTask {
    private var id = UIBackgroundTaskIdentifier.invalid

    func begin(named name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [self] in
            end()  // out of time: the work stops where it is
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

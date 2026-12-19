import Foundation
import TerminatorKit
import WidgetKit

extension AppModel {
    /// Writes the widget's snapshot (today's steps and this week's activities, as Home shows
    /// them) where the widget reads it, and reloads the widget when it shows something new. After
    /// each sync, and as the app goes to the background, for changes made since.
    func updateWidget() async {
        guard let url = widgetSnapshotURL, phase == .loggedIn, let store = engine?.store else { return }
        let session = sessionNumber
        guard let snapshot = try? await store.widgetSnapshot() else { return }
        // Logged out meanwhile: the snapshot is the last account's, and the file is already gone.
        guard session == sessionNumber else { return }
        guard !snapshot.showsTheSame(as: WidgetSnapshot.read(from: url)) else { return }
        do {
            try snapshot.write(to: url)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.widgetKind)
        } catch {
            Log.app.error("Couldn't update the widget: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Deletes the snapshot at log out, so the widget asks to log in rather than showing the last
    /// account's steps.
    func forgetWidget() {
        guard let url = widgetSnapshotURL else { return }
        try? FileManager.default.removeItem(at: url)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.widgetKind)
    }
}

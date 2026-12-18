import SwiftUI
import TerminatorKit

/// Settings › Sync's "Get everything from Strava again": asks first (it re-pulls every activity,
/// which takes a while and uses the server's share of Strava's rate limit), then shows how the
/// server's job is getting on while Settings is open.
struct StravaFullSyncRows: View {
    @Environment(AppModel.self) private var model
    @State private var confirming = false

    private var underWay: Bool { model.stravaSync?.isUnderWay == true }

    var body: some View {
        Button {
            confirming = true
        } label: {
            HStack {
                Text("Get everything from Strava again")
                if underWay {
                    Spacer()
                    ProgressView()
                }
            }
        }
        .disabled(underWay || model.isOffline)
        .accessibilityIdentifier("settings.stravaFullSync")
        .confirmationDialog("Get everything from Strava again?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Get everything again") { Task { await model.startFullStravaSync() } }
                .accessibilityIdentifier("settings.stravaFullSync.confirm")
        } message: {
            Text("The server pulls every activity from Strava again, as when Strava was first linked. "
                + "It can take a while; new activities keep coming as usual meanwhile.")
        }
        .task(id: model.stravaSync?.jobID) { await model.followStravaSync() }
        if let text = model.stravaSync?.text {
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("settings.stravaFullSync.status")
        }
    }
}

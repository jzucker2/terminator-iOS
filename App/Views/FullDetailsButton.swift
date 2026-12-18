import SwiftUI
import TerminatorKit

/// An activity's "Get its full details": a sync stores only Strava's summary, so the server
/// fetches the rest (the description, laps, splits, best efforts) on a tap (the server's 0.68.0).
/// Once it has them, "Get them again", for an activity changed on Strava since (0.24.0). Online
/// only, and it says what came of it.
struct FullDetailsButton: View {
    @Environment(AppModel.self) private var model
    let activity: CachedActivity

    private var state: ActivityRequestState? { model.fullDetails[activity.remoteID] }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            let again = activity.detailsFetchedAt != nil
            Button {
                Task { await model.getFullDetails(activity.remoteID) }
            } label: {
                if again {
                    Label("Get them again from Strava", systemImage: "arrow.clockwise")
                } else {
                    Label("Get its full details from Strava", systemImage: "arrow.down.circle")
                }
            }
            .buttonStyle(.bordered)
            .disabled(state?.sending == true)
            .accessibilityIdentifier(again ? "activity.fullDetails.again" : "activity.fullDetails")
            if let message = state?.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("activity.fullDetails.message")
            }
        }
        // A note saying they'll come, or why they didn't, is out of date once new ones are here.
        .onChange(of: activity.detailsFetchedAt) {
            if state?.sending != true { model.fullDetails[activity.remoteID]?.message = nil }
        }
    }
}

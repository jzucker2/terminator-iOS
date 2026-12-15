import SwiftUI
import TerminatorKit

extension Color {
    /// Strava's orange, for "View on Strava" (its brand guidelines).
    static let strava = Color(red: StravaLink.orange.red, green: StravaLink.orange.green, blue: StravaLink.orange.blue)
}

extension View {
    /// Tints today's rows in a list, so what's new is easy to find. The row also says "Today"
    /// in words (``DisplayFormat/day(_:format:now:calendar:)``), never by its tint alone.
    func todayHighlight(_ date: Date?) -> some View {
        listRowBackground(
            date.map { DisplayFormat.isToday($0) } == true ? Color.accentColor.opacity(0.12) : nil
        )
    }
}

/// "View on Strava", as Strava's API agreement asks of apps showing its data: its words, in its
/// orange, opening the activity in the Strava app or on its site.
struct ViewOnStravaLink: View {
    let stravaID: Int64

    var body: some View {
        Link(destination: StravaLink.activity(stravaID)) {
            Text("View on Strava")
                .fontWeight(.semibold)
                .foregroundStyle(Color.strava)
        }
        .accessibilityIdentifier("activity.strava")
    }
}

import Foundation

extension FakeTerminatorServer {
    /// A made-up loop of about 2 km through a park, in Google's encoded polyline format.
    static let sampleRoute = "syueFf_mjVsIkR_NoFcLzJ_DbVjHrSzO~CbLkMjCkR"

    /// What the sample data adds to the first run beyond its summary: weather and air quality,
    /// and a route recorded on a Garmin, so its page shows the map with Garmin's attribution.
    static func addSampleExtras(_ state: inout State) {
        addSampleConditions(&state)
        guard !state.activities.isEmpty else { return }
        state.activities[0].summaryPolyline = sampleRoute
        state.activities[0].attribution = "Garmin Forerunner 265"
    }
}

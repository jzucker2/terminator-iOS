import Foundation
import Testing
@testable import TerminatorKit

/// Reading an activity's laps, splits and best efforts from `raw`: Strava's own payload, which
/// the app reads leniently, so its shape can never fail an activity.
@Suite struct ActivityDetailsTests {
    /// The shape of Strava's DetailedActivity (made-up values), with keys the app doesn't read.
    static let detail = """
    {
      "id": "0b5e8c1e-2d5f-4c6a-9a51-6f6d5c0e7a10", "strava_id": 1234567, "name": "Tempo Tuesday",
      "sport_type": "Run", "details_fetched_at": "2026-12-15T07:30:00.123456Z",
      "calories_kcal": 812.0, "average_temp_c": 14.5, "perceived_exertion": 6.0, "missing": [],
      "raw": {
        "id": 1234567, "description": "Steady", "calories": 812, "device_name": "Example watch",
        "laps": [
          {"id": 1, "name": "Lap 1", "lap_index": 1, "distance": 4023.4, "moving_time": 1100,
           "elapsed_time": 1120, "average_speed": 3.66, "average_heartrate": 146.2, "total_elevation_gain": 12.0},
          {"id": 2, "name": "Lap 2", "lap_index": 2, "distance": 4023.4, "moving_time": 1050, "elapsed_time": 1050,
           "average_speed": 3.83}
        ],
        "splits_metric": [
          {"distance": 1000.2, "elapsed_time": 280, "elevation_difference": 3.1, "moving_time": 278,
           "split": 1, "average_speed": 3.6, "average_heartrate": 150.1, "pace_zone": 2}
        ],
        "splits_standard": [{"distance": 1609.5, "elapsed_time": 450, "moving_time": 447, "split": 1, "average_speed": 3.6}],
        "best_efforts": [
          {"id": 9, "name": "1K", "elapsed_time": 265, "moving_time": 265, "distance": 1000, "pr_rank": null},
          {"id": 10, "name": "5K", "elapsed_time": 1380, "moving_time": 1380, "distance": 5000, "pr_rank": 1}
        ],
        "segment_efforts": [{"id": 11}]
      }
    }
    """

    @Test func readsLapsSplitsAndBestEffortsFromRaw() throws {
        let activity = try JSONCoding.makeDecoder().decode(ActivityDTO.self, from: Data(Self.detail.utf8))
        #expect(activity.caloriesKcal == 812 && activity.averageTempC == 14.5 && activity.perceivedExertion == 6)
        let details = try #require(activity.details)
        #expect(details.laps.map(\.name) == ["Lap 1", "Lap 2"])
        #expect(details.laps[0].movingTimeSeconds == 1100 && details.laps[1].averageHeartrate == nil)
        #expect(details.splitsMetric.first?.elevationDifferenceMeters == 3.1)
        #expect(details.splits(in: .metric).count == 1 && details.splits(in: .imperial).first?.distanceMeters == 1609.5)
        #expect(details.bestEfforts.map(\.prRank) == [nil, 1])
    }

    /// A split shorter than the unit (the last, usually) is called by its length, not its number,
    /// written as the phone's language writes numbers. A fixed locale, so it passes on any Mac.
    @Test func aShortSplitShowsItsLength() {
        let english = Locale(identifier: "en_US")
        func label(_ split: ActivityDetails.Split, _ position: Int, _ units: UnitSystem, _ locale: Locale = english) -> String {
            split.label(position: position, units: units, locale: locale)
        }
        #expect(label(.init(split: 8, distanceMeters: 1000.4), 8, .metric) == "8")
        #expect(label(.init(split: 9, distanceMeters: 42), 9, .metric) == "0.04")
        #expect(label(.init(distanceMeters: 1609.5), 3, .imperial) == "3")
        #expect(label(.init(split: 5, distanceMeters: 804.7), 5, .imperial) == "0.50")
        #expect(label(.init(split: 2), 2, .metric) == "2")  // no distance: its number
        #expect(label(.init(split: 9, distanceMeters: 42), 9, .metric, Locale(identifier: "de_DE")) == "0,04")
    }

    /// A list of an unexpected shape is left empty, a value of another type left out: the
    /// activity still reads.
    @Test func aShapeItDoesntExpectLeavesThatPartEmpty() throws {
        let odd = Self.detail
            .replacingOccurrences(of: #""splits_standard": [{"#, with: #""splits_standard": "none", "x": [{"#)
            .replacingOccurrences(of: #""average_speed": 3.83"#, with: #""average_speed": "fast""#)
        let activity = try JSONCoding.makeDecoder().decode(ActivityDTO.self, from: Data(odd.utf8))
        let details = try #require(activity.details)
        #expect(details.splitsStandard.isEmpty)
        #expect(details.laps.count == 2 && details.laps[1].averageSpeed == nil)
        #expect(details.splitsMetric.count == 1)
    }

    /// An activity from a page or `/changes` has no `raw`; one before its full details are
    /// fetched has a summary's, with nothing in it.
    @Test func noRawOrASummarysIsNothingToShow() throws {
        let summary = #"{"id": "0b5e8c1e-2d5f-4c6a-9a51-6f6d5c0e7a10", "strava_id": 1, "missing": [], "raw": {"id": 1}}"#
        #expect(try JSONCoding.makeDecoder().decode(ActivityDTO.self, from: Data(summary.utf8)).details?.isEmpty == true)
        let listed = #"{"id": "0b5e8c1e-2d5f-4c6a-9a51-6f6d5c0e7a10", "strava_id": 1, "missing": []}"#
        #expect(try JSONCoding.makeDecoder().decode(ActivityDTO.self, from: Data(listed.utf8)).details == nil)
    }
}

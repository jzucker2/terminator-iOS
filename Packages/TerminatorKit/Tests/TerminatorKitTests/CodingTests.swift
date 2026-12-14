import Foundation
import Testing
@testable import TerminatorKit

@Suite("Decoding the server's JSON")
struct CodingTests {
    @Test("Dates with microseconds, offsets, or neither", arguments: [
        ("2026-12-07T18:02:11.123456Z", 1_796_666_531.123),
        ("2026-12-07T18:02:11Z", 1_796_666_531.0),
        ("2026-12-07T10:02:11-08:00", 1_796_666_531.0),
        ("2026-12-07T18:02:11.5+00:00", 1_796_666_531.5),
        ("2026-12-07T18:02:11", 1_796_666_531.0)
    ])
    func parsesServerDates(raw: String, expected: Double) throws {
        let date = try #require(ServerDate.parse(raw))
        #expect(abs(date.timeIntervalSince1970 - expected) < 0.001)
    }

    @Test func rejectsNonDates() {
        #expect(ServerDate.parse("2026-12-07") == nil)
        #expect(ServerDate.parse("yesterday") == nil)
    }

    @Test func decodesAnActivityAndIgnoresUnknownKeys() throws {
        let json = Data("""
        {"id": "6f0c1d2e-8a4b-4c3d-9e5f-1a2b3c4d5e6f", "strava_id": 123, "name": "Morning Run",
         "local_name": "Hill repeats", "sport_type": "Run", "start_date": "2026-12-07T18:02:11.123456Z",
         "distance_m": 8042.5, "moving_time_s": 2580, "generic_name": false, "attribution": null,
         "something_new": {"nested": true}}
        """.utf8)
        let activity = try JSONCoding.makeDecoder().decode(ActivityDTO.self, from: json)
        #expect(activity.displayName == "Hill repeats")
        #expect(activity.distanceMeters == 8042.5)
        #expect(activity.genericName == false)
    }

    @Test func decodesDays() throws {
        let json = Data("""
        [{"day": "2026-12-11", "steps": 12840, "running_steps": 5210, "walking_steps": 7630,
          "walking_running_distance_m": 9800.0, "flights_climbed": null, "active_energy_kcal": 812}]
        """.utf8)
        let days = try JSONCoding.makeDecoder().decode([DayDTO].self, from: json)
        #expect(days.first?.day.rawValue == "2026-12-11")
        #expect(days.first?.flightsClimbed == nil)
    }

    @Test func deviceUpdateSendsNullOnlyWhenClearing() throws {
        let encoder = JSONCoding.makeEncoder()
        let clearing = String(bytes: try encoder.encode(DeviceUpdate(clearPushToken: true)), encoding: .utf8)
        #expect(clearing == #"{"push_token":null}"#)
        let naming = String(bytes: try encoder.encode(DeviceUpdate(name: "Ada's iPhone")), encoding: .utf8)
        #expect(naming == #"{"name":"Ada's iPhone"}"#)
    }

    @Test func dayKeysRoundTrip() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 23)))
        let key = DayKey(date: date, calendar: calendar)
        #expect(key.rawValue == "2026-03-09")
        #expect(key.date(calendar: calendar) == calendar.startOfDay(for: date))
    }

    @Test func serverErrorsKeepTheirDetail() throws {
        let decoder = JSONDecoder()
        let plain = try decoder.decode(ServerErrorBody.self, from: Data(#"{"detail": "Inactive user"}"#.utf8))
        #expect(plain.message == "Inactive user")
        let validation = try decoder.decode(
            ServerErrorBody.self, from: Data(#"{"detail": [{"msg": "too short"}, {"msg": "bad"}]}"#.utf8)
        )
        #expect(validation.message == "too short; bad")
    }
}

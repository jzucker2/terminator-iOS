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
         "distance_m": 8042.5, "moving_time_s": 2580, "generic_name": false, "attribution": null, "missing": [],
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

    /// The server's days are Gregorian, whatever calendar the phone uses: one given a Buddhist,
    /// Japanese or Hebrew calendar writes and reads the same day as a Gregorian one, in its time zone.
    @Test("Day keys are Gregorian in any calendar", arguments: [Calendar.Identifier.buddhist, .japanese, .hebrew])
    func dayKeysAreGregorian(_ identifier: Calendar.Identifier) throws {
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = tokyo
        var other = Calendar(identifier: identifier)
        other.timeZone = tokyo
        // Late on the 17th in Tokyo: the day comes from the calendar's time zone too.
        let date = try #require(gregorian.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 23, minute: 30)))
        let key = DayKey(date: date, calendar: other)
        #expect(key.rawValue == "2026-12-17")
        #expect(key.date(calendar: other) == gregorian.startOfDay(for: date))
        #expect(DayKey(rawValue: "2026-12-17")?.date(calendar: other)?.timeIntervalSince1970 == 1_797_433_200)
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

    @Test func anActivityEditSendsOnlyWhatChanged() throws {
        let body = try JSONCoding.makeEncoder().encode(ActivityEdit(sportType: "Run", commute: false))
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(Set(json.keys) == ["sport_type", "commute"])

        let removing = try JSONCoding.makeEncoder().encode(ActivityEdit(removeGear: true))
        let removal = try #require(try JSONSerialization.jsonObject(with: removing) as? [String: Any])
        #expect(Set(removal.keys) == ["remove_gear"])
    }

    @Test func activityEditsMergeWithTheNewerWinning() {
        let first = ActivityEdit(sportType: "Run", gearID: "g1", description: "Easy")
        #expect(first.merged(with: ActivityEdit(sportType: "Walk")) == ActivityEdit(sportType: "Walk", gearID: "g1", description: "Easy"))
        #expect(first.merged(with: ActivityEdit(removeGear: true)).gearID == nil)
        #expect(ActivityEdit(removeGear: true).merged(with: ActivityEdit(gearID: "g2")) == ActivityEdit(gearID: "g2"))
    }

    @Test func decodesGear() throws {
        let json = Data("""
        [{"strava_id": "g1001", "kind": "shoe", "name": null, "brand_name": "Example", "model_name": "Trainer 2",
          "active": true, "default": true, "distance_m": 412000.5}]
        """.utf8)
        let gear = try JSONCoding.makeDecoder().decode([GearDTO].self, from: json)
        #expect(gear.first?.displayName == "Example Trainer 2")
        #expect(gear.first?.isDefault == true)
    }
}

@Suite("Activity names")
struct ActivityNameTests {
    @Test("Tidied as the server tidies them", arguments: [
        ("Hill repeats", "Hill repeats"),
        ("Hill repeats   ", "Hill repeats"),
        ("  Hill repeats", "Hill repeats"),
        ("Hill   repeats", "Hill repeats"),
        ("Hill\trepeats\n", "Hill repeats"),
        ("Hill\nrepeats", "Hill repeats"),
        ("Hill\u{00A0}repeats\u{2003}", "Hill repeats")  // no-break and em spaces, as Python's split()
    ])
    func tidies(name: String, tidied: String) throws {
        #expect(ActivityName.tidy(name) == tidied)
        #expect(try ActivityName.validated(name) == tidied)
    }

    @Test("Blank names are refused", arguments: ["", " ", "   ", "\t", "\n", " \n\t ", "\u{00A0}"])
    func refusesBlank(name: String) {
        #expect(throws: ActivityNameError.blank) { try ActivityName.validated(name) }
        #expect(!ActivityName.isValid(name))
    }

    @Test func refusesTooLong() throws {
        #expect(try ActivityName.validated(String(repeating: "a", count: 255)).count == 255)
        #expect(throws: ActivityNameError.tooLong) { try ActivityName.validated(String(repeating: "a", count: 256)) }
        // Padding doesn't count: it's tidied away first.
        #expect(ActivityName.isValid(String(repeating: "a", count: 255) + "   "))
    }

    @Test func aRenameTypedIntoANotificationIsTidied() throws {
        let payload = try #require(PushPayload.from(userInfo: ["terminator": ["v": 2, "rename": true]]))
        #expect(PushAction(identifier: "rename", text: "  Hill   repeats \n", payload: payload) == .rename("Hill repeats"))
        #expect(PushAction(identifier: "rename", text: "   ", payload: payload) == .rename(""))
        #expect(PushAction(identifier: "rename", text: nil, payload: payload) == .rename(""))
    }
}

/// How the server tidies names, case by case: its `tests/name_cases.json` (the server's 0.57.0),
/// copied into `Resources/` as it is. The server checks its `names.tidy` against every case; this
/// checks `ActivityName.tidy`. When the server changes how it tidies it adds cases there and
/// opens an issue here to copy the file again. Never add a case only here: send it to the
/// server's file instead.
@Suite("Activity names, as the server tidies them")
struct ServerNameTidyingTests {
    struct Cases: Decodable {
        struct Case: Decodable, CustomTestStringConvertible {
            var name: String
            var tidied: String
            var note: String?

            var testDescription: String { note ?? name.debugDescription }
        }

        var cases: [Case]
    }

    static let cases: [Cases.Case] = {
        // A test fails below if the file is missing or doesn't read: there are no cases then.
        guard let url = Bundle.module.url(forResource: "name_cases", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode(Cases.self, from: data).cases) ?? []
    }()

    @Test func theServersCasesAreThere() {
        #expect(Self.cases.count >= 50)
    }

    @Test("Each name tidies as the server's names.tidy does", arguments: cases)
    func tidiesAsTheServer(_ example: Cases.Case) {
        // By Unicode scalars: equal Strings can differ in scalars (a composed é and e + accent).
        #expect(ActivityName.tidy(example.name).unicodeScalars.map(\.value) == example.tidied.unicodeScalars.map(\.value))
        #expect(ActivityName.isValid(example.name) == !example.tidied.isEmpty)
    }
}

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

    @Test("Sport types read as words", arguments: [
        ("TrailRun", "Trail run"), ("Run", "Run"), ("EBikeRide", "E-bike ride"), ("WeightTraining", "Weight training")
    ])
    func sportTypeNames(raw: String, shown: String) {
        #expect(SportType.displayName(raw) == shown)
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

/// The server's own `services/names.tidy` (its 0.46.0, at 90c05ff), run on these names: what it answered,
/// as it answered. Regenerate them from the server's code when it changes how it tidies.
@Suite("Activity names, as the server tidies them")
struct ServerNameTidyingTests {
    static let cases: [(String, String)] = [
        ("Hill repeats", "Hill repeats"),
        ("  Hill   repeats \u{A}", "Hill repeats"),
        ("Hill\u{9}repeats", "Hill repeats"),
        ("Hill\u{A0}repeats\u{2003}", "Hill repeats"),
        ("", ""),
        ("   ", ""),
        ("\u{200B}", ""),
        ("\u{FEFF}", ""),
        ("\u{200B}\u{200B} ", ""),
        (" \u{200B}Hill\u{200B} ", "Hill"),
        ("\u{FEFF}Hill repeats\u{FEFF}", "Hill repeats"),
        ("Hill\u{0} re\u{7}peats\u{7F}", "Hill repeats"),
        ("\u{1C}Hill\u{1D}repeats\u{1F}", "Hill repeats"),
        ("Hill\u{85}repeats", "Hill repeats"),
        ("Family \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", "Family \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"),
        ("\u{1F468}\u{200D}\u{1F469}\u{200D}", "\u{1F468}\u{200D}\u{1F469}"),
        (
            "Run \u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}",
            "Run \u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}"
        ),
        ("Run \u{E0067}\u{E0062}\u{E007F}", "Run"),
        (
            "Run \u{1F3F4}\u{FE0F}\u{E0067}\u{E0062}\u{E0077}\u{E006C}\u{E0073}\u{E007F}",
            "Run \u{1F3F4}\u{FE0F}\u{E0067}\u{E0062}\u{E0077}\u{E006C}\u{E0073}\u{E007F}"
        ),
        ("\u{1F3F4}\u{FE0F}\u{E0067}\u{E0062}\u{E007F}", "\u{1F3F4}\u{FE0F}\u{E0067}\u{E0062}\u{E007F}"),
        ("Run \u{FE0F}\u{E0067}\u{E007F}", "Run \u{FE0F}"),
        ("Run \u{1F3F4}\u{FE0F}", "Run \u{1F3F4}\u{FE0F}"),
        ("Run \u{1F3F4}\u{FE0F}\u{FE0F}\u{E0067}\u{E007F}", "Run \u{1F3F4}\u{FE0F}\u{FE0F}"),
        ("\u{202E}Run\u{202C}", "Run"),
        ("Run\u{200E}", "Run"),
        ("a\u{200B}b", "a\u{200B}b"),
        ("Caf\u{E9} run", "Caf\u{E9} run"),
        ("Cafe\u{301} run", "Cafe\u{301} run"),
        ("\u{1F3C3} Long run \u{1F525}", "\u{1F3C3} Long run \u{1F525}"),
        (  // Scotland's flag with a variation selector
            "Run \u{1F3F4}\u{FE0F}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}",
            "Run \u{1F3F4}\u{FE0F}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}"
        ),
        (  // the flag alone is a name
            "\u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}",
            "\u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}"
        ),
        (  // tags after a heart: no flag
            "Run \u{2764}\u{FE0F}\u{E0067}\u{E007F}",
            "Run \u{2764}\u{FE0F}"
        )
    ]

    @Test("Each name tidies as the server's names.tidy does", arguments: cases)
    func tidiesAsTheServer(name: String, tidied: String) {
        #expect(ActivityName.tidy(name).unicodeScalars.map(\.value) == tidied.unicodeScalars.map(\.value))
        #expect(ActivityName.isValid(name) == !tidied.isEmpty)
    }
}

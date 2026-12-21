import Foundation
import Testing

@testable import TerminatorKit

@Suite("What needs doing, today, and Strava")
struct NeedsDoingTests {
    @Test func gapsReadAsWords() {
        #expect(ActivityGap.summary([.shoes, .name]) == "Needs shoes and a name")
        #expect(ActivityGap.summary([.preset]) == "Needs a preset")
        #expect(ActivityGap.summary([.shoes, .stretch]) == "Needs shoes and a stretch")
    }

    @Test func aTapOnHomeGoesWhereTheFirstGapCanBeFixed() {
        #expect(ActivityGap.fix(for: [.shoes, .name]) == .edit)
        #expect(ActivityGap.fix(for: [.name, .shoes]) == .rename)
        #expect(ActivityGap.fix(for: [.preset]) == .rename)
        // A stretch is another activity: a gap the run itself can fix comes first, else its page.
        #expect(ActivityGap.fix(for: [.stretch, .shoes]) == .edit)
        #expect(ActivityGap.fix(for: [.stretch]) == .open)
        #expect(ActivityGap.fix(for: []) == .open)
    }

    @Test func activitiesReadWhatTheyreMissing() throws {
        let json = #"{"id": "6f0c1d2e-8a4b-4c3d-9e5f-1a2b3c4d5e6f", "strava_id": 1, "missing": ["shoes", "name", "gloves"]}"#
        let dto = try JSONCoding.makeDecoder().decode(ActivityDTO.self, from: Data(json.utf8))
        #expect(dto.missing == ["shoes", "name", "gloves"])
        let cached = CachedActivity(dto: dto)
        #expect(cached.missing == [.shoes, .name])  // what the app doesn't know is left out

        let none = #"{"id": "6f0c1d2e-8a4b-4c3d-9e5f-1a2b3c4d5e6f", "strava_id": 1, "missing": []}"#
        let finished = CachedActivity(dto: try JSONCoding.makeDecoder().decode(ActivityDTO.self, from: Data(none.utf8)))
        #expect(finished.missing == [] && finished.missingRaw == nil)
    }

    @Test func aChangeHereClearsWhatItGives() throws {
        let json = #"{"id": "6f0c1d2e-8a4b-4c3d-9e5f-1a2b3c4d5e6f", "strava_id": 1, "missing": ["shoes", "name", "preset"]}"#
        let cached = CachedActivity(dto: try JSONCoding.makeDecoder().decode(ActivityDTO.self, from: Data(json.utf8)))
        cached.applyRename("Hill repeats", preset: false)
        #expect(cached.missing == [.shoes, .preset])
        cached.applyRename("Leg Day", preset: true)
        #expect(cached.missing == [.shoes])
        #expect(cached.presetName == "Leg Day")
        // Shoes are the server's to judge: the default ones still count as missing.
        cached.apply(ActivityEdit(gearID: "g1002"))
        #expect(cached.missing == [.shoes])
        cached.missing = []
        #expect(cached.missingRaw == nil)
    }

    @Test func aTypedNameThatsAPresetIsFoundAsTheServerFindsIt() {
        let presets = NamePresets(presets: ["Workout": ["Leg Day", "Back & Bis"], "Yoga": ["Flow"]], defaults: false)
        #expect(presets.find("  leg   day ") == "Leg Day")
        #expect(presets.find("FLOW") == "Flow")
        #expect(presets.find("Legs") == nil)
        #expect(presets.forSport("Workout") == ["Leg Day", "Back & Bis"])
        #expect(presets.forSport("Run").isEmpty)
    }

    @Test func todaySaysTodayInWords() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 0, minute: 30)))
        let lateYesterday = now.addingTimeInterval(-3600)
        #expect(DisplayFormat.isToday(now.addingTimeInterval(60), now: now, calendar: calendar))
        #expect(!DisplayFormat.isToday(lateYesterday, now: now, calendar: calendar))
        #expect(DisplayFormat.day(now, format: .dateTime.month().day(), now: now, calendar: calendar) == "Today")
        #expect(DisplayFormat.day(lateYesterday, format: .dateTime.month().day(), now: now, calendar: calendar) != "Today")
    }

    @Test func gearSaysWhenItWasLastUsed() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 9)))
        let earlier = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 7)))
        let lastYear = try #require(calendar.date(from: DateComponents(year: 2025, month: 3, day: 3, hour: 7)))
        var format = Date.FormatStyle.dateTime.month(.abbreviated).day()
        format.timeZone = calendar.timeZone
        #expect(DisplayFormat.lastUsed(now.addingTimeInterval(-3600), now: now, calendar: calendar) == "Last used today")
        #expect(DisplayFormat.lastUsed(earlier, now: now, calendar: calendar) == "Last used " + earlier.formatted(format))
        #expect(DisplayFormat.lastUsed(lastYear, now: now, calendar: calendar) == "Last used " + lastYear.formatted(format.year()))
        #expect(DisplayFormat.lastUsed(lastYear, now: now, calendar: calendar).contains("2025"))
    }

    @Test func aStartSaysItsDayAndTimeInThePhonesZone() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 9)))
        let early = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 7, minute: 42)))
        var time = Date.FormatStyle.dateTime.hour().minute()
        time.timeZone = calendar.timeZone
        #expect(DisplayFormat.start(early, now: now, calendar: calendar) == "Today " + early.formatted(time))
        let lastWeek = early.addingTimeInterval(-86400 * 3)
        #expect(!DisplayFormat.start(lastWeek, now: now, calendar: calendar).hasPrefix("Today"))
        #expect(DisplayFormat.start(lastWeek, now: now, calendar: calendar).hasSuffix(lastWeek.formatted(time)))
    }

    @Test func onlyRunsAreRuns() {
        #expect(SportType.isRun("Run") && SportType.isRun("TrailRun") && SportType.isRun("VirtualRun"))
        #expect(!SportType.isRun("Walk") && !SportType.isRun("WeightTraining") && !SportType.isRun(nil))
    }

    /// The quick menu's gear: shoes on foot, bikes on a ride, none for a workout or yoga.
    @Test func eachSportsKindOfGear() {
        #expect(["Run", "TrailRun", "VirtualRun", "Walk", "Hike"].allSatisfy { SportType.gearKind($0) == "shoe" })
        #expect(["Ride", "GravelRide", "VirtualRide"].allSatisfy { SportType.gearKind($0) == "bike" })
        #expect(["Workout", "Yoga", "WeightTraining", "Swim", ""].allSatisfy { SportType.gearKind($0) == nil })
        #expect(SportType.gearKind(nil) == nil)
    }

    @Test func stravaLinksToTheActivity() {
        #expect(StravaLink.activity(1_234_567).absoluteString == "https://www.strava.com/activities/1234567")
    }
}

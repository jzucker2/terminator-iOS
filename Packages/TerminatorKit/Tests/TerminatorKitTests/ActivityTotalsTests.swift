import Foundation
import Testing
@testable import TerminatorKit

/// Activities' filter (the cached list and the totals' query) and `GET /activities/totals`.
@Suite("Activity filters and totals")
struct ActivityTotalsTests {
    let server = FakeTerminatorServer()
    let api: APIClient
    /// Thursday, Dec 17, 2026, noon, in a fixed zone so the date ranges don't depend on the Mac's.
    let now = Date(timeIntervalSince1970: 1_797_508_800)
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    init() {
        api = APIClient(transport: server, credentials: InMemoryCredentialStore())
    }

    func logIn() async throws {
        try await api.logIn(
            server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
            device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        )
    }

    func day(_ raw: String) throws -> Date {
        try #require(DayKey(rawValue: raw)?.date(calendar: calendar))
    }

    /// Whether older activities could match, for each kind of filter: only dates rule them out.
    @Test(arguments: ActivityFilter.DateRange.allCases)
    func onlyDatesRuleOutOlderActivities(dates: ActivityFilter.DateRange) {
        let now = Date.now
        for filter in [
            ActivityFilter(dates: dates), ActivityFilter(sportTypes: ["Swim"], dates: dates), ActivityFilter(gearIDs: ["g1"], dates: dates)
        ] {
            #expect(filter.mayMatch(asOldAs: nil, now: now))  // not known yet
            #expect(filter.mayMatch(asOldAs: now, now: now))
            guard let first = dates.after(now: now) else {
                #expect(filter.mayMatch(asOldAs: .distantPast, now: now))  // all time
                continue
            }
            #expect(filter.mayMatch(asOldAs: first, now: now))  // one more could share that very time
            #expect(!filter.mayMatch(asOldAs: first - 1, now: now))
            #expect(!filter.mayMatch(asOldAs: .distantPast, now: now))
        }
    }

    @Test func theFilterIsRememberedUntilItsEmpty() throws {
        let suite = "filter-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(ActivityFilter.saved(in: defaults).isEmpty)
        let filter = ActivityFilter(sportTypes: ["Running", "Yoga"], gearIDs: ["g1"], dates: .thisYear)
        filter.save(in: defaults)
        #expect(ActivityFilter.saved(in: defaults) == filter)  // with the group's sports worked out again
        // A date range from a later version is all.
        defaults.set(Data(#"{"sportTypes":["Run"],"gearIDs":[],"dates":"lastCentury"}"#.utf8), forKey: ActivityFilter.defaultsKey)
        #expect(ActivityFilter.saved(in: defaults) == ActivityFilter(sportTypes: ["Run"]))
        ActivityFilter().save(in: defaults)
        #expect(defaults.data(forKey: ActivityFilter.defaultsKey) == nil)
    }

    @Test func dateRangesStartOnTheirFirstDay() throws {
        #expect(ActivityFilter.DateRange.all.after(now: now, calendar: calendar) == nil)
        #expect(ActivityFilter.DateRange.last4Weeks.after(now: now, calendar: calendar) == (try day("2026-11-20")))
        #expect(ActivityFilter.DateRange.last3Months.after(now: now, calendar: calendar) == (try day("2026-09-18")))
        #expect(ActivityFilter.DateRange.last12Months.after(now: now, calendar: calendar) == (try day("2025-12-18")))
        #expect(ActivityFilter.DateRange.thisYear.after(now: now, calendar: calendar) == (try day("2026-01-01")))
    }

    @Test func theFilterMatchesAsTheServerDoes() throws {
        let runs = ActivityFilter(sportTypes: ["Run", ActivityFilter.noSport])
        #expect(runs.matches(sportType: "Run", gearID: nil, startDate: now))
        #expect(runs.matches(sportType: nil, gearID: nil, startDate: now))  // "unknown": none
        #expect(runs.matches(sportType: "", gearID: nil, startDate: now))
        #expect(!runs.matches(sportType: "Ride", gearID: nil, startDate: now))
        let shoes = ActivityFilter(gearIDs: ["g1", ActivityFilter.noGear])
        #expect(shoes.matches(sportType: "Run", gearID: "g1", startDate: now))
        #expect(shoes.matches(sportType: "Run", gearID: nil, startDate: now))  // "none": no gear
        #expect(!shoes.matches(sportType: "Run", gearID: "g2", startDate: now))
        let recent = ActivityFilter(dates: .last4Weeks)
        #expect(recent.matches(sportType: "Run", gearID: nil, startDate: try day("2026-11-20"), now: now, calendar: calendar))
        #expect(!recent.matches(sportType: "Run", gearID: nil, startDate: try day("2026-11-19"), now: now, calendar: calendar))
        #expect(!recent.matches(sportType: "Run", gearID: nil, startDate: nil, now: now, calendar: calendar))
        #expect(ActivityFilter().matches(sportType: nil, gearID: nil, startDate: nil))
    }

    /// "Running, every kind", as the server's web app offers it (its 0.72.0): a group's name stands
    /// for its sport types, in the list and in what Totals sends (the server takes types only).
    @Test func runningMatchesEveryKindOfRun() throws {
        let running = ActivityFilter(sportTypes: ["Running", "Yoga"])
        for sport in ["Run", "TrailRun", "VirtualRun", "Yoga"] {
            #expect(running.matches(sportType: sport, gearID: nil, startDate: now))
        }
        #expect(!running.matches(sportType: "Ride", gearID: nil, startDate: now))
        // Switched on in the menu, after the filter was made, and off again.
        var menu = ActivityFilter()
        menu.sportTypes.insert("Running")
        #expect(menu.matches(sportType: "TrailRun", gearID: nil, startDate: now))
        menu.sportTypes.remove("Running")
        #expect(menu.matchedSportTypes.isEmpty)
        let query = API.activityTotals(period: .week, filter: running).query.filter { $0.name == "sport_type" }.compactMap(\.value)
        #expect(query == ["Run", "TrailRun", "VirtualRun", "Yoga"])
    }

    /// Offered on its own only with more than one kind of run cached (one is a choice already),
    /// or once chosen, as the web app's `_group_counts`.
    @Test func runningIsOfferedWithMoreThanOneKindOfRun() {
        #expect(SportGroup.offered(among: ["Run", "Yoga"]).isEmpty)
        #expect(SportGroup.offered(among: ["Run", "TrailRun"]).map(\.name) == ["Running"])
        #expect(SportGroup.offered(among: ["Yoga"], chosen: ["Running"]).map(\.name) == ["Running"])
    }

    @Test func theTotalsQuerySendsTheFilter() throws {
        let filter = ActivityFilter(sportTypes: ["TrailRun", "Run"], gearIDs: ["g1"], dates: .thisYear)
        let endpoint = API.activityTotals(period: .week, split: .sport, filter: filter, now: now, calendar: calendar)
        #expect(endpoint.path == "activities/totals")
        let query = endpoint.query.map { "\($0.name)=\($0.value ?? "")" }
        #expect(query == [
            "period=week", "by_sport=true", "sport_type=Run", "sport_type=TrailRun", "gear_id=g1",
            "after=2026-01-01T05:00:00Z"  // New York's midnight, with its offset
        ])
        #expect(API.activityTotals(period: .month).query.map(\.name) == ["period"])
        #expect(API.activityTotals(period: .month, split: .preset).query.map { "\($0.name)=\($0.value ?? "")" }
            == ["period=month", "by_preset=true"])
    }

    @Test func decodesTheServersAnswer() throws {
        let json = """
        {"period": "week", "timezone": "Europe/London", "week_start": "sunday", "by_sport": true, "by_preset": false,
         "buckets": [{"start": "2026-12-13", "sport_type": "Run", "preset": null, "count": 3, "distance_m": 24140.2,
                      "moving_time_s": 7380, "elapsed_time_s": 7600, "total_elevation_gain_m": 120.5}],
         "total": {"count": 3, "distance_m": 24140.2, "moving_time_s": 7380, "elapsed_time_s": 7600,
                   "total_elevation_gain_m": 120.5},
         "garmin_devices": ["Garmin Forerunner 965"]}
        """
        let totals = try JSONCoding.makeDecoder().decode(ActivityTotalsDTO.self, from: Data(json.utf8))
        #expect(totals.period == .week)
        #expect(totals.weekStart == "sunday")
        let bucket = try #require(totals.buckets.first)
        #expect(bucket.start == DayKey(rawValue: "2026-12-13"))
        #expect(bucket.sportType == "Run")
        let sums = ActivityTotalsDTO.Sums(count: 3, distanceMeters: 24140.2, movingTimeSeconds: 7380, elevationGainMeters: 120.5)
        #expect(bucket.sums == sums)
        #expect(totals.total.count == 3)
        #expect(totals.garminDevices == ["Garmin Forerunner 965"])
        let byPreset = json.replacingOccurrences(
            of: "\"sport_type\": \"Run\", \"preset\": null", with: "\"sport_type\": null, \"preset\": \"Leg Day\""
        )
        let decoded = try JSONCoding.makeDecoder().decode(ActivityTotalsDTO.self, from: Data(byPreset.utf8))
        let presetBucket = try #require(decoded.buckets.first)
        #expect(presetBucket.preset == "Leg Day" && presetBucket.sportType == nil)
    }

    @Test func sportsAddUpPerPeriod() throws {
        let week1 = try #require(DayKey(rawValue: "2026-12-07")), week2 = try #require(DayKey(rawValue: "2026-12-14"))
        let totals = ActivityTotalsDTO(period: .week, weekStart: "monday", buckets: [
            .init(start: week1, sportType: "Run", sums: .init(count: 2, distanceMeters: 10000, movingTimeSeconds: 3000)),
            .init(start: week1, sportType: "Yoga", sums: .init(count: 1, movingTimeSeconds: 2700)),
            .init(start: week2, sportType: "Run", sums: .init(count: 1, distanceMeters: 5000, movingTimeSeconds: 1500))
        ], total: .init(count: 4, distanceMeters: 15000, movingTimeSeconds: 7200))
        #expect(totals.periods.map(\.start) == [week1, week2])
        #expect(totals.periods.first?.sums == .init(count: 3, distanceMeters: 10000, movingTimeSeconds: 5700))
    }

    @Test func totalsAddUpTheActivitiesShown() async throws {
        try await logIn()
        let all = try await api.send(API.activityTotals(period: .year))
        #expect(all.total.count == 4)
        #expect(all.buckets.map(\.sums.count).reduce(0, +) == 4)
        let bySport = try await api.send(API.activityTotals(period: .year, split: .sport))
        #expect(Set(bySport.buckets.compactMap(\.sportType)) == ["Run", "WeightTraining", "Yoga"])
        // By preset, only Leg Day counts ("Leg day", as the presets spell it): the rest aren't one.
        let byPreset = try await api.send(API.activityTotals(period: .year, split: .preset))
        #expect(byPreset.buckets.compactMap(\.preset) == ["Leg day"])
        #expect(byPreset.total.count == 1 && byPreset.buckets.allSatisfy { $0.sportType == nil })
        let runs = try await api.send(API.activityTotals(period: .year, filter: ActivityFilter(sportTypes: ["Run"])))
        #expect(runs.total.count == 2)
        #expect(runs.total.distanceMeters == 8042 + 12070)
        // The sample's Morning Run wears its daily trainers; the rest have no gear.
        let trainers = try await api.send(API.activityTotals(period: .year, filter: ActivityFilter(gearIDs: ["g1001"])))
        #expect(trainers.total.count == 1)
        let noGear = try await api.send(API.activityTotals(period: .year, filter: ActivityFilter(gearIDs: [ActivityFilter.noGear])))
        #expect(noGear.total.count == 3)
        let flats = try await api.send(API.activityTotals(period: .year, filter: ActivityFilter(gearIDs: ["g1002"])))
        #expect(flats.buckets.isEmpty)  // empty periods are left out
    }

    @Test func aChartsWeeksAreTheAnswersNotTheLocales() throws {
        var mondayLocale = calendar
        mondayLocale.firstWeekday = 2
        let sunday = ActivityTotalsDTO(period: .week, weekStart: "sunday", buckets: [], total: .init())
        let weeks = sunday.calendar(mondayLocale)
        #expect(weeks.firstWeekday == 1)
        #expect(weeks.timeZone == calendar.timeZone)
        // A Sunday bucket is its own week's start, not the end of the locale's Monday week.
        let start = try day("2026-12-13")
        #expect(weeks.dateInterval(of: .weekOfYear, for: start)?.start == start)
        #expect(mondayLocale.dateInterval(of: .weekOfYear, for: start)?.start != start)
        var sundayLocale = calendar
        sundayLocale.firstWeekday = 1
        let monday = ActivityTotalsDTO(period: .week, weekStart: "monday", buckets: [], total: .init())
        #expect(monday.calendar(sundayLocale).firstWeekday == 2)
    }

    @Test func weeksStartOnTheUsersPreference() async throws {
        try await logIn()
        server.withState { $0.user.weekStart = "sunday" }
        let totals = try await api.send(API.activityTotals(period: .week))
        #expect(totals.weekStart == "sunday")
        for bucket in totals.buckets {
            let date = try #require(bucket.start.date())
            #expect(Calendar.current.component(.weekday, from: date) == 1)
        }
    }
}

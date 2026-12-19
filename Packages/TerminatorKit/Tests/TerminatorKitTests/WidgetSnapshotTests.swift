import Foundation
import SwiftData
import Testing
@testable import TerminatorKit

/// The widget's snapshot: what it keeps, when it goes out of date, and its file.
@Suite("The widget's snapshot") struct WidgetSnapshotTests {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    /// Wednesday 16 December 2026, 9:30 in New York.
    static let wednesday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 9, minute: 30))!

    static func snapshot(at now: Date = wednesday, activities: [HomeSummary.Amounts] = []) -> WidgetSnapshot {
        let week = HomeSummary.week(containing: now, firstWeekday: 2, calendar: calendar)
        return WidgetSnapshot(
            madeAt: now, steps: 6200, stepGoal: 10000, units: .metric, week: week, activities: activities, calendar: calendar
        )
    }

    static func run(_ km: Double, minutes: Int, sport: String = "Run") -> HomeSummary.Amounts {
        HomeSummary.Amounts(sport: sport, distanceMeters: km * 1000, movingTimeSeconds: minutes * 60, elevationGainMeters: 0)
    }

    @Test func itAddsUpTheWeekAsHomeDoesRunsAsOneAndAtMostFourSports() {
        let snapshot = Self.snapshot(activities: [
            Self.run(10, minutes: 50), Self.run(8, minutes: 45, sport: "TrailRun"),
            Self.run(0, minutes: 60, sport: "Yoga"), Self.run(30, minutes: 70, sport: "Ride"),
            Self.run(0, minutes: 30, sport: "WeightTraining"), Self.run(1, minutes: 10, sport: "Walk")
        ])
        #expect(snapshot.week.count == 6)
        #expect(snapshot.week.distanceMeters == 49000)
        // Every sport, most time first: the two runs together (95 minutes), then the ride, the yoga,
        // the weights, the walk.
        #expect(snapshot.sports.map(\.sport) == ["Running", "Ride", "Yoga", "WeightTraining", "Walk"])
        #expect(snapshot.sports.first?.count == 2)
        #expect(snapshot.day == DayKey(rawValue: "2026-12-16"))
    }

    @Test func itWritesASportsSumsAsHomeDoes() {
        let snapshot = Self.snapshot(activities: [Self.run(10, minutes: 65), Self.run(0, minutes: 40, sport: "Yoga")])
        let running = snapshot.sports[0]
        #expect(running.name == "Running")
        let tenKilometres = DisplayFormat.distance(meters: 10000, system: .metric)
        #expect(running.amounts(units: .metric) == "\(tenKilometres) · \(DisplayFormat.duration(seconds: 3900))")
        // Yoga has no distance: only its time.
        #expect(snapshot.sports[1].amounts(units: .metric) == DisplayFormat.duration(seconds: 2400))
    }

    @Test func aSnapshotMadeLaterThatShowsTheSameIsTheSame() {
        let first = Self.snapshot()
        var later = first
        later.madeAt = first.madeAt.addingTimeInterval(600)
        #expect(later.showsTheSame(as: first))
        later.steps = 6500
        #expect(!later.showsTheSame(as: first))
        #expect(!first.showsTheSame(as: nil))
    }

    @Test func chosenSportsShowOnlyThemInTheirOrderEvenWithNothingThisWeek() {
        let snapshot = Self.snapshot(activities: [
            Self.run(10, minutes: 50), Self.run(8, minutes: 45, sport: "TrailRun"), Self.run(30, minutes: 70, sport: "Ride")
        ])
        let all = snapshot.shown(chosen: [])
        #expect(all.week == snapshot.week)
        #expect(all.sports == snapshot.sports)

        let chosen = snapshot.shown(chosen: ["Swim", "Running", "Running"])
        #expect(chosen.sports.map(\.sport) == ["Swim", "Running"])  // once each, as chosen
        #expect(chosen.sports[0].isEmpty)
        #expect(chosen.week.count == 2)  // the two runs, not the ride
        #expect(chosen.week.distanceMeters == 18000)
        #expect(chosen.week.sport == nil)
    }

    @Test func theChoiceOfSportsIsRunningTheCommonOnesThenOthersDone() {
        let snapshot = Self.snapshot(activities: [])
        #expect(snapshot.sportsDone == [])
        let choices = WidgetSnapshot.sportChoices(sportsDone: ["Running", "Kitesurf", "Yoga", "AlpineSki"])
        #expect(choices.first == "Running")
        #expect(!choices.contains("Run") && !choices.contains("TrailRun"))  // runs are one choice
        #expect(choices.filter { $0 == "Yoga" }.count == 1)
        #expect(Array(choices.suffix(2)) == ["AlpineSki", "Kitesurf"])
    }

    @Test func itKeepsEverySportDoneAsHomeCountsThem() {
        let week = HomeSummary.week(containing: Self.wednesday, firstWeekday: 2, calendar: Self.calendar)
        let snapshot = WidgetSnapshot(
            madeAt: Self.wednesday, steps: nil, stepGoal: nil, units: .metric, week: week, activities: [],
            sportsDone: ["Run", "TrailRun", nil, "Yoga", ""], calendar: Self.calendar
        )
        #expect(snapshot.sportsDone == ["Running", "Yoga"])
    }

    @Test func aSnapshotWrittenBeforeTheChoiceOfSportsIsStillRead() throws {
        var older = try JSONSerialization.jsonObject(with: JSONCoding.makeEncoder().encode(Self.snapshot())) as? [String: Any]
        older?.removeValue(forKey: "sportsDone")
        let data = try JSONSerialization.data(withJSONObject: try #require(older))
        let read = try JSONCoding.makeDecoder().decode(WidgetSnapshot.self, from: data)
        #expect(read.sportsDone == nil)
        #expect(read.steps == 6200)
    }

    @Test func itsStepsAreOnlyForTheDayItWasMade() {
        let snapshot = Self.snapshot()
        let lateThatDay = Self.calendar.date(byAdding: .hour, value: 14, to: Self.wednesday)!
        let nextMorning = Self.calendar.date(byAdding: .hour, value: 15, to: Self.wednesday)!
        #expect(snapshot.steps(at: lateThatDay, calendar: Self.calendar) == 6200)
        #expect(snapshot.steps(at: nextMorning, calendar: Self.calendar) == nil)
    }

    @Test func itsWeekEndsOnTheWeekStartAndItChangesAtMidnight() {
        let snapshot = Self.snapshot()
        // The week from Monday 14 to Monday 21 December.
        #expect(snapshot.weekStart == Self.calendar.date(from: DateComponents(year: 2026, month: 12, day: 14)))
        #expect(snapshot.isThisWeek(Self.wednesday))
        let nextMonday = Self.calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 8))!
        #expect(!snapshot.isThisWeek(nextMonday))
        let thursday = Self.calendar.date(from: DateComponents(year: 2026, month: 12, day: 17))!
        #expect(snapshot.nextChange(after: Self.wednesday, calendar: Self.calendar) == thursday)
    }

    @Test func itsFileIsReadBackAndAMissingOneIsNil() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(WidgetSnapshot.read(from: url) == nil)
        let snapshot = Self.snapshot(activities: [Self.run(5, minutes: 25)])
        try snapshot.write(to: url)
        #expect(WidgetSnapshot.read(from: url) == snapshot)
    }
}

extension StoreSuites {
    /// The snapshot as the store works it out after a sync, as Home would show it.
    @Suite("The widget's snapshot from the cache", .serialized)
    struct WidgetSnapshotStoreTests {
        let server = FakeTerminatorServer()
        let container: ModelContainer
        let api: APIClient

        init() throws {
            container = try TerminatorStore.makeContainer(inMemory: true)
            api = APIClient(transport: server, credentials: InMemoryCredentialStore())
        }

        func syncedStore() async throws -> SyncStore {
            try await api.logIn(
                server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
                device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
            )
            let store = await SyncStore.make(container: container)
            #expect(await SyncEngine(api: api, store: store).sync().outcome == .succeeded)
            return store
        }

        @Test func nothingBeforeTheFirstPull() async throws {
            let store = await SyncStore.make(container: container)
            #expect(try await store.widgetSnapshot() == nil)
        }

        @Test func todaysStepsAndThisWeeksActivitiesAsHomeCountsThem() async throws {
            let store = try await syncedStore()
            let now = Date.now
            let snapshot = try #require(try await store.widgetSnapshot(now: now))
            let (activities, days, user) = server.withState { ($0.activities, $0.days, $0.user) }
            #expect(snapshot.steps == days.first { $0.day == DayKey(date: now) }?.steps)
            #expect(snapshot.stepGoal == user.dailyStepGoal)
            let week = HomeSummary.week(containing: now, firstWeekday: user.weekStart == "sunday" ? 1 : 2)
            let inWeek = activities.filter { HomeSummary.isIn(week, start: $0.startDate) }
            #expect(snapshot.week.count == inWeek.count)
            #expect(snapshot.weekStart == week.start)
            #expect(snapshot.sportsDone == Set(activities.compactMap { SportGroup.countedAs($0.sportType) }).sorted())
        }

        @Test func todayWaitingToBeDeletedHasNoSteps() async throws {
            let store = try await syncedStore()
            let now = Date.now
            #expect(try await store.widgetSnapshot(now: now)?.steps != nil)  // the fake server has today's
            try await store.deleteDay(DayKey(date: now))
            #expect(try await store.widgetSnapshot(now: now)?.steps == nil)
        }
    }
}

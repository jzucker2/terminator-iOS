import Foundation
import Testing
@testable import TerminatorKit

/// `GET /injuries/{id}/course` (online only), against the fake server's copy of the server's.
@Suite("An injury's course")
struct InjuryCourseTests {
    let server = FakeTerminatorServer()
    let api: APIClient

    init() {
        api = APIClient(transport: server, credentials: InMemoryCredentialStore())
    }

    func logIn() async throws {
        try await api.logIn(
            server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
            device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        )
    }

    func injury(_ name: String) throws -> InjuryDTO {
        try #require(server.withState { $0.injuries.first { $0.name == name } })
    }

    @Test func decodesTheServersAnswer() throws {
        let json = """
        [{"date": "2026-12-18",
          "check_ins": [{"id": "7c1e2d3f-4a5b-4c6d-8e7f-901a2b3c4d5e", "checked_on": "2026-12-18", "pain": 3,
                         "feeling": "better", "note": null, "created_at": "2026-12-18T08:30:00.123456Z", "client_id": null}],
          "activities": [{"id": "5b8f2a0e-1c3d-4e5f-8a9b-0c1d2e3f4a5b", "name": "Easy jog", "sport_type": "Run",
                          "start_date": "2026-12-18T07:00:00Z", "attribution": "Garmin Forerunner 965"}]}]
        """
        let days = try JSONCoding.makeDecoder().decode([CourseDayDTO].self, from: Data(json.utf8))
        let day = try #require(days.first)
        #expect(day.date == DayKey(rawValue: "2026-12-18"))
        #expect(day.checkIns.first?.pain == 3)
        #expect(day.activities.first?.name == "Easy jog")
        #expect(day.activities.first?.sportType == "Run")
        #expect(day.activities.first?.attribution == "Garmin Forerunner 965")
    }

    @Test func aFilterSendsEachSportAndPresetSorted() throws {
        let id = UUID()
        let endpoint = API.injuryCourse(id, filter: CourseFilter(sportTypes: ["Run", "Hike"], presets: ["Leg day"]))
        #expect(endpoint.path == "injuries/\(id.uuidString.lowercased())/course")
        #expect(endpoint.query.map { "\($0.name)=\($0.value ?? "")" } == ["sport_type=Hike", "sport_type=Run", "preset=Leg day"])
        #expect(API.injuryCourse(id).query.isEmpty)
    }

    @Test func aCurrentInjurysCourseHasItsCheckInsAndActivitiesNewestFirst() async throws {
        try await logIn()
        let days = try await api.send(API.injuryCourse(try injury("Sore calf").id))
        #expect(days.map(\.date) == days.map(\.date).sorted(by: >))
        #expect(days.flatMap(\.activities).count == 4)
        #expect(days.flatMap(\.checkIns).map(\.pain) == [3])
    }

    @Test func itsNarrowedToSportsAndPresets() async throws {
        try await logIn()
        let id = try injury("Sore calf").id
        let runs = try await api.send(API.injuryCourse(id, filter: CourseFilter(sportTypes: ["Run"])))
        #expect(Set(runs.flatMap(\.activities).map(\.sportType)) == ["Run"])
        #expect(runs.flatMap(\.activities).count == 2)
        #expect(runs.flatMap(\.checkIns).count == 1)  // every check-in, whatever the filter
        // A preset matches the shown name, ignoring case and spacing.
        let legs = try await api.send(API.injuryCourse(id, filter: CourseFilter(presets: ["leg  DAY"])))
        #expect(legs.flatMap(\.activities).map(\.name) == ["Leg Day"])
    }

    @Test func anOldInjuryShowsOnlyItsOwnDays() async throws {
        try await logIn()
        let days = try await api.send(API.injuryCourse(try injury("Sprained ankle").id))
        #expect(days.isEmpty)  // no check-ins, and no activities between its start and end
    }

    @Test func anUnknownInjuryIsNotFound() async throws {
        try await logIn()
        await #expect(throws: APIError.self) { try await api.send(API.injuryCourse(UUID())) }
    }
}

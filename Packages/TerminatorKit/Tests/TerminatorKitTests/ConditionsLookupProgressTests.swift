import Foundation
import Testing
@testable import TerminatorKit

/// Where "Look up missing"'s lookups have got to (`GET /activities/conditions/lookup-missing`, the
/// server's 0.88.0), and what Settings says of it.
@Suite("Look up missing's progress") struct ConditionsLookupProgressTests {
    static func progress(_ json: String) throws -> ConditionsLookupProgress {
        try JSONCoding.makeDecoder().decode(ConditionsLookupProgress.self, from: Data(json.utf8))
    }

    @Test func readsTheServersExample() throws {
        // As the server's docs (follow-ups.md, "Following the lookups") have it.
        let progress = try Self.progress("""
        {"asked_at": "2026-12-21T09:30:00Z", "queueing": false,
         "lookups": 8, "waiting": 5, "running": 1, "finished": 2, "failed": 0, "found": 2,
         "done": false,
         "by_kind": {"weather": {"lookups": 4, "found": 2}, "air_quality": {"lookups": 4, "found": 0}}}
        """)
        #expect(progress == ConditionsLookupProgress(
            lookups: 8, waiting: 5, running: 1, finished: 2, found: 2, done: false,
            byKind: ["weather": .init(lookups: 4, found: 2), "air_quality": .init(lookups: 4, found: 0)]
        ))
        #expect(progress.message == "2 of 8 lookups have run so far; 2 have found something.")
    }

    @Test func readsOneNotRunYet() throws {
        // `asked_at` is null until the user's first press has run, and isn't read.
        let progress = try Self.progress("""
        {"asked_at": null, "queueing": true, "lookups": 0, "waiting": 0, "running": 0,
         "finished": 0, "failed": 0, "found": 0, "done": false, "by_kind": {}}
        """)
        #expect(progress.queueing)
        #expect(progress.message == "Getting the lookups ready.")
    }

    @Test func saysHowFarTheyveGot() {
        #expect(ConditionsLookupProgress(lookups: 1, waiting: 1, done: false).message == "0 of 1 lookup has run so far.")
        #expect(ConditionsLookupProgress(lookups: 5, running: 1, finished: 2, failed: 1, found: 1, done: false).message
            == "3 of 5 lookups have run so far; 1 has found something.")
    }

    @Test func saysWhatTheyFoundOnceDone() {
        // Each source's lookups of a kind count together: weather from NWS and Open-Meteo.
        let done = ConditionsLookupProgress(
            lookups: 8, finished: 8, found: 5, done: true,
            byKind: [
                "weather": .init(lookups: 2, found: 2), "open_meteo_weather": .init(lookups: 2, found: 2),
                "air_quality": .init(lookups: 2, found: 0), "open_meteo_air_quality": .init(lookups: 2, found: 1)
            ]
        )
        #expect(done.message == "All 8 lookups have run. Found weather for 4 of 4 and air quality for 1 of 4.")
        let weatherOnly = ConditionsLookupProgress(
            lookups: 1, finished: 1, found: 1, done: true, byKind: ["weather": .init(lookups: 1, found: 1)]
        )
        #expect(weatherOnly.message == "The lookup has run. Found weather for 1 of 1.")
        // A kind the app doesn't know yet still counts in the total.
        let unknown = ConditionsLookupProgress(lookups: 2, finished: 2, found: 1, done: true, byKind: [:])
        #expect(unknown.message == "All 2 lookups have run. Found something for 1 of 2.")
    }

    @Test func saysWhenNoneFoundOrSomeGaveUp() {
        #expect(ConditionsLookupProgress(lookups: 3, finished: 3, done: true).message
            == "All 3 lookups have run. None found anything: the sources may have nothing for those places and times.")
        let failed = ConditionsLookupProgress(
            lookups: 4, finished: 2, failed: 2, found: 2, done: true, byKind: ["air_quality": .init(lookups: 4, found: 2)]
        )
        #expect(failed.message
            == "All 4 lookups have run. Found air quality for 2 of 4. 2 gave up after retries: look up again later.")
    }

    @Test func nothingToFollowSaysNothing() {
        #expect(ConditionsLookupProgress(lookups: 0, done: true).message == nil)
    }

    @Test func theFakeServerAnswersLikeTheServer() async throws {
        let server = FakeTerminatorServer()
        let client = APIClient(transport: server, credentials: InMemoryCredentialStore())
        let device = DeviceInfo(name: "Test iPhone", appVersion: "1.0", pushSandbox: true)
        try await client.logIn(server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password", device: device)
        await #expect(throws: APIError.http(status: 404, detail: "No lookups asked for")) {
            try await client.send(API.conditionsLookupProgress())  // not pressed yet
        }
        _ = try await client.send(API.lookUpMissingConditions())
        // Its job is queued, so it's still being queued, then as scripted.
        #expect(try await client.send(API.conditionsLookupProgress()).queueing)
        server.withState { $0.jobs = [:] }
        #expect(try await client.send(API.conditionsLookupProgress()).done)
        #expect(server.withState { $0.conditions.lookupProgressAsked } == 2)
    }
}

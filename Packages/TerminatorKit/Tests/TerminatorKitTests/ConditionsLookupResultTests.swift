import Foundation
import Testing
@testable import TerminatorKit

/// What "Look up missing" says once its job has queued the lookups (0.43.0): the job's `result`,
/// as the server's `followups.lookup_missing` returns it.
@Suite("Look up missing's result") struct ConditionsLookupResultTests {
    static func job(_ json: String) throws -> JobStatusDTO {
        try JSONCoding.makeDecoder().decode(JobStatusDTO.self, from: Data(json.utf8))
    }

    @Test func readsALookupJobsResult() throws {
        let job = try Self.job("""
        {"job_id": "abc", "status": "finished", "error": null, "full": null,
         "result": {"activities": 30, "queued": 42, "deferred": 12, "tried_before": 3}}
        """)
        #expect(job.lookup == ConditionsLookupResult(activities: 30, queued: 42, deferred: 12, triedBefore: 3))
    }

    @Test func otherJobsResultsArentOne() throws {
        // A push's result is a word, a sync's a count: neither is a lookup's, and neither fails the job.
        #expect(try Self.job(#"{"job_id": "a", "status": "finished", "result": "sent"}"#).lookup == nil)
        #expect(try Self.job(#"{"job_id": "a", "status": "finished", "result": 12}"#).lookup == nil)
        #expect(try Self.job(#"{"job_id": "a", "status": "queued", "result": null}"#).lookup == nil)
        #expect(try Self.job(#"{"job_id": "a", "status": "finished", "result": {"sent": 1}}"#).lookup == nil)
    }

    @Test func saysWhatWasQueued() {
        #expect(ConditionsLookupResult(activities: 30, queued: 42).message
            == "30 activities were missing some. Queued 42 lookups: each activity shows them once found.")
        #expect(ConditionsLookupResult(activities: 1, queued: 1).message
            == "1 activity was missing some. Queued 1 lookup: each activity shows them once found.")
    }

    @Test func saysWhatWaitsForALaterHour() {
        // The activities count those deferred too.
        #expect(ConditionsLookupResult(activities: 20, queued: 8, deferred: 12).message
            == "20 activities were missing some. Queued 8 lookups: each activity shows them once found. "
            + "12 older ones wait for a later hour: look up again then.")
        #expect(ConditionsLookupResult(activities: 1, queued: 0, deferred: 1).message
            == "1 activity was missing some. 1 older one waits for a later hour: look up again then.")
    }

    @Test func saysWhenThereWasNothing() {
        #expect(ConditionsLookupResult(activities: 0, queued: 0).message == "Nothing to look up.")
        #expect(ConditionsLookupResult(activities: 0, queued: 0, triedBefore: 2).message
            == "Nothing to look up. 2 were looked up in the last 30 days without finding any, so not again.")
    }
}

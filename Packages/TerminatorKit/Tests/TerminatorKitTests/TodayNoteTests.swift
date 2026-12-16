import Foundation
import Testing

@testable import TerminatorKit

@Suite("What Home says when today has nothing")
struct TodayNoteTests {
    let now = Date(timeIntervalSince1970: 1_797_000_000)
    let hour: TimeInterval = 3600

    // MARK: Apple Health

    @Test func healthGivesTheFirstReasonThatApplies() {
        let failed = TodayNote.HealthUpload(error: "The server didn't answer.", sentAnything: false)
        #expect(TodayNote.health(isAvailable: false, isConnected: true, syncEnabled: true, lastUpload: failed) == .unavailable)
        #expect(TodayNote.health(isAvailable: true, isConnected: false, syncEnabled: true, lastUpload: failed) == .notConnected)
        #expect(TodayNote.health(isAvailable: true, isConnected: true, syncEnabled: false, lastUpload: failed) == .syncOff)
        #expect(
            TodayNote.health(isAvailable: true, isConnected: true, syncEnabled: true, lastUpload: failed)
                == .uploadFailed("The server didn't answer.")
        )
    }

    @Test func anUploadThatFoundNothingAllWeekHintsAtHealthsAccess() {
        let empty = TodayNote.HealthUpload(error: nil, sentAnything: false)
        #expect(TodayNote.health(isAvailable: true, isConnected: true, syncEnabled: true, lastUpload: empty) == .uploadSentNothing)
    }

    @Test func otherwiseTodayJustHasNothingYet() {
        let sent = TodayNote.HealthUpload(error: nil, sentAnything: true)
        #expect(TodayNote.health(isAvailable: true, isConnected: true, syncEnabled: true, lastUpload: sent) == .nothingYet)
        // No upload yet this launch: nothing to go by.
        #expect(TodayNote.health(isAvailable: true, isConnected: true, syncEnabled: true, lastUpload: nil) == .nothingYet)
    }

    // MARK: Activities

    @Test func withoutAnAnswerFromHomeThereIsNothingToSay() {
        #expect(TodayNote.activities(stravaLinked: nil, lastHeard: nil, webhook: false, now: now) == .nothingYet)
    }

    @Test func noStravaAccountIsSaid() {
        #expect(TodayNote.activities(stravaLinked: false, lastHeard: nil, webhook: false, now: now) == .stravaNotLinked)
    }

    @Test func stravaQuietForOverADayIsSaid() {
        let old = now - 25 * hour
        #expect(TodayNote.activities(stravaLinked: true, lastHeard: old, webhook: true, now: now) == .stravaQuiet(since: old))
        #expect(TodayNote.activities(stravaLinked: true, lastHeard: nil, webhook: true, now: now) == .stravaQuiet(since: nil))
        // A day exactly is still fine.
        #expect(TodayNote.activities(stravaLinked: true, lastHeard: now - 24 * hour, webhook: true, now: now) == .nothingYet)
    }

    @Test func withoutAWebhookNewActivitiesWaitForTheServersSync() {
        let recent = now - 2 * hour
        #expect(TodayNote.activities(stravaLinked: true, lastHeard: recent, webhook: false, now: now) == .noWebhook(lastHeard: recent))
        #expect(TodayNote.activities(stravaLinked: true, lastHeard: recent, webhook: true, now: now) == .nothingYet)
    }

    @Test func todaysActivityIsFoundInThePhonesCalendar() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let startOfToday = calendar.startOfDay(for: now)
        #expect(TodayNote.hasActivityToday(starts: [nil, startOfToday + 60], now: now, calendar: calendar))
        #expect(!TodayNote.hasActivityToday(starts: [nil, startOfToday - 60], now: now, calendar: calendar))
        #expect(!TodayNote.hasActivityToday(starts: [], now: now, calendar: calendar))
    }

    // MARK: Sync

    @Test func onlyAFailedSyncIsReported() {
        func report(_ outcome: SyncReport.Outcome) -> SyncReport {
            SyncReport(outcome: outcome, sent: 0, pending: 0, finishedAt: now)
        }
        #expect(TodayNote.syncFailure(report(.failed("The server answered 500."))) == .init(reason: "The server answered 500.", at: now))
        #expect(TodayNote.syncFailure(report(.succeeded)) == nil)
        #expect(TodayNote.syncFailure(report(.offline)) == nil)  // the banner says so
        #expect(TodayNote.syncFailure(report(.cancelled)) == nil)
        #expect(TodayNote.syncFailure(report(.unauthorized)) == nil)
        #expect(TodayNote.syncFailure(nil) == nil)
    }

    @Test func anOlderSyncResultDoesntReplaceANewerOne() {
        let failed = SyncReport(outcome: .failed("The server answered 500."), sent: 0, pending: 1, finishedAt: now)
        let succeeded = SyncReport(outcome: .succeeded, sent: 1, pending: 0, finishedAt: now + 5)
        #expect(SyncReport.newest(succeeded, failed) == succeeded)  // the older failure came in last
        #expect(SyncReport.newest(failed, succeeded) == succeeded)
        #expect(SyncReport.newest(nil, failed) == failed)
        #expect(SyncReport.newest(failed, failed) == failed)
    }
}

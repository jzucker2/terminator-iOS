import Foundation
import Testing
@testable import TerminatorKit

@Suite("The sync banner's words")
struct SyncBannerTextTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func offlineSaysWhatWaits() {
        #expect(SyncBannerText.message(pending: 2, offline: true, nextTry: nil, now: now)
            == "Offline. 2 changes will be sent when you're back online.")
        #expect(SyncBannerText.message(pending: 0, offline: true, nextTry: nil, now: now) == "Offline. Showing saved data.")
    }

    @Test func sendingUntilTheServerFailsOne() {
        #expect(SyncBannerText.message(pending: 1, offline: false, nextTry: nil, now: now) == "Sending 1 change…")
        // A wait that's over: it's being tried again.
        #expect(SyncBannerText.message(pending: 1, offline: false, nextTry: now - 1, now: now) == "Sending 1 change…")
    }

    @Test func aFailedChangeSaysWhenItsTriedAgain() {
        let next = now + 300
        let time = next.formatted(date: .omitted, time: .shortened)
        #expect(SyncBannerText.message(pending: 1, offline: false, nextTry: next, now: now)
            == "The server had a problem: 1 change isn't sent yet. Trying again at \(time).")
        #expect(SyncBannerText.message(pending: 3, offline: false, nextTry: next, now: now)
            == "The server had a problem: 3 changes aren't sent yet. Trying again at \(time).")
    }
}

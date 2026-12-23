import Foundation
import TerminatorKit

/// What's older than a pull brings (the server's 0.73.0 pages it all): the activities list goes
/// on past the newest the cache keeps as it scrolls, and a chart's "All" reads its whole
/// history. Both are stored in the cache, so they show offline afterwards; reading them needs
/// the server.
extension AppModel {
    /// Back to not knowing, for a cache that's been wiped (log out, reset, start over): the list
    /// asks again, and every chart reads its history again. A read cut off by the wipe changes
    /// nothing after (it ends cancelled).
    func forgetHistoryReads() {
        historyEpoch += 1
        olderActivities = .unknown
        olderActivitiesStart = nil
        historyReads = [:]
    }

    /// Asks the engine whether there are older activities, if not known yet.
    func checkOlderActivities() async {
        guard olderActivities == .unknown, let engine else { return }
        let epoch = historyEpoch
        guard let remain = await engine.olderActivitiesRemain() else { return }
        let start = await engine.olderActivitiesStart()
        guard epoch == historyEpoch else { return }  // wiped meanwhile
        olderActivitiesStart = start
        if olderActivities == .unknown { olderActivities = remain ? .more : .none }
    }

    /// After a sync: what the engine now says of older activities, unless a page is being read
    /// (it says so itself when done) or the list hasn't asked yet.
    func recheckOlderActivities() async {
        guard olderActivities == .none || olderActivities == .more, let engine else { return }
        let epoch = historyEpoch
        let remain = await engine.olderActivitiesRemain()
        let start = await engine.olderActivitiesStart()
        guard epoch == historyEpoch, olderActivities == .none || olderActivities == .more else { return }
        olderActivitiesStart = start
        olderActivities = remain.map { $0 ? .more : .none } ?? .unknown
    }

    /// Reads the next older page of activities into the cache, as the list's last row shows, and no
    /// further back than the filter's dates.
    func loadOlderActivities(for filter: ActivityFilter = ActivityFilter()) async {
        guard let engine, olderActivities != .loading, olderActivities != .none else { return }
        let epoch = historyEpoch
        olderActivities = .loading
        let next: OlderActivitiesState
        do {
            next = try await engine.loadOlderActivities(since: filter.dates.after()) ? .more : .none
        } catch let error as APIError where error.isOffline {
            next = .failed("Older activities show once you're online.")
        } catch is CancellationError {
            // Stopped with the syncs, before it stored anything, for a wipe (log out, reset, start
            // over): still "loading" until that's done, then `forgetHistoryReads` lets the row try
            // again on the new cache. Trying again now would be refused while the syncs stop, over
            // and over, and once they have stopped could write into the cache about to be wiped.
            return
        } catch {
            next = .failed(error.localizedDescription)
        }
        let start = await engine.olderActivitiesStart()
        guard epoch == historyEpoch else { return }  // the cache was wiped meanwhile
        olderActivitiesStart = start
        olderActivities = next
    }

    /// Older activities as a filtered list has them: none once those still to read are all too
    /// old for its dates, so it doesn't read the whole history for nothing.
    func olderActivities(for filter: ActivityFilter) -> OlderActivitiesState {
        filter.mayMatch(asOldAs: olderActivitiesStart) ? olderActivities : .none
    }

    /// Reads a chart's whole history into the cache, for "All": every measurement of `kind`, or
    /// every day's totals when nil.
    func readHistory(of kind: HealthMeasurementKind?) async {
        guard let engine else { return }
        let name = kind?.rawValue ?? "days"
        guard historyReads[name] != .reading else { return }
        let epoch = historyEpoch
        historyReads[name] = .reading
        let result: HistoryRead?
        do {
            if let kind {
                try await engine.loadAllMeasurements(kind: kind.rawValue)
            } else {
                try await engine.loadAllDays()
            }
            result = .done
        } catch let error as APIError where error.isOffline {
            result = .failed("The rest shows once you're online: this is what the phone keeps.")
        } catch is CancellationError {
            result = nil  // stopped before it stored anything: read again next time
        } catch {
            result = .failed(error.localizedDescription)
        }
        guard epoch == historyEpoch else { return }  // the cache was wiped meanwhile
        historyReads[name] = result
    }
}

/// Whether there are activities older than the cache.
enum OlderActivitiesState: Equatable {
    /// Not known yet: the list's last row tries.
    case unknown
    case more
    case loading
    /// The cache has them all.
    case none
    /// Couldn't read the next page, and why: the row offers to try again.
    case failed(String)
}

/// Why the list has nothing to show, or nil when it has something.
enum EmptyActivities: Equatable {
    case noActivities
    /// None cached match, and the server has older ones that might (or may have): the list reads on.
    case lookingFurther
    /// None match, and no older one could.
    case nothingMatches

    init?(cached: Int, matching: Int, older: OlderActivitiesState) {
        guard matching == 0 else { return nil }
        if cached == 0 {
            self = .noActivities
        } else {
            self = older == .none ? .nothingMatches : .lookingFurther
        }
    }
}

/// A chart's "All" reading its whole history.
enum HistoryRead: Equatable {
    case reading
    case done
    case failed(String)
}

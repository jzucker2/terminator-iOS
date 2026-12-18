import Foundation
import TerminatorKit

/// What's older than a pull brings (the server's 0.73.0 pages it all): the activities list goes
/// on past the newest the cache keeps as it scrolls, and a chart's "All" reads its whole
/// history. Both are stored in the cache, so they show offline afterwards; reading them needs
/// the server.
extension AppModel {
    /// Asks the engine whether there are older activities, if not known yet.
    func checkOlderActivities() async {
        guard olderActivities == .unknown, let engine, let remain = await engine.olderActivitiesRemain() else { return }
        if olderActivities == .unknown { olderActivities = remain ? .more : .none }
    }

    /// Reads the next older page of activities into the cache, as the list's last row shows.
    func loadOlderActivities() async {
        guard let engine, olderActivities != .loading, olderActivities != .none else { return }
        let session = sessionNumber
        olderActivities = .loading
        let next: OlderActivitiesState
        do {
            next = try await engine.loadOlderActivities() ? .more : .none
        } catch APIError.offline {
            next = .failed("Older activities show once you're online.")
        } catch {
            next = .failed(error.localizedDescription)
        }
        guard session == sessionNumber else { return }  // logged out meanwhile
        olderActivities = next
    }

    /// Reads a chart's whole history into the cache, for "All": every measurement of `kind`, or
    /// every day's totals when nil.
    func readHistory(of kind: HealthMeasurementKind?) async {
        guard let engine else { return }
        let name = kind?.rawValue ?? "days"
        guard historyReads[name] != .reading else { return }
        let session = sessionNumber
        historyReads[name] = .reading
        let result: HistoryRead
        do {
            if let kind {
                try await engine.loadAllMeasurements(kind: kind.rawValue)
            } else {
                try await engine.loadAllDays()
            }
            result = .done
        } catch APIError.offline {
            result = .failed("The rest shows once you're online: this is what the phone keeps.")
        } catch is CancellationError {
            result = .done  // the chart closed: nothing to say
        } catch {
            result = .failed(error.localizedDescription)
        }
        guard session == sessionNumber else { return }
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

/// A chart's "All" reading its whole history.
enum HistoryRead: Equatable {
    case reading
    case done
    case failed(String)
}

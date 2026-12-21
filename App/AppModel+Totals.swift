import Foundation
import TerminatorKit

extension AppModel {
    /// Activities' totals (``API/activityTotals(period:split:filter:now:calendar:)``), read from
    /// the server as the Totals screen shows them: online only, and not cached, since they sum
    /// every activity, not just the newest cached ones.
    func activityTotals(
        period: ActivityTotalsDTO.Period, split: ActivityTotalsDTO.Split, filter: ActivityFilter
    ) async throws -> ActivityTotalsDTO {
        try await api.send(API.activityTotals(period: period, split: split, filter: filter))
    }
}

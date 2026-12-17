import Foundation

// `GET /activities/totals`, as the server builds it (its services/activities.py
// `activity_totals`, with the list's filters). The fake's "server time zone" is the Mac's.
extension FakeTerminatorServer {
    func routeActivityTotals(url: URL, state: inout State) throws -> (Int, Data?) {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func values(_ name: String) -> [String] { query.filter { $0.name == name }.compactMap(\.value) }
        let bySport = values("by_sport").first == "true"
        if bySport, values("by_preset").first == "true" {
            return (422, try encoder.encode(["detail": "Choose by_sport or by_preset, not both"]))
        }
        guard let period = ActivityTotalsDTO.Period(rawValue: values("period").first ?? "month") else {
            return (422, try encoder.encode(["detail": "Input should be 'week', 'month' or 'year'"]))
        }
        let filter = ActivityFilter(sportTypes: Set(values("sport_type")), gearIDs: Set(values("gear_id")))
        let after = values("after").first.flatMap { try? Date($0, strategy: .iso8601) }
        let before = values("before").first.flatMap { try? Date($0, strategy: .iso8601) }
        let weekStart = values("week_start").first ?? state.user.weekStart
        let shown = state.activities.filter { activity in
            guard let start = activity.startDate,
                  filter.matches(sportType: activity.sportType, gearID: activity.gearID, startDate: start) else { return false }
            if let after, start < after { return false }
            if let before, start >= before { return false }
            return true
        }
        return (200, try encoder.encode(Self.totals(of: shown, period: period, bySport: bySport, weekStart: weekStart)))
    }

    static func totals(
        of activities: [ActivityDTO], period: ActivityTotalsDTO.Period, bySport: Bool, weekStart: String
    ) -> ActivityTotalsDTO {
        let calendar = ActivityTotalsDTO(period: period, weekStart: weekStart, buckets: [], total: .init()).calendar()
        let component: Calendar.Component = switch period {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
        struct Key: Hashable { var start: DayKey, sport: String? }
        var sums: [Key: ActivityTotalsDTO.Sums] = [:]
        for activity in activities {
            guard let start = activity.startDate, let first = calendar.dateInterval(of: component, for: start)?.start else { continue }
            let key = Key(start: DayKey(date: first, calendar: calendar), sport: bySport ? ActivityFilter.sport(activity.sportType) : nil)
            sums[key, default: .init()].add(activity)
        }
        // By period, then sport ("unknown" sorting with the names).
        let buckets = sums.map { ActivityTotalsDTO.Bucket(start: $0.key.start, sportType: $0.key.sport, sums: $0.value) }
            .sorted { ($0.start, $0.sportType ?? "") < ($1.start, $1.sportType ?? "") }
        var total = ActivityTotalsDTO.Sums()
        for bucket in buckets { total += bucket.sums }
        let garmin = Set(activities.compactMap(\.attribution)).sorted()
        return ActivityTotalsDTO(period: period, weekStart: weekStart, buckets: buckets, total: total, garminDevices: garmin)
    }
}

private extension ActivityTotalsDTO.Sums {
    mutating func add(_ activity: ActivityDTO) {
        count += 1
        distanceMeters += activity.distanceMeters ?? 0
        movingTimeSeconds += activity.movingTimeSeconds ?? 0
        elevationGainMeters += activity.elevationGainMeters ?? 0
    }
}

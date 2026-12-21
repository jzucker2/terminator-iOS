import Foundation

// `GET /activities/totals`, as the server builds it (its services/activities.py
// `activity_totals`, with the list's filters). The fake's "server time zone" is the Mac's.
extension FakeTerminatorServer {
    func routeActivityTotals(url: URL, state: inout State) throws -> (Int, Data?) {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func values(_ name: String) -> [String] { query.filter { $0.name == name }.compactMap(\.value) }
        let bySport = values("by_sport").first == "true"
        let byPreset = values("by_preset").first == "true"
        if bySport, byPreset {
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
        let split: ActivityTotalsDTO.Split = bySport ? .sport : byPreset ? .preset : .none
        return (200, try encoder.encode(
            Self.totals(of: shown, period: period, split: split, presets: state.presets, weekStart: weekStart)
        ))
    }

    /// The preset an activity counts as, by the server's rule: the one it was renamed with, or
    /// else the one its name is, ignoring case and spacing.
    static func preset(of activity: ActivityDTO, among presets: [String]) -> String? {
        func folded(_ name: String) -> String { name.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() }
        if let preset = activity.presetName, let found = presets.first(where: { folded($0) == folded(preset) }) { return found }
        let name = folded(activity.displayName)
        return presets.first { folded($0) == name }
    }

    static func totals(
        of activities: [ActivityDTO], period: ActivityTotalsDTO.Period, split: ActivityTotalsDTO.Split = .none,
        presets: [String] = [], weekStart: String
    ) -> ActivityTotalsDTO {
        let calendar = ActivityTotalsDTO(period: period, weekStart: weekStart, buckets: [], total: .init()).calendar()
        let component: Calendar.Component = switch period {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
        struct Key: Hashable { var start: DayKey, sport: String?, preset: String? }
        var sums: [Key: ActivityTotalsDTO.Sums] = [:]
        var counted: [ActivityDTO] = []
        for activity in activities {
            guard let start = activity.startDate, let first = calendar.dateInterval(of: component, for: start)?.start else { continue }
            let preset = split == .preset ? preset(of: activity, among: presets) : nil
            if split == .preset, preset == nil { continue }  // not a preset: left out, totals too
            let sport = split == .sport ? ActivityFilter.sport(activity.sportType) : nil
            sums[Key(start: DayKey(date: first, calendar: calendar), sport: sport, preset: preset), default: .init()].add(activity)
            counted.append(activity)
        }
        // By period, then sport ("unknown" sorting with the names), or presets in the user's order.
        let order = { (preset: String?) in preset.flatMap { presets.firstIndex(of: $0) } ?? -1 }
        let buckets = sums.map {
            ActivityTotalsDTO.Bucket(start: $0.key.start, sportType: $0.key.sport, preset: $0.key.preset, sums: $0.value)
        }
        .sorted { ($0.start, $0.sportType ?? "", order($0.preset)) < ($1.start, $1.sportType ?? "", order($1.preset)) }
        var total = ActivityTotalsDTO.Sums()
        for bucket in buckets { total += bucket.sums }
        let garmin = Set(counted.compactMap(\.attribution)).sorted()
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

import Foundation

// `GET /injuries/{id}/course`, as the server builds it (its services/injuries.py `course` and
// `activities_from`, and services/activities.py's filters). The fake's "server time zone" is
// the Mac's, as `DayKey(date:)` uses.
extension FakeTerminatorServer {
    /// The most days of activities a course shows (the server's `COURSE_DAYS`).
    static let courseDays = 366

    func routeInjuryCourse(_ id: String, url: URL, state: inout State) throws -> (Int, Data?) {
        guard let injury = state.injuries.first(where: { $0.id.uuidString.lowercased() == id }) else {
            return (404, try encoder.encode(["detail": "Injury not found"]))
        }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let sports = Set(query.filter { $0.name == "sport_type" }.compactMap(\.value))
        let presets = query.filter { $0.name == "preset" }.compactMap(\.value)
        return (200, try encoder.encode(Self.course(of: injury, sports: sports, presets: presets.isEmpty ? nil : presets, state: state)))
    }

    static func course(of injury: InjuryDTO, sports: Set<String>, presets: [String]?, state: State) -> [CourseDayDTO] {
        let checkIns = injury.checkIns ?? []
        let (first, last) = activityDays(of: injury, lastCheckIn: checkIns.map(\.checkedOn).max())
        let presetKeys = presets.map { Set($0.map(NamePresets.key)).subtracting([""]) }
        var days: [DayKey: CourseDayDTO] = [:]
        func add(_ on: DayKey, _ change: (inout CourseDayDTO) -> Void) {
            change(&days[on, default: CourseDayDTO(date: on, checkIns: [], activities: [])])
        }
        // Oldest first within a day, as `GET /injuries/{id}` lists them newest first.
        for checkIn in checkIns.sorted(by: { $0.createdAt < $1.createdAt }) {
            add(checkIn.checkedOn) { $0.checkIns.append(checkIn) }
        }
        let shown = state.activities.filter { activity in
            guard let start = activity.startDate else { return false }
            let day = DayKey(date: start)
            guard first <= day, day <= last else { return false }
            if !sports.isEmpty {
                let sport = activity.sportType ?? ""
                guard sports.contains(sport) || (sports.contains("unknown") && sport.isEmpty) else { return false }
            }
            if let presetKeys { return presetKeys.contains(NamePresets.key(activity.displayName)) }
            return true
        }
        for activity in shown.sorted(by: { ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast) }) {
            guard let start = activity.startDate else { continue }
            let item = CourseActivityDTO(
                id: activity.id, name: activity.localName ?? activity.name, sportType: activity.sportType, startDate: start,
                attribution: activity.attribution
            )
            add(DayKey(date: start)) { $0.activities.append(item) }
        }
        return days.values.sorted { $0.date > $1.date }
    }

    /// From its start to its end (or today while it lasts, or its last check-in if later), at
    /// most the last `courseDays` of that.
    static func activityDays(of injury: InjuryDTO, lastCheckIn: DayKey?) -> (DayKey, DayKey) {
        var last = injury.endedOn ?? DayKey(date: .now)
        if let lastCheckIn, lastCheckIn > last { last = lastCheckIn }
        let earliest = (last.date()?.addingTimeInterval(-Double(courseDays - 1) * 86400)).map { DayKey(date: $0) }
        let first = earliest.map { max(injury.startedOn, $0) } ?? injury.startedOn
        return (first, last)
    }
}

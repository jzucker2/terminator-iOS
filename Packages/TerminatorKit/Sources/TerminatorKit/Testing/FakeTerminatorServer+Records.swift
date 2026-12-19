import Foundation

// `GET /activities/records`, as the server's 0.78.0 builds it (its services/breakdowns.py
// `records`): the fastest `top` best efforts per distance, among the runs the filters match
// that have a start time, ranked by elapsed time, then the earlier run. Its best efforts are the
// ones the state's activities keep in their `details`, only for those with full details
// fetched, as the server's table holds them. The fake's "account time zone" is the Mac's.
extension FakeTerminatorServer {
    func routeActivityRecords(url: URL, state: State) throws -> (Int, Data?) {
        guard state.hasRecords else { return (404, try encoder.encode(["detail": "Not Found"])) }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        let top = value("top").flatMap(Int.init) ?? 3
        guard (1...10).contains(top) else {
            return (422, try encoder.encode(["detail": "Input should be between 1 and 10"]))
        }
        let after = value("after").flatMap(Self.serverDate)
        let before = value("before").flatMap(Self.serverDate)
        let runTypes = SportGroup.named("Running")?.sportTypes ?? []
        let runs = state.activities.filter { activity in
            guard runTypes.contains(activity.sportType ?? "") else { return false }
            guard let start = activity.startDate else { return after == nil && before == nil }
            if let after, start < after { return false }
            if let before, start >= before { return false }
            return true
        }
        struct Found { var effort: ActivityDetails.BestEffort, run: ActivityDTO }
        var byName: [String: [Found]] = [:]
        for run in runs where run.detailsFetchedAt != nil && run.startDate != nil {
            for effort in run.details?.bestEfforts ?? [] {
                guard let name = effort.name, effort.elapsedTimeSeconds != nil else { continue }
                byName[name, default: []].append(Found(effort: effort, run: run))
            }
        }
        let distances = byName.map { name, found in
            let fastest = found.sorted {
                ($0.effort.elapsedTimeSeconds ?? 0, $0.run.startDate ?? .distantPast)
                    < ($1.effort.elapsedTimeSeconds ?? 0, $1.run.startDate ?? .distantPast)
            }.prefix(top)
            return ActivityRecordsDTO.Distance(
                name: name, distanceMeters: found.first?.effort.distanceMeters ?? 0,
                efforts: fastest.map { found in
                    ActivityRecordsDTO.Effort(
                        elapsedTimeSeconds: Int((found.effort.elapsedTimeSeconds ?? 0).rounded()), prRank: found.effort.prRank,
                        activityID: found.run.id, activityName: found.run.displayName, startDate: found.run.startDate ?? .distantPast,
                        attribution: found.run.attribution
                    )
                }
            )
        }.sorted { ($0.distanceMeters, $0.name) < ($1.distanceMeters, $1.name) }
        let garmin = Set(distances.flatMap(\.efforts).compactMap(\.attribution)).sorted()
        let missing = runs.filter { $0.detailsFetchedAt == nil }.count
        // Whatever the filters: every run's with best efforts, newest first (0.78.0).
        let years = Set(state.activities.compactMap { activity -> Int? in
            guard runTypes.contains(activity.sportType ?? ""), activity.detailsFetchedAt != nil,
                  !(activity.details?.bestEfforts ?? []).isEmpty, let start = activity.startDate else { return nil }
            return Calendar.current.component(.year, from: start)
        }).sorted(by: >)
        let records = ActivityRecordsDTO(distances: distances, runsWithoutDetails: missing, garminDevices: garmin, years: years)
        return (200, try encoder.encode(records))
    }

    /// For the app's tests: every run's full details fetched, as each run's page would, so they
    /// have best efforts for Records.
    public func fetchEveryRunsDetails() {
        let runTypes = SportGroup.named("Running")?.sportTypes ?? []
        withState { state in
            for index in state.activities.indices where runTypes.contains(state.activities[index].sportType ?? "") {
                Self.fillDetails(&state.activities[index], fetchedAt: .now)
            }
        }
    }

    /// For the app's tests: a 5 km run `daysAgo` back (older than the cache keeps, say), with its
    /// full details fetched or not. Its id.
    @discardableResult
    public func addRun(name: String, daysAgo: Int, details: Bool = false) -> UUID {
        let start = Date.now.addingTimeInterval(-Double(daysAgo) * 86400)
        var run = ActivityDTO.sample(name: name, sport: "Run", start: start, meters: 5000, seconds: 1500)
        if details { Self.fillDetails(&run, fetchedAt: .now) }
        withState { $0.activities.append(run) }
        return run.id
    }

    /// A filter's date: with an offset, or a day without one, read in the "account's" time zone.
    static func serverDate(_ text: String) -> Date? {
        if let date = try? Date(text, strategy: .iso8601) { return date }
        return DayKey(rawValue: text)?.date()
    }
}

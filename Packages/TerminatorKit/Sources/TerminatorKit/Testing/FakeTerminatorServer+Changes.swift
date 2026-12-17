import Foundation

/// `GET /changes?since=`: each cursor stands for a snapshot of what the user had then, and the
/// answer is what differs from it now. So a test can change the state any way it likes (as Strava
/// or the web would) and the answer still says what changed.
extension FakeTerminatorServer {
    struct ChangesSnapshot: Sendable {
        var activities: [UUID: ActivityDTO]
        var measurements: [UUID: MeasurementDTO]
        var days: [DayKey: DayDTO]
        var gear: [GearDTO]
        /// Whole, with their check-ins: a check-in added or deleted changes `injuries`.
        var injuries: [InjuryDTO]
        var presets: [String]
        var defaultGear: Set<String>
    }

    static func snapshot(_ state: State) -> ChangesSnapshot {
        ChangesSnapshot(
            activities: Dictionary(state.activities.map { ($0.id, served($0, state: state)) }, uniquingKeysWith: { _, last in last }),
            measurements: Dictionary(state.measurements.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last }),
            days: Dictionary(state.days.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last }),
            gear: state.gear, injuries: state.injuries, presets: state.presets,
            defaultGear: Set(state.gear.filter(\.isDefault).map(\.id))
        )
    }

    func routeChanges(url: URL, state: inout State) throws -> (Int, Data?) {
        let since = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "since" }?.value
        state.changesAsked.append(since)
        let now = Self.snapshot(state)
        state.changesCount += 1
        let cursor = "cursor-\(state.changesCount)"
        state.changesSnapshots[cursor] = now
        guard let since, let then = state.changesSnapshots[since], !state.changesResetsAlways else {
            return (200, try encoder.encode(ChangesDTO(cursor: cursor, reset: true)))
        }
        let answer = ChangesDTO(
            cursor: cursor,
            refetchActivities: then.presets != now.presets || then.defaultGear != now.defaultGear,
            activities: now.activities.values.filter { then.activities[$0.id] != $0 },
            measurements: now.measurements.values.filter { then.measurements[$0.id] != $0 },
            days: now.days.values.filter { then.days[$0.day] != $0 },
            gear: then.gear == now.gear ? nil : now.gear,
            injuries: then.injuries == now.injuries ? nil : Self.injuryList(state),
            deleted: ChangesDTO.Deleted(
                activities: then.activities.keys.filter { now.activities[$0] == nil },
                measurements: then.measurements.keys.filter { now.measurements[$0] == nil },
                days: then.days.keys.filter { now.days[$0] == nil }
            )
        )
        return (200, try encoder.encode(answer))
    }
}

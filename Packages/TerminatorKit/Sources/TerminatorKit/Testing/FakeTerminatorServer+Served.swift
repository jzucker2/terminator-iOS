import Foundation

// An activity as the server's routes answer with it (its `ActivityPublic`, and `ActivityDetail`
// on the activity's own).
extension FakeTerminatorServer {
    /// An activity as the server answers with it: with what it's missing (`push.missing`'s rules).
    /// Only the activity's own routes send `raw` (`withDetails`), and before its full details are
    /// fetched it has none of what they add: an empty one.
    static func served(_ activity: ActivityDTO, state: State, withDetails: Bool = false) -> ActivityDTO {
        var served = activity
        served.missing = missing(of: activity, state: state)
        served.details = withDetails ? (activity.detailsFetchedAt == nil ? ActivityDetails() : activity.details) : nil
        return served
    }

    static func missing(of activity: ActivityDTO, state: State) -> [String] {
        let generic = activity.genericName == true
        switch activity.sportType {
        case "Run", "TrailRun", "VirtualRun":
            let onDefault = state.gear.contains { $0.id == activity.gearID && $0.isDefault }
            return (activity.gearID == nil || onDefault ? ["shoes"] : []) + (generic ? ["name"] : [])
        case "Workout", "WeightTraining":
            let key = { (name: String) in ActivityName.tidy(name).lowercased() }
            let isPreset = activity.presetName != nil || state.presets.contains { key($0) == key(activity.displayName) }
            return isPreset ? [] : ["preset"]
        case "Yoga":
            return generic ? ["name"] : []
        default:
            return []
        }
    }
}

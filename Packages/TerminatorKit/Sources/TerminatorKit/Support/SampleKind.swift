/// What a sample notification is of (`POST /devices/current/test-push`'s `kind`): a run (both
/// its notifications, shoes and name), a workout (its presets) or yoga (its name), built from the
/// user's newest activity of that sport, with every button offered. Its buttons act on that
/// activity, as a real notification's do.
public enum SampleKind: String, Sendable, CaseIterable, Identifiable {
    case run, workout, yoga

    public var id: String { rawValue }

    /// The server's sport types each covers (its `push.sport_for`).
    public var sportTypes: Set<String> {
        switch self {
        case .run: SportType.runs
        case .workout: ["Workout", "WeightTraining"]
        case .yoga: ["Yoga"]
        }
    }
}

import Foundation

/// Whose default a bike or pair of shoes is, as the server's web app tags it on its Gear page
/// (its `_gear_tags.html`). Strava's default (its `primary`) is the pair Strava puts on every
/// new activity by itself, so a run with it counts as missing its shoes (the server's 0.61.0);
/// a default of the user's own (`local_default`) is kept on the server, for it and this app,
/// and Strava's stays as it is.
public enum GearDefault: Sendable, Equatable {
    /// The user's own default for its kind, set here or on the web.
    case local
    /// Strava's default, and the default here too.
    case strava
    /// Strava's default, which the user's own default replaces here.
    case stravaReplaced

    /// The tag on its row, in the web app's words.
    public var tag: String {
        switch self {
        case .local: "Local default"
        case .strava: "Default"
        case .stravaReplaced: "Strava default"
        }
    }

    /// Which it is, if any: `isDefault` is the default of its kind as worked out here, so a
    /// change not sent yet shows at once.
    public static func of(isDefault: Bool, localDefault: Bool, primary: Bool?) -> GearDefault? {
        if localDefault, isDefault { return .local }
        if isDefault { return .strava }
        if primary == true { return .stravaReplaced }
        return nil
    }
}

public extension CachedGear {
    var defaultKind: GearDefault? { GearDefault.of(isDefault: isDefault, localDefault: localDefault, primary: primary) }
}

import Foundation

/// The `terminator` part of a push notification's payload (version 1). See the backend's
/// `docs/push-notifications.md`. Unknown keys are ignored, as the server may add them.
public struct PushPayload: Decodable, Sendable, Equatable {
    public struct Shoe: Decodable, Sendable, Equatable {
        public var id: String
        public var name: String
        public var current: Bool
    }

    public var version: Int
    public var event: String
    public var activityID: UUID?
    public var sportType: String?
    public var missing: [String]
    public var renameOnStrava: Bool
    public var shoes: [Shoe]
    public var presets: [String]
    public var rename: Bool

    private enum CodingKeys: String, CodingKey {
        case event, missing, shoes, presets, rename
        case version = "v"
        case activityID = "activity_id"
        case sportType = "sport_type"
        case renameOnStrava = "rename_on_strava"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        event = try container.decodeIfPresent(String.self, forKey: .event) ?? ""
        activityID = try container.decodeIfPresent(UUID.self, forKey: .activityID)
        sportType = try container.decodeIfPresent(String.self, forKey: .sportType)
        missing = try container.decodeIfPresent([String].self, forKey: .missing) ?? []
        renameOnStrava = try container.decodeIfPresent(Bool.self, forKey: .renameOnStrava) ?? false
        shoes = try container.decodeIfPresent([Shoe].self, forKey: .shoes) ?? []
        presets = try container.decodeIfPresent([String].self, forKey: .presets) ?? []
        rename = try container.decodeIfPresent(Bool.self, forKey: .rename) ?? false
    }

    /// The payload from a notification's `userInfo`, if it has one this app understands.
    public static func from(userInfo: [AnyHashable: Any]) -> PushPayload? {
        guard let section = userInfo["terminator"],
              JSONSerialization.isValidJSONObject(section),
              let data = try? JSONSerialization.data(withJSONObject: section),
              let payload = try? JSONDecoder().decode(PushPayload.self, from: data),
              payload.version == 1 else {
            return nil
        }
        return payload
    }
}

/// Notification categories and action identifiers the server and app agree on.
public enum PushCategory {
    public static let run = "terminator.run"
    public static let workout = "terminator.workout"
    public static let yoga = "terminator.yoga"
    public static let test = "terminator.test"

    public static let renameAction = "rename"
}

public enum PushToken {
    /// APNs device tokens are sent to the server as lowercase hex.
    public static func hex(_ token: Data) -> String {
        token.map { String(format: "%02x", $0) }.joined()
    }
}

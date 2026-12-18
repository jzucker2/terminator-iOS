import Foundation

/// The `terminator` part of a push notification's payload, version 2 (the server's 0.43.0,
/// which split a run's notification in two). See the server's `docs/push-notifications.md`.
/// Unknown keys are ignored, as the server may add them; another version is ignored whole.
/// Only what a notification offers is in it: a run's shoes one has `shoes`, its name one
/// `rename`, a workout's `presets`.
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
    /// A sample from Settings (the server's 0.49.0): its buttons are shown but change nothing here.
    public var sample: Bool
    /// A check-in reminder's current injuries without a check-in that day, oldest first (the
    /// server's 0.68.0): a tap opens them. Never their names.
    public var injuryIDs: [UUID]

    private enum CodingKeys: String, CodingKey {
        case event, missing, shoes, presets, rename, sample
        case version = "v"
        case activityID = "activity_id"
        case sportType = "sport_type"
        case renameOnStrava = "rename_on_strava"
        case injuryIDs = "injury_ids"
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
        sample = try container.decodeIfPresent(Bool.self, forKey: .sample) ?? false
        injuryIDs = try container.decodeIfPresent([UUID].self, forKey: .injuryIDs) ?? []
    }

    /// The version this app reads. The server raises it only for changes that would break apps.
    public static let supportedVersion = 2

    /// The payload from a notification's `userInfo`, if it has one this app understands.
    public static func from(userInfo: [AnyHashable: Any]) -> PushPayload? {
        guard let section = userInfo["terminator"],
              JSONSerialization.isValidJSONObject(section),
              let data = try? JSONSerialization.data(withJSONObject: section),
              let payload = try? JSONDecoder().decode(PushPayload.self, from: data),
              payload.version == supportedVersion else {
            return nil
        }
        return payload
    }
}

/// Notification categories and action identifiers the server and app agree on.
public enum PushCategory {
    /// A run gets two notifications: its shoes (buttons, built by the content extension) and
    /// its name (a text field). iOS shows one kind of action well on a notification.
    public static let runShoes = "terminator.run.shoes"
    public static let runRename = "terminator.run.rename"
    public static let workout = "terminator.workout"
    public static let yoga = "terminator.yoga"
    /// A run's post-run stretch reminder (the server's 0.56.0, `event` `activity.stretch`): no
    /// actions, and a tap opens the run.
    public static let runStretch = "terminator.run.stretch"
    /// A Strava sync the user started finishing (the server's 0.68.0, `event` `sync.done`): no
    /// actions, no activity; a tap opens Activities.
    public static let syncDone = "terminator.sync.done"
    /// The daily injury check-in reminder (the server's 0.68.0, `event` `injury.check_in`): no
    /// actions; a tap opens the injuries it names (`injury_ids`).
    public static let checkIn = "terminator.injury.check_in"
    public static let test = "terminator.test"
    /// Never sent by the server. The app registers it while the "Notification actions" switch
    /// is off, so the content extension, which can't read the app's settings, knows not to add
    /// buttons the app would ignore.
    public static let actionsOff = "terminator.actions-off"

    public static let renameAction = "rename"
    /// `shoes:<gear id>`: put these shoes on the activity.
    public static let shoesActionPrefix = "shoes:"
    /// `preset:<index>`: rename it to the payload's preset at that index.
    public static let presetActionPrefix = "preset:"
}

/// The identifiers of an activity's delivered notifications: each one's collapse id, which the
/// server sets. A workout's or yoga session's is the activity's id; a run's two add `:shoes` or
/// `:rename`, so neither replaces the other.
public enum DeliveredNotification {
    /// The ones that ask for a name: a run's name notification, or a workout's or yoga's.
    public static func naming(_ activityID: UUID) -> [String] {
        [activityID.uuidString.lowercased() + ":rename", activityID.uuidString.lowercased()]
    }

    /// A run's shoes notification.
    public static func shoes(_ activityID: UUID) -> [String] {
        [activityID.uuidString.lowercased() + ":shoes"]
    }
}

/// A button on an expanded notification, as the Notification Content Extension shows it. Built
/// from the payload: the shoes, presets and renaming differ for each notification, so fixed
/// categories can't list them. Tapping one wakes the app, which reads it with ``PushAction``.
public struct NotificationChoice: Sendable, Equatable {
    public var identifier: String
    public var title: String
    /// Rename: the button asks for text.
    public var takesText: Bool
}

public extension PushPayload {
    /// The buttons to show, in the server's order: a run's shoes (the default first), or a
    /// workout's presets. (Renaming is a category's own action; it's here only if a payload
    /// asks for it.)
    var choices: [NotificationChoice] {
        var choices = shoes.map { shoe in
            NotificationChoice(
                identifier: PushCategory.shoesActionPrefix + shoe.id,
                title: shoe.current ? "\(shoe.name) ✓" : shoe.name, takesText: false
            )
        }
        choices += presets.enumerated().map { index, preset in
            NotificationChoice(identifier: PushCategory.presetActionPrefix + String(index), title: preset, takesText: false)
        }
        if rename {
            choices.append(NotificationChoice(identifier: PushCategory.renameAction, title: "Rename", takesText: true))
        }
        return choices
    }
}

/// What a tapped notification button asks for.
public enum PushAction: Equatable, Sendable {
    case rename(String)
    case shoes(gearID: String)
    /// Rename to one of the user's name presets.
    case preset(String)
    /// The notification itself, or anything else: open the activity.
    case open

    /// `text` is what was typed into a text button; `payload` names the presets.
    public init(identifier: String, text: String?, payload: PushPayload) {
        if identifier == PushCategory.renameAction {
            // Tidied as the server tidies names; empty when nothing (or only spaces) was typed,
            // which the app ignores.
            self = .rename(ActivityName.tidy(text ?? ""))
        } else if identifier.hasPrefix(PushCategory.shoesActionPrefix) {
            let gear = String(identifier.dropFirst(PushCategory.shoesActionPrefix.count))
            self = gear.isEmpty ? .open : .shoes(gearID: gear)
        } else if identifier.hasPrefix(PushCategory.presetActionPrefix),
                  let index = Int(identifier.dropFirst(PushCategory.presetActionPrefix.count)),
                  payload.presets.indices.contains(index) {
            self = .preset(payload.presets[index])
        } else {
            self = .open
        }
    }
}

public enum PushToken {
    /// APNs device tokens are sent to the server as lowercase hex.
    public static func hex(_ token: Data) -> String {
        token.map { String(format: "%02x", $0) }.joined()
    }
}

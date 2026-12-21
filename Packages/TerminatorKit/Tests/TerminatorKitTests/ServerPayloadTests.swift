import Foundation
import Testing

@testable import TerminatorKit

/// The server's own example notifications, read as the app reads them: one of every kind it
/// sends, copied as they are from its docs (`docs/push-notifications.md`, "The payload"; a
/// server test checks each against what it really sends, from its 0.60.0). When the server
/// changes them, copy the new ones here: a test failing then means the app no longer reads what
/// the server sends.
@Suite("The server's example notifications")
struct ServerPayloadTests {
    static let runShoes = """
        {
          "aps": {
            "alert": {
              "title": "Morning Run",
              "subtitle": "Garmin Forerunner 265",
              "body": "Which shoes did you wear?"
            },
            "category": "terminator.run.shoes",
            "sound": "default",
            "thread-id": "terminator.activities"
          },
          "terminator": {
            "v": 2,
            "event": "activity.created",
            "activity_id": "6f0c1d2e-8a4b-4c3d-9e5f-1a2b3c4d5e6f",
            "sport_type": "Run",
            "missing": ["shoes", "name", "stretch"],
            "rename_on_strava": true,
            "shoes": [
              {"id": "g12345", "name": "Pegasus 41", "current": true},
              {"id": "g67890", "name": "Vaporfly 3", "current": false}
            ]
          }
        }
        """

    static let runRename = """
        {
          "aps": {
            "alert": {
              "title": "Morning Run",
              "subtitle": "Garmin Forerunner 265",
              "body": "Give it a name?"
            },
            "category": "terminator.run.rename",
            "sound": "default",
            "thread-id": "terminator.activities"
          },
          "terminator": {
            "v": 2,
            "event": "activity.created",
            "activity_id": "6f0c1d2e-8a4b-4c3d-9e5f-1a2b3c4d5e6f",
            "sport_type": "Run",
            "missing": ["shoes", "name", "stretch"],
            "rename_on_strava": true,
            "rename": true
          }
        }
        """

    static let runStretch = """
        {
          "aps": {
            "alert": {
              "title": "Morning Run",
              "subtitle": "Garmin Forerunner 265",
              "body": "Time for your post-run stretch."
            },
            "category": "terminator.run.stretch",
            "sound": "default",
            "thread-id": "terminator.activities"
          },
          "terminator": {
            "v": 2,
            "event": "activity.stretch",
            "activity_id": "6f0c1d2e-8a4b-4c3d-9e5f-1a2b3c4d5e6f",
            "sport_type": "Run",
            "missing": ["shoes", "name", "stretch"]
          }
        }
        """

    static let workout = """
        {
          "aps": {
            "alert": {
              "title": "Evening Workout",
              "body": "Which workout was it?"
            },
            "category": "terminator.workout",
            "sound": "default",
            "thread-id": "terminator.activities"
          },
          "terminator": {
            "v": 2,
            "event": "activity.created",
            "activity_id": "2b7e4f1a-3c5d-4e6f-8a9b-0c1d2e3f4a5b",
            "sport_type": "Workout",
            "missing": ["preset"],
            "rename_on_strava": true,
            "presets": ["Planks & Abs", "Back & Bis", "Chest & Tris", "Leg Day", "Post Run Stretch"]
          }
        }
        """

    static let yoga = """
        {
          "aps": {
            "alert": {
              "title": "Morning Yoga",
              "body": "Give it a name?"
            },
            "category": "terminator.yoga",
            "sound": "default",
            "thread-id": "terminator.activities"
          },
          "terminator": {
            "v": 2,
            "event": "activity.created",
            "activity_id": "9d8c7b6a-5f4e-4d3c-8b2a-1f0e9d8c7b6a",
            "sport_type": "Yoga",
            "missing": ["name"],
            "rename_on_strava": true,
            "rename": true
          }
        }
        """

    static let sample = """
        {
          "aps": {
            "alert": {
              "title": "Sample: Morning Yoga",
              "body": "Give it a name?"
            },
            "category": "terminator.yoga",
            "sound": "default",
            "thread-id": "terminator.activities"
          },
          "terminator": {
            "v": 2,
            "event": "activity.created",
            "activity_id": "9d8c7b6a-5f4e-4d3c-8b2a-1f0e9d8c7b6a",
            "sport_type": "Yoga",
            "missing": ["name"],
            "rename_on_strava": true,
            "rename": true,
            "sample": true
          }
        }
        """

    static let test = """
        {
          "aps": {
            "alert": {
              "title": "Notifications work",
              "body": "This phone gets them."
            },
            "category": "terminator.test",
            "sound": "default"
          },
          "terminator": {
            "v": 2,
            "event": "test"
          }
        }
        """

    static let syncDone = """
        {
          "aps": {
            "alert": {
              "title": "Strava sync done",
              "body": "New activities: 12."
            },
            "category": "terminator.sync.done",
            "sound": "default",
            "thread-id": "terminator.sync"
          },
          "terminator": {
            "v": 2,
            "event": "sync.done",
            "full": true,
            "new_activities": 12
          }
        }
        """

    static let checkIn = """
        {
          "aps": {
            "alert": {
              "title": "Injury check-in",
              "body": "How are you feeling today?"
            },
            "category": "terminator.injury.check_in",
            "sound": "default",
            "thread-id": "terminator.injuries"
          },
          "terminator": {
            "v": 2,
            "event": "injury.check_in",
            "day": "2026-12-07",
            "injury_ids": [
              "4a1b2c3d-5e6f-4a7b-8c9d-0e1f2a3b4c5d",
              "7e6d5c4b-3a2f-4e1d-9c8b-7a6f5e4d3c2b"
            ]
          }
        }
        """

    static let activityID = UUID(uuidString: "6f0c1d2e-8a4b-4c3d-9e5f-1a2b3c4d5e6f")!

    /// The whole notification as iOS hands it over (`userInfo`), and its category.
    private func notification(_ json: String) throws -> (userInfo: [AnyHashable: Any], category: String?) {
        let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
        let userInfo = try #require(object as? [AnyHashable: Any])
        let aps = userInfo["aps"] as? [String: Any]
        return (userInfo, aps?["category"] as? String)
    }

    @Test func aRunsShoesNotificationOffersItsShoes() throws {
        let (userInfo, category) = try notification(Self.runShoes)
        #expect(category == PushCategory.runShoes)
        let payload = try #require(PushPayload.from(userInfo: userInfo))
        #expect(payload.version == PushPayload.supportedVersion)
        #expect(payload.event == "activity.created")
        #expect(payload.activityID == Self.activityID)
        #expect(payload.sportType == "Run")
        #expect(payload.missing == ["shoes", "name", "stretch"])
        #expect(payload.renameOnStrava)
        // What the Notification Content Extension shows: the shoes, the current one marked.
        #expect(payload.choices == [
            NotificationChoice(identifier: "shoes:g12345", title: "Pegasus 41 ✓", takesText: false),
            NotificationChoice(identifier: "shoes:g67890", title: "Vaporfly 3", takesText: false)
        ])
        // And what a tap asks for: PATCH /activities/{id} with that gear_id.
        #expect(PushAction(identifier: "shoes:g67890", text: nil, payload: payload) == .shoes(gearID: "g67890"))
        // Picking shoes clears this one: its collapse id, as the server sets it.
        #expect(DeliveredNotification.shoes(Self.activityID) == ["6f0c1d2e-8a4b-4c3d-9e5f-1a2b3c4d5e6f:shoes"])
    }

    @Test func aWorkoutOffersItsPresets() throws {
        let (userInfo, category) = try notification(Self.workout)
        #expect(category == PushCategory.workout)
        let payload = try #require(PushPayload.from(userInfo: userInfo))
        #expect(payload.sportType == "Workout")
        #expect(payload.missing.compactMap(ActivityGap.init(rawValue:)) == [.preset])
        #expect(payload.choices.map(\.title) == ["Planks & Abs", "Back & Bis", "Chest & Tris", "Leg Day", "Post Run Stretch"])
        #expect(payload.choices.allSatisfy { !$0.takesText })
        #expect(PushAction(identifier: PushCategory.presetActionPrefix + "3", text: nil, payload: payload) == .preset("Leg Day"))
    }

    @Test func yogaAsksForANameAndASampleSaysItsOne() throws {
        let (userInfo, category) = try notification(Self.yoga)
        #expect(category == PushCategory.yoga)
        let payload = try #require(PushPayload.from(userInfo: userInfo))
        #expect(payload.rename && !payload.sample)
        #expect(payload.choices.map(\.identifier) == [PushCategory.renameAction])
        let sample = try #require(PushPayload.from(userInfo: try notification(Self.sample).userInfo))
        #expect(sample.sample)
        #expect(sample.activityID == payload.activityID)  // a real activity's, its buttons tried as a dry run
    }

    @Test func aSamplesButtonsSayWhatTheyWouldDoInstead() throws {
        // A sample is a real one's payload with `"sample": true` in `terminator` (the server's docs).
        let sample = Self.runShoes.replacingOccurrences(of: #""terminator": {"#, with: #""terminator": {"sample": true, "#)
        let payload = try #require(PushPayload.from(userInfo: try notification(sample).userInfo))
        #expect(payload.sample)
        #expect(PushPayload.from(userInfo: try notification(Self.runShoes).userInfo)?.sample == false)
        // Its buttons send the real request as a dry run (the server's 0.51.0).
        let id = Self.activityID
        let shoes = try #require(SampleTry.endpoint(for: .shoes(gearID: "g67890"), activityID: id, payload: payload))
        #expect(shoes.method == .patch)
        #expect(shoes.query == [URLQueryItem(name: "dry_run", value: "true")])
        let rename = try #require(SampleTry.endpoint(for: .rename("Hill repeats"), activityID: id, payload: payload))
        #expect(rename.path.hasSuffix("/rename") && rename.query.map(\.name) == ["dry_run"])
        #expect(SampleTry.endpoint(for: .rename(""), activityID: id, payload: payload) == nil)  // nothing typed
        #expect(SampleTry.endpoint(for: .open, activityID: id, payload: payload) == nil)  // opening it is fine
        // A real one's buttons send no dry run.
        #expect(API.editActivity(id, ActivityEdit(gearID: "g67890")).query.isEmpty)
    }

    @Test func aRunsNameNotificationAsksForAName() throws {
        let (userInfo, category) = try notification(Self.runRename)
        #expect(category == PushCategory.runRename)
        let payload = try #require(PushPayload.from(userInfo: userInfo))
        #expect(payload.activityID == Self.activityID)
        #expect(payload.rename)
        #expect(payload.shoes.isEmpty)  // never buttons beside the text input
        #expect(payload.renameOnStrava)  // so the rename goes to Strava too
        #expect(PushAction(identifier: "rename", text: " Hill repeats ", payload: payload) == .rename("Hill repeats"))
        #expect(DeliveredNotification.naming(Self.activityID).contains("6f0c1d2e-8a4b-4c3d-9e5f-1a2b3c4d5e6f:rename"))
    }

    @Test func theTestNotificationIsRead() throws {
        let (userInfo, category) = try notification(Self.test)
        #expect(category == PushCategory.test)
        let payload = try #require(PushPayload.from(userInfo: userInfo))
        #expect(payload.event == "test")
        #expect(payload.activityID == nil)
        #expect(payload.choices.isEmpty)
        #expect(PushAction(identifier: "com.apple.UNNotificationDefaultActionIdentifier", text: nil, payload: payload) == .open)
    }

    @Test func aSyncFinishingHasNoButtonsAndNoActivity() throws {
        let (userInfo, category) = try notification(Self.syncDone)
        #expect(category == PushCategory.syncDone)
        let payload = try #require(PushPayload.from(userInfo: userInfo))
        #expect(payload.event == "sync.done")
        #expect(payload.activityID == nil)
        #expect(payload.injuryIDs.isEmpty)
        #expect(payload.choices.isEmpty)
        #expect(PushAction(identifier: "com.apple.UNNotificationDefaultActionIdentifier", text: nil, payload: payload) == .open)
    }

    @Test func aCheckInReminderNamesItsInjuriesOldestFirst() throws {
        let (userInfo, category) = try notification(Self.checkIn)
        #expect(category == PushCategory.checkIn)
        let payload = try #require(PushPayload.from(userInfo: userInfo))
        #expect(payload.event == "injury.check_in")
        #expect(payload.activityID == nil)
        #expect(payload.injuryIDs == [
            UUID(uuidString: "4a1b2c3d-5e6f-4a7b-8c9d-0e1f2a3b4c5d"), UUID(uuidString: "7e6d5c4b-3a2f-4e1d-9c8b-7a6f5e4d3c2b")
        ])
        #expect(payload.choices.isEmpty)
        #expect(PushAction(identifier: "com.apple.UNNotificationDefaultActionIdentifier", text: nil, payload: payload) == .open)
    }

    @Test func aRunsStretchReminderHasNoButtonsAndOpensTheRun() throws {
        let (userInfo, category) = try notification(Self.runStretch)
        #expect(category == PushCategory.runStretch)
        let payload = try #require(PushPayload.from(userInfo: userInfo))
        #expect(payload.event == "activity.stretch")
        #expect(payload.activityID == Self.activityID)
        #expect(payload.missing.compactMap(ActivityGap.init(rawValue:)) == [.shoes, .name, .stretch])
        #expect(payload.choices.isEmpty)
        #expect(PushAction(identifier: "com.apple.UNNotificationDefaultActionIdentifier", text: nil, payload: payload) == .open)
    }
}

/// What the app sends and reads beside notifications, from the server's 0.46.0: its feature
/// switches and which weather and air quality sources it offers (the two examples in its docs,
/// `docs/ios-app.md`, as they are) and the payload version a device says it reads.
@Suite("The server's feature switches and payload versions")
struct ClientConfigTests {
    static let example = """
        {"features": {"health_sync": true, "background_refresh": true,
                      "notification_actions": true, "verbose_logging": false},
         "web_app": true}
        """

    /// The server's 0.86.0's.
    static let conditionsExample = """
        {"conditions": {
           "weather":     {"configured": true, "enabled": true,  "on": true,  "days_back": 3},
           "air_quality": {"configured": true, "enabled": false, "on": false, "days_back": 365},
           "open_meteo":  {"configured": true, "enabled": true,  "on": true,  "days_back": 730}}}
        """

    /// The two examples as one answer, as the server sends them together.
    static func answer(_ examples: String...) throws -> Data {
        var whole: [String: Any] = [:]
        for example in examples {
            let object = try #require(try JSONSerialization.jsonObject(with: Data(example.utf8)) as? [String: Any])
            whole.merge(object) { _, new in new }
        }
        return try JSONSerialization.data(withJSONObject: whole)
    }

    /// Any answer's `conditions`, as JSON text to put in one.
    static let conditions = #""conditions": {"weather": {"configured": true, "enabled": true, "on": true, "days_back": 3}, "#
        + #""air_quality": {"configured": false, "enabled": true, "on": false, "days_back": 3}, "#
        + #""open_meteo": {"configured": true, "enabled": true, "on": true, "days_back": 3}}"#

    private func encoded(_ value: some Encodable) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    @Test func readsTheServersExample() throws {
        let config = try JSONDecoder().decode(ClientConfig.self, from: Self.answer(Self.example, Self.conditionsExample))
        #expect(config.features == ClientFeatures(
            healthSync: true, backgroundRefresh: true, notificationActions: true, verboseLogging: false
        ))
        for flag in FeatureFlag.allCases {
            #expect(config.features.value(for: flag) == flag.defaultValue)  // the same defaults
        }
        #expect(config.webApp)
        #expect(config.conditions.weather == ConditionsSource(configured: true, enabled: true, daysBack: 3))
        #expect(config.conditions.airQuality == ConditionsSource(configured: true, enabled: false, daysBack: 365))
        #expect(!config.conditions.airQuality.on)
        #expect(config.conditions.openMeteo.daysBack == 730)
        #expect(ConditionsChoice.allCases.map { $0.source(in: config.conditions).daysBack } == [3, 365, 730])
    }

    @Test func ignoresWhatItDoesntKnow() throws {
        let json = #"{"features": {"health_sync": false, "dark_mode": true}, "web_app": true, "theme": {"accent": "red"}, "#
            + Self.conditions + "}"
        let config = try JSONDecoder().decode(ClientConfig.self, from: Data(json.utf8))
        #expect(config.features == ClientFeatures(healthSync: false))
        let empty = try JSONDecoder().decode(ClientConfig.self, from: Data((#"{"web_app": false, "# + Self.conditions + "}").utf8))
        #expect(empty.features == ClientFeatures())
        #expect(!empty.conditions.airQuality.configured)
    }

    @Test func aDeviceSaysThePayloadVersionItReads() throws {
        let login = try encoded(DeviceInfo(name: "Phone", appVersion: "1", pushSandbox: false))
        #expect(login["push_payload_version"] as? Int == PushPayload.supportedVersion)
        #expect(PushPayload.supportedVersion == 2)

        let update = try encoded(DeviceUpdate(pushToken: "ab", pushPayloadVersion: 2))
        #expect(update["push_payload_version"] as? Int == 2)
        let unchanged = try encoded(DeviceUpdate(name: "Phone"))
        #expect(unchanged["push_payload_version"] == nil)  // left out: the server keeps it
    }
}

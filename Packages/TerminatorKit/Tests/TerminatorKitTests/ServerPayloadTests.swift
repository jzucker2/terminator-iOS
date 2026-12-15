import Foundation
import Testing

@testable import TerminatorKit

/// The server's own example notifications, read as the app reads them. The run's two are copied
/// as they are from the server's docs (`docs/push-notifications.md`, "The payload"); the test
/// notification from its code (`app/services/push.py`, `hello_payload`), since the docs don't
/// print one. When the server changes its examples, copy the new ones here: a test failing
/// then means the app no longer reads what the server sends.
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
            "missing": ["shoes", "name"],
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
            "missing": ["shoes", "name"],
            "rename_on_strava": true,
            "rename": true
          }
        }
        """

    static let test = """
        {
          "aps": {
            "alert": {"title": "Notifications work", "body": "This phone gets them."},
            "category": "terminator.test",
            "sound": "default"
          },
          "terminator": {"v": 2, "event": "test"}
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
        #expect(payload.missing == ["shoes", "name"])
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
}

import Foundation
import Testing
@testable import TerminatorKit

@Suite("Health kinds, uploads, push payloads and formatting")
struct HealthAndFormattingTests {
    @Test func kindsMatchTheirHealthKitTypes() {
        #expect(HealthMeasurementKind.forHealthKit("HKQuantityTypeIdentifierBodyMass") == .weight)
        #expect(HealthMeasurementKind.forHealthKit("HKQuantityTypeIdentifierBodyFatPercentage") == .bodyFat)
        #expect(HealthMeasurementKind.forHealthKit("nope") == nil)
        #expect(DailyTotalKind.runningSteps.healthKitIdentifier == nil)
    }

    @Test func convertsToAndFromStoredUnits() {
        #expect(abs(HealthMeasurementKind.weight.toStoredUnit(value: 165, from: "lb") - 74.8427) < 0.001)
        #expect(HealthMeasurementKind.bodyFat.toStoredUnit(value: 18, from: "%") == 0.18)
        #expect(abs(HealthMeasurementKind.waist.fromStoredUnit(value: 0.8128, to: "in") - 32) < 0.001)
    }

    @Test func formatsInTheUsersUnits() {
        #expect(HealthMeasurementKind.weight.formatted(storedValue: 74.8, system: .metric) == "74.8 kg")
        #expect(HealthMeasurementKind.weight.formatted(storedValue: 74.8427, system: .imperial) == "165 lb")
        #expect(HealthMeasurementKind.bmi.formatted(storedValue: 22.4, system: .imperial) == "22.4")
    }

    @Test func splitsLargeUploads() {
        let day = DayKey(rawValue: "2026-12-11")!
        let sample = HealthSampleUpload(id: nil, type: "weight", value: 1, unit: nil, date: .now, sourceName: nil)
        let upload = HealthUpload(
            samples: Array(repeating: sample, count: 2500),
            deleted: Array(repeating: "x", count: 10),
            daily: [DailyTotalUpload(type: "steps", date: day, value: 1, unit: nil)]
        )
        let batches = HealthUploadBatcher.batches(upload)
        #expect(batches.map(\.samples.count) == [1000, 1000, 500])
        #expect(batches.map(\.deleted.count) == [10, 0, 0])
        #expect(batches.map(\.daily.count) == [1, 0, 0])
        #expect(HealthUploadBatcher.batches(HealthUpload()).isEmpty)
    }

    @Test func readsARunsShoesPayload() throws {
        let userInfo: [AnyHashable: Any] = [
            "aps": ["category": "terminator.run.shoes"],
            "terminator": [
                "v": 2, "event": "activity.created", "activity_id": "6f0c1d2e-8a4b-4c3d-9e5f-1a2b3c4d5e6f",
                "sport_type": "Run", "missing": ["shoes", "name"], "rename_on_strava": true,
                "shoes": [["id": "g1", "name": "Daily trainers", "current": true]], "future_key": 3
            ]
        ]
        let payload = try #require(PushPayload.from(userInfo: userInfo))
        #expect(payload.activityID?.uuidString.lowercased() == "6f0c1d2e-8a4b-4c3d-9e5f-1a2b3c4d5e6f")
        #expect(payload.shoes.first?.name == "Daily trainers")
        #expect(payload.missing == ["shoes", "name"])  // all that's missing, not only the shoes
        #expect(!payload.rename)  // the name comes in the run's other notification
        #expect(payload.choices.map(\.identifier) == ["shoes:g1"])
    }

    @Test func readsOnlyVersion2Payloads() {
        #expect(PushPayload.from(userInfo: ["terminator": ["v": 1]]) == nil)  // before the run's split
        #expect(PushPayload.from(userInfo: ["terminator": ["v": 3]]) == nil)
        #expect(PushPayload.from(userInfo: ["terminator": ["v": 2]]) != nil)
        #expect(PushPayload.from(userInfo: [:]) == nil)
    }

    @Test func namesAnActivitysDeliveredNotificationsAsTheServerDoes() throws {
        let id = try #require(UUID(uuidString: "6F0C1D2E-8A4B-4C3D-9E5F-1A2B3C4D5E6F"))
        #expect(DeliveredNotification.shoes(id) == ["6f0c1d2e-8a4b-4c3d-9e5f-1a2b3c4d5e6f:shoes"])
        #expect(DeliveredNotification.naming(id) == [
            "6f0c1d2e-8a4b-4c3d-9e5f-1a2b3c4d5e6f:rename", "6f0c1d2e-8a4b-4c3d-9e5f-1a2b3c4d5e6f"
        ])
    }

    @Test func formatsPushTokensAsHex() {
        #expect(PushToken.hex(Data([0x00, 0xAB, 0x10])) == "00ab10")
    }

    @Test func formatsDurationsAndPace() {
        #expect(DisplayFormat.duration(seconds: 2530) == "42:10")
        #expect(DisplayFormat.duration(seconds: 3723) == "1:02:03")
        #expect(DisplayFormat.pace(meters: 10000, seconds: 3000, system: .metric) == "5:00 /km")
        #expect(DisplayFormat.pace(metersPerSecond: 1000.0 / 300, system: .metric) == "5:00 /km")
        #expect(DisplayFormat.pace(metersPerSecond: 0, system: .metric) == nil)
        #expect(DisplayFormat.temperature(celsius: 14.5, system: .metric) == "15 °C")
        #expect(DisplayFormat.temperature(celsius: 15, system: .imperial) == "59 °F")
        #expect(DisplayFormat.pace(meters: 0, seconds: 100, system: .metric) == nil)
        #expect(DisplayFormat.elevation(meters: 100, system: .imperial) == "328 ft")
    }
}

@Suite("Servers and feature switches")
struct AppSettingsTests {
    @Test("Addresses as typed", arguments: [
        ("localhost:8847", "https://localhost:8847"),
        ("http://192.168.1.20:8847/", "http://192.168.1.20:8847"),
        ("https://terminator.example.com/api/v1", "https://terminator.example.com"),
        ("https://example.com/terminator/", "https://example.com/terminator")
    ])
    func normalizesServerAddresses(typed: String, expected: String) {
        #expect(ServerPreset.normalizedURL(typed)?.absoluteString == expected)
    }

    @Test func refusesNonHTTPAddresses() {
        #expect(ServerPreset.normalizedURL("ftp://example.com") == nil)
        #expect(ServerPreset.normalizedURL("   ") == nil)
    }

    @Test func flagsDefaultUntilSet() throws {
        let defaults = try #require(UserDefaults(suiteName: "flags-\(UUID().uuidString)"))
        #expect(FeatureFlag.healthSync.isEnabled(in: defaults))
        #expect(!FeatureFlag.verboseLogging.isEnabled(in: defaults))
        FeatureFlag.healthSync.set(false, in: defaults)
        #expect(!FeatureFlag.healthSync.isEnabled(in: defaults))
    }

    @Test func thePhonesSwitchWinsOverTheServersWhichWinsOverTheDefault() throws {
        let defaults = try #require(UserDefaults(suiteName: "flags-\(UUID().uuidString)"))
        let flag = FeatureFlag.healthSync
        #expect(flag.source(in: defaults) == .appDefault)

        FeatureFlag.applyServer(ClientFeatures(healthSync: false, verboseLogging: true), in: defaults)
        #expect(!flag.isEnabled(in: defaults))
        #expect(flag.source(in: defaults) == .server)
        #expect(FeatureFlag.verboseLogging.isEnabled(in: defaults))
        #expect(FeatureFlag.backgroundRefresh.source(in: defaults) == .appDefault)  // not said

        flag.set(true, in: defaults)
        #expect(flag.isEnabled(in: defaults))
        #expect(flag.source(in: defaults) == .phone)
        #expect(flag.serverValue(in: defaults) == false)

        flag.clearPhoneSetting(in: defaults)
        #expect(!flag.isEnabled(in: defaults))

        // A later answer that leaves a switch out takes the server's old value away.
        FeatureFlag.applyServer(ClientFeatures(verboseLogging: true), in: defaults)
        #expect(flag.source(in: defaults) == .appDefault)

        FeatureFlag.forgetServer(in: defaults)
        #expect(!FeatureFlag.verboseLogging.isEnabled(in: defaults))
    }

    @Test func eachSwitchHasTheServersName() {
        #expect(FeatureFlag.allCases.map(\.serverName) == [
            "health_sync", "background_refresh", "notification_actions", "verbose_logging"
        ])
    }

    // MARK: Notification buttons

    private func payload(_ fields: [String: Any]) throws -> PushPayload {
        try #require(PushPayload.from(userInfo: ["terminator": ["v": 2, "activity_id": UUID().uuidString].merging(fields) { $1 }]))
    }

    @Test func aRunOffersItsShoesThenRenaming() throws {
        let run = try payload([
            "shoes": [["id": "g1", "name": "Daily trainers", "current": true], ["id": "g2", "name": "Race flats", "current": false]],
            "rename": true
        ])
        #expect(run.choices == [
            NotificationChoice(identifier: "shoes:g1", title: "Daily trainers ✓", takesText: false),
            NotificationChoice(identifier: "shoes:g2", title: "Race flats", takesText: false),
            NotificationChoice(identifier: "rename", title: "Rename", takesText: true)
        ])
    }

    @Test func aWorkoutOffersItsPresets() throws {
        let workout = try payload(["presets": ["Leg day", "Upper body"]])
        #expect(workout.choices.map(\.identifier) == ["preset:0", "preset:1"])
        #expect(workout.choices.map(\.title) == ["Leg day", "Upper body"])
        #expect(try payload([:]).choices.isEmpty)
    }

    @Test func readsTheButtonTapped() throws {
        let workout = try payload(["presets": ["Leg day"]])
        #expect(PushAction(identifier: "shoes:g2", text: nil, payload: workout) == .shoes(gearID: "g2"))
        #expect(PushAction(identifier: "preset:0", text: nil, payload: workout) == .preset("Leg day"))
        #expect(PushAction(identifier: "rename", text: "  Hills ", payload: workout) == .rename("Hills"))
        // A preset the payload doesn't have, or the notification itself: just open the activity.
        #expect(PushAction(identifier: "preset:3", text: nil, payload: workout) == .open)
        let tapped = "com.apple.UNNotificationDefaultActionIdentifier"
        #expect(PushAction(identifier: tapped, text: nil, payload: workout) == .open)
    }
}

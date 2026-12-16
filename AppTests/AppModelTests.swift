import Foundation
import SwiftData
import TerminatorKit
import Testing
@testable import Terminator

/// The app model against the fake server: the flows the screens drive.
@MainActor
@Suite("AppModel", .serialized)
struct AppModelTests {
    let server = FakeTerminatorServer()
    let model: AppModel

    init() {
        model = AppModel(configuration: .fake(server: server))
        FeatureFlag.forgetServer()  // the host app's defaults: start each test from the app's own
    }

    private func count<Model: PersistentModel>(_ type: Model.Type) throws -> Int {
        try model.container.mainContext.fetchCount(FetchDescriptor<Model>())
    }

    @Test func startsLoggedOutWithoutALogin() async {
        await model.start()
        #expect(model.phase == .loggedOut)
    }

    @Test func logsInSyncsAndLogsOut() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        #expect(model.phase == .loggedIn)
        #expect(model.serverURL?.absoluteString == "http://localhost:8847")
        #expect(try count(CachedActivity.self) == 4)

        await model.logOut()
        #expect(model.phase == .loggedOut)
        #expect(try count(CachedActivity.self) == 0)
        #expect(server.requests.last == "DELETE devices/current")
    }

    @Test func aBugReportHasTheFactsAndThisLaunchsLogs() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let activity = try #require(server.withState { $0.activities.first })
        server.isOffline = true
        try await model.rename(activity: activity.id, to: "Somewhere private", onStrava: false)
        Log.app.notice("bug report test marker")

        let report = await model.collectBugReport()
        let text = report.text(includingLogs: true)
        #expect(text.contains("- Version: \(AppInfo.version) (\(AppInfo.build))"))
        #expect(text.contains("- Address: http://localhost:8847"))
        #expect(text.contains("- Version: couldn't reach it"))  // the server is offline
        #expect(text.contains("- Changes waiting: 1"))
        #expect(text.contains("- Waiting 1: rename an activity"))
        #expect(!text.contains("Somewhere private"))
        #expect(!text.contains("ada@example.com"))
        #expect(report.logs.contains { $0.message == "bug report test marker" && $0.category == "app" })
    }

    @Test func aBugReportCanBeMadeLoggedOut() async {
        await model.start()
        let text = await model.collectBugReport().text(includingLogs: false)
        #expect(text.contains("- Address: not logged in"))
        #expect(text.contains("- Version: not logged in"))
        #expect(text.contains("- Changes waiting: 0"))
    }

    @Test func aBugReportFromTheLoginScreenHasTheServerTypedThere() async {
        await model.start()
        let login = LoginAttempt(server: "localhost:8847", error: "Incorrect email or password.")
        let text = await model.collectBugReport(login: login).text(includingLogs: false)
        #expect(text.contains("- Address: https://localhost:8847 (logging in; not logged in yet)"))
        #expect(text.contains("- Version: 0.51.0"))  // asked without a login
        #expect(text.contains("- Login screen says: Incorrect email or password."))
    }

    @Test func aboutShowsTheServersVersion() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        #expect(await model.serverVersion() == "0.51.0")
    }

    @Test func aWrongPasswordStaysLoggedOut() async {
        await model.start()
        await #expect(throws: APIError.unauthorized) {
            try await model.logIn(server: "localhost:8847", email: "ada@example.com", password: "nope")
        }
        #expect(model.phase == .loggedOut)
    }

    @Test func refusesAnAddressThatIsntHTTP() async {
        await model.start()
        await #expect(throws: APIError.self) {
            try await model.logIn(server: "ftp://example.com", email: "a", password: "b")
        }
    }

    @Test func resetLocalDataDownloadsItAgain() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await model.resetLocalData()
        #expect(model.phase == .loggedIn)
        #expect(try count(CachedActivity.self) == 4)
    }

    @Test func anExpiredLoginLogsOut() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        server.withState {
            $0.validAccessToken = nil
            $0.validRefreshToken = nil
        }
        await model.refresh()
        // The session-expired stream is handled on its own task: wake when the phase changes.
        while model.phase != .loggedOut {
            await withCheckedContinuation { changed in
                withObservationTracking { _ = model.phase } onChange: { changed.resume() }
            }
        }
        #expect(model.phase == .loggedOut)
        #expect(model.loginMessage != nil)
    }

    @Test func aRenameFromANotificationIsSent() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let activity = try #require(server.withState { $0.activities.first })
        let payload = try #require(PushPayload.from(userInfo: ["terminator": [
            "v": 2, "event": "activity.created", "activity_id": activity.id.uuidString, "rename_on_strava": false
        ]]))
        await model.handleNotification(payload, action: PushCategory.renameAction, text: "Hill repeats")
        #expect(server.withState { $0.activities.first?.localName } == "Hill repeats")
    }

    @Test func aNameTypedIntoANotificationIsTidiedAndABlankOneIgnored() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let activity = try #require(server.withState { $0.activities.first })
        let original = activity.localName
        let payload = try #require(PushPayload.from(userInfo: ["terminator": [
            "v": 2, "event": "activity.created", "activity_id": activity.id.uuidString, "rename_on_strava": false
        ]]))
        for blank in ["", "   ", " \n "] {
            await model.handleNotification(payload, action: PushCategory.renameAction, text: blank)
        }
        #expect(!server.requests.contains { $0.hasSuffix("/rename") })
        #expect(server.withState { $0.activities.first?.localName } == original)

        await model.handleNotification(payload, action: PushCategory.renameAction, text: "Hill repeats   \n")
        #expect(server.withState { $0.activities.first?.localName } == "Hill repeats")
    }

    // MARK: The server's side (its 0.46.0)

    @Test func theDeviceSaysWhichPayloadVersionItReads() async throws {
        let lastToken = PushRegistrar.lastToken
        defer { PushRegistrar.lastToken = lastToken }
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let device = try #require(server.withState { $0.devices.last?.id })
        #expect(server.withState { $0.payloadVersions[device] } == PushPayload.supportedVersion)

        // After an update, the token's PATCH says it again.
        server.withState { $0.payloadVersions[device] = 1 }
        await model.didReceivePushToken(Data([0xAB, 0xCD]))
        #expect(server.withState { $0.payloadVersions[device] } == PushPayload.supportedVersion)
    }

    @Test func theServersSwitchesApplyUntilThePhoneSetsItsOwn() async throws {
        defer {
            FeatureFlag.notificationActions.clearPhoneSetting()
            FeatureFlag.forgetServer()
        }
        server.withState { $0.clientFeatures?.notificationActions = false }
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        #expect(!FeatureFlag.notificationActions.isEnabled())
        #expect(FeatureFlag.notificationActions.source() == .server)

        // Off from the server: a notification's rename is ignored.
        let activity = try #require(server.withState { $0.activities.first })
        let payload = try #require(PushPayload.from(userInfo: ["terminator": [
            "v": 2, "activity_id": activity.id.uuidString, "rename_on_strava": false
        ]]))
        await model.handleNotification(payload, action: PushCategory.renameAction, text: "Hill repeats")
        #expect(!server.requests.contains { $0.hasSuffix("/rename") })

        // The phone's own setting wins, and clearing it goes back to the server's.
        FeatureFlag.notificationActions.set(true)
        #expect(FeatureFlag.notificationActions.isEnabled())
        FeatureFlag.notificationActions.clearPhoneSetting()
        #expect(!FeatureFlag.notificationActions.isEnabled())

        // Logging out forgets the server's: the next one may say otherwise.
        await model.logOut()
        #expect(FeatureFlag.notificationActions.source() == .appDefault)
        #expect(FeatureFlag.notificationActions.isEnabled())
    }

    @Test func theServersSwitchesHoldWhileItCantBeReached() async throws {
        defer { FeatureFlag.forgetServer() }
        server.withState { $0.clientFeatures?.healthSync = false }
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        #expect(!FeatureFlag.healthSync.isEnabled())

        server.withState { $0.clientFeatures?.healthSync = true }
        server.isOffline = true
        await model.refresh()
        #expect(!FeatureFlag.healthSync.isEnabled())  // what it said last

        server.isOffline = false
        await model.refresh()
        #expect(FeatureFlag.healthSync.isEnabled())
    }

    @Test func anAnswerArrivingAfterLoggingOutIsDropped() async throws {
        defer { FeatureFlag.forgetServer() }
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        server.withState { $0.clientFeatures?.healthSync = false }
        server.gate.hold("GET client-config")
        let refreshing = Task { await model.refresh() }
        await server.gate.arrival(of: "GET client-config")  // the answer is on its way
        await model.logOut()
        server.gate.release("GET client-config")
        await refreshing.value

        #expect(model.phase == .loggedOut)
        #expect(FeatureFlag.healthSync.source() == .appDefault)  // not brought back
    }

    @Test func theNotificationButtonsFollowTheSwitchWhenItChanges() {
        defer {
            FeatureFlag.forgetServer()
            PushRegistrar.registerCategories()
        }
        PushRegistrar.registerCategories()
        #expect(PushRegistrar.registeredWithActions == true)

        FeatureFlag.applyServer(ClientFeatures(notificationActions: false))
        PushRegistrar.registerCategoriesIfChanged()
        #expect(PushRegistrar.registeredWithActions == false)

        // Logging out forgets the server's: the buttons come back, though the switch did not
        // change during any one load.
        FeatureFlag.forgetServer()
        PushRegistrar.registerCategoriesIfChanged()
        #expect(PushRegistrar.registeredWithActions == true)
    }

    @Test func theUsersPresetsAreReadForTheRenameSheetAndForgottenAtLogOut() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        #expect(model.namePresets?.forSport("Workout") == ["Leg day", "Upper body", "Full body"])
        #expect(model.namePresets?.find("upper  BODY") == "Upper body")

        await model.logOut()
        #expect(model.namePresets == nil)
    }

    @Test func aRenameToAPresetClearsWhatHomeAsksFor() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let leg = try #require(server.withState { $0.activities.first { $0.name == "Leg Day" } })
        // Renamed away from its preset, the workout needs one again, as the server says.
        try await model.rename(activity: leg.id, to: "Squats", onStrava: false)
        await model.refresh()
        let cached = { try self.model.container.mainContext.fetch(FetchDescriptor<CachedActivity>()).first { $0.remoteID == leg.id } }
        #expect(try cached()?.missing == [.preset])

        try await model.rename(activity: leg.id, to: "Upper body", onStrava: false, preset: true)
        #expect(try cached()?.missing.isEmpty == true)  // at once
        await model.refresh()
        #expect(try cached()?.missing.isEmpty == true)  // and as the server says
        #expect(try cached()?.presetName == "Upper body")
    }

    @Test func aServerWithoutSwitchesLeavesTheAppsDefaults() async throws {
        defer { FeatureFlag.forgetServer() }
        FeatureFlag.applyServer(ClientFeatures(healthSync: false))  // left over, as from a crash
        server.withState { $0.clientFeatures = nil }  // a server from before 0.46.0: 404
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        #expect(FeatureFlag.healthSync.source() == .appDefault)
        #expect(FeatureFlag.healthSync.isEnabled())
    }

    @Test func shoesPickedFromANotificationAreSent() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let activity = try #require(server.withState { $0.activities.first })
        let payload = try #require(PushPayload.from(userInfo: ["terminator": [
            "v": 2, "activity_id": activity.id.uuidString,
            "shoes": [["id": "g1001", "name": "Daily trainers", "current": true], ["id": "g1002", "name": "Race flats", "current": false]]
        ]]))
        await model.handleNotification(payload, action: "shoes:g1002", text: nil)
        #expect(server.withState { $0.activities.first?.gearID } == "g1002")
    }

    @Test func aPresetPickedFromANotificationRenamesWithIt() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let activity = try #require(server.withState { $0.activities.first })
        let payload = try #require(PushPayload.from(userInfo: ["terminator": [
            "v": 2, "activity_id": activity.id.uuidString, "rename_on_strava": false, "presets": ["Leg day", "Upper body"]
        ]]))
        await model.handleNotification(payload, action: "preset:1", text: nil)
        let renamed = try #require(server.withState { $0.activities.first })
        #expect(renamed.localName == "Upper body")
        #expect(renamed.presetName == "Upper body")
    }

    // MARK: Logging in with a QR code

    private static let pairLink = URL(string:
        "terminator://pair?v=1&server=http%3A%2F%2Flocalhost%3A8847&code=K7Q2-M9XD-4TPA")!

    @Test func theServersQRCodeLogsIn() async throws {
        await model.start()
        await model.open(Self.pairLink)
        #expect(model.phase == .loggedIn)
        #expect(model.serverURL?.absoluteString == "http://localhost:8847")
        #expect(server.requests.contains("POST auth/device-pair"))
    }

    @Test func aQRCodeOpenedWhileLoggedInChangesNothing() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await model.open(Self.pairLink)
        #expect(model.notice != nil)
        #expect(!server.requests.contains("POST auth/device-pair"))
        #expect(server.withState { $0.pairingCodes.count } == 1)  // still unused
    }

    @Test func aUsedCodeOrANewerLinkSaysWhatToDo() async throws {
        await model.start()
        server.withState { $0.pairingCodes = [] }  // used already
        await model.open(Self.pairLink)
        #expect(model.phase == .loggedOut)
        #expect(model.loginMessage?.contains("Show a new one") == true)

        await model.open(URL(string: "terminator://pair?v=2&server=http%3A%2F%2Flocalhost%3A8847&code=K7Q2-M9XD-4TPA")!)
        #expect(model.loginMessage?.contains("Update the app") == true)
    }

    @Test func aBrokenLinkOpenedWhileLoggedInSaysSo() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        await model.open(URL(string: "terminator://pair?v=1&server=http%3A%2F%2Flocalhost%3A8847&code=nope")!)
        #expect(model.notice?.contains("12 letters and digits") == true)
    }

    @Test func loggingOutDuringTheFirstPullLeavesALoginThatWorks() async throws {
        await model.start()
        server.withState { $0.responseDelay = .milliseconds(100) }  // the first pull takes a while
        let first = Task {
            try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        }
        while model.phase != .loggedIn {  // wake when the phase changes; no sleeps
            await withCheckedContinuation { changed in
                withObservationTracking { _ = model.phase } onChange: { changed.resume() }
            }
        }
        #expect(!model.isLoggingIn)  // the first pull is still running, without the login's lock

        await model.logOut()
        try await model.logIn(pairing: PairingLink(server: "http://localhost:8847", code: FakeTerminatorServer.samplePairingCode))
        #expect(model.phase == .loggedIn)
        try await first.value
    }

    private static func succeeds(_ body: @MainActor () async throws -> Void) async -> Bool {
        do {
            try await body()
            return true
        } catch {
            return false
        }
    }

    @Test func onlyOneLoginRunsAtATime() async throws {
        await model.start()
        server.withState { $0.responseDelay = .milliseconds(200) }  // so the two overlap
        let pairing = try PairingLink(server: "http://localhost:8847", code: FakeTerminatorServer.samplePairingCode)
        async let byLink = Self.succeeds { try await model.logIn(pairing: pairing) }
        async let byPassword = Self.succeeds {
            try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        }
        let results = await [byLink, byPassword]
        #expect(results.filter(\.self).count == 1)  // the other was refused
        #expect(server.withState { $0.devices.count } == 1)
        #expect(model.phase == .loggedIn)

        await #expect(throws: APIError.self) {  // and none once logged in
            try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        }
    }

    @Test func settingsOpensOnTheProfileTabAndClosesAtLogOut() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let stack = model.profileStackID
        model.openSettings()
        #expect(model.selectedTab == .profile && model.showsSettings)
        #expect(model.profileStackID != stack)  // from Profile's root, over whatever was pushed
        await model.logOut()
        #expect(model.selectedTab == .home && !model.showsSettings)
    }

    @Test func aCheckInMadeHereReachesTheServer() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let calf = try #require(try model.container.mainContext.fetch(FetchDescriptor<CachedInjury>()).first { $0.isCurrent })
        try await model.checkIn(calf.localID, CheckInFields(checkedOn: DayKey(date: .now), pain: 2, feeling: .better))
        await model.refresh()
        let onServer = server.withState { $0.injuries.first { $0.name == "Sore calf" }?.checkIns ?? [] }
        #expect(onServer.map(\.pain) == [2, 3])
    }

    @Test func tappingANotificationOpensTheActivity() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        let id = UUID()
        let payload = try #require(PushPayload.from(userInfo: ["terminator": ["v": 2, "activity_id": id.uuidString]]))
        model.selectedTab = .profile
        await model.handleNotification(payload, action: "com.apple.UNNotificationDefaultActionIdentifier", text: nil)
        #expect(model.selectedTab == .activities)
        #expect(model.selectedActivityID == id)
    }

    // MARK: Review fixes

    /// A login already saved, as on a launch after logging in before.
    private static func savedLogin(on server: FakeTerminatorServer) async throws -> Credentials {
        let client = APIClient(transport: server, credentials: InMemoryCredentialStore())
        return try await client.logIn(
            server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
            device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        )
    }

    @Test func aNotificationActionDuringLaunchWaitsForIt() async throws {
        let server = FakeTerminatorServer()
        let login = try await Self.savedLogin(on: server)
        let model = AppModel(configuration: .fake(server: server, credentials: login))
        let activity = try #require(server.withState { $0.activities.first })
        let payload = try #require(PushPayload.from(userInfo: ["terminator": [
            "v": 2, "activity_id": activity.id.uuidString, "rename_on_strava": false
        ]]))

        // As in a cold launch: didFinishLaunching starts the model, and the action arrives at once.
        let launching = Task { await model.start() }
        await model.handleNotification(payload, action: PushCategory.renameAction, text: "Hill repeats")
        await launching.value

        #expect(model.phase == .loggedIn)
        #expect(server.withState { $0.activities.first?.localName } == "Hill repeats")
    }

    @Test func loggingOutDuringAPullLeavesNothingBehind() async throws {
        await model.start()
        try await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
        try await model.engine?.store.wipe()
        server.gate.hold("GET ")
        let refreshing = Task { await model.refresh() }
        await server.gate.arrival(of: "GET ")  // the pull is under way
        await model.logOut()
        server.gate.release("GET ")
        // Every write of a sync is done when its call returns: the engine runs it as one task it
        // tracks, its fetches as that task's children. So nothing can land after this.
        await refreshing.value
        #expect(model.phase == .loggedOut)
        #expect(try count(CachedActivity.self) == 0)
        #expect(try count(CachedProfile.self) == 0)
    }
}

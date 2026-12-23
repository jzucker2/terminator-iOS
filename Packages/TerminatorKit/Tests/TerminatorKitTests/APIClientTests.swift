import Foundation
import Testing
@testable import TerminatorKit

@Suite("APIClient: logging in, refreshing, logging out")
struct APIClientTests {
    let server = FakeTerminatorServer()
    let credentials = InMemoryCredentialStore()
    let serverURL = URL(string: "http://localhost:8847")!

    var client: APIClient { APIClient(transport: server, credentials: credentials) }
    var device: DeviceInfo { DeviceInfo(name: "Test iPhone", appVersion: "1.0", pushSandbox: true) }

    @Test func logsInAsADeviceAndKeepsTheLogin() async throws {
        let login = try await client.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        #expect(login.deviceID != nil)
        #expect(credentials.load() == login)
        #expect(server.requests == ["POST auth/device-login"])
    }

    @Test func aLoginSentAgainGetsTheSameDeviceBack() async throws {
        var install = device
        install.clientID = "6F1C2B9E-0A4D-4E7B-8C3F-5D2A9B1E7C40"
        let first = try await client.logIn(server: serverURL, email: "ada@example.com", password: "password", device: install)
        // As if the first answer was lost, and the app logged in again (pairing goes the same way).
        let again = try await client.logIn(server: serverURL, email: "ada@example.com", password: "password", device: install)
        #expect(again.deviceID == first.deviceID)
        #expect(server.withState { $0.devices.count } == 1)
        let body = try #require(String(data: JSONCoding.makeEncoder().encode(install), encoding: .utf8))
        #expect(body.contains(#""client_id":"6F1C2B9E-0A4D-4E7B-8C3F-5D2A9B1E7C40""#))
    }

    @Test func aSampleSaysWhichSportAndIsRefusedWithoutOne() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        let body = API.testPush(sample: .run).body.flatMap { String(data: $0, encoding: .utf8) }
        #expect(body == #"{"kind":"run"}"#)
        #expect(API.testPush().body == nil)  // the plain test: no body
        _ = try await api.send(API.testPush(sample: .yoga))
        #expect(server.withState { $0.samplesSent } == ["yoga"])
        server.withState { $0.activities.removeAll { $0.sportType == "Yoga" } }
        await #expect(throws: APIError.http(status: 404, detail: "No yoga to send a sample of.")) {
            try await api.send(API.testPush(sample: .yoga))
        }
    }

    @Test func onlyRunsWorkoutsAndYogaGetNotificationsSentAgain() {
        #expect(SampleKind.forSport("TrailRun") == .run)
        #expect(SampleKind.forSport("WeightTraining") == .workout)
        #expect(SampleKind.forSport("Yoga") == .yoga)
        #expect(SampleKind.forSport("Ride") == nil)
        #expect(SampleKind.forSport(nil) == nil)
    }

    /// The server's 0.68.0: an activity's full details now, or as a background job, which a
    /// second request answers with the one still waiting.
    @Test func anActivitysFullDetailsAreFetchedOrQueued() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        let run = try #require(server.withState { $0.activities.first })
        #expect(run.detailsFetchedAt == nil)
        #expect(API.fetchDetails(run.id).path == "activities/\(run.id.uuidString.lowercased())/fetch-details")
        let listed = try #require(try await api.send(API.activities(limit: 50)).items.first { $0.id == run.id })
        #expect(!listed.missing.isEmpty)
        let fetched = try await api.send(API.fetchDetails(run.id))
        #expect(fetched.id == run.id)
        #expect(fetched.detailsFetchedAt != nil)
        #expect(fetched.missing == listed.missing)  // answered as the server's other routes answer it

        server.withState { $0.stravaRateLimited = true }
        await #expect(throws: APIError.http(status: 429, detail: "Strava's rate limit is used up; try again later")) {
            try await api.send(API.fetchDetails(run.id))
        }
        #expect(try await api.send(API.queueDetails(run.id)).alreadyQueued == false)
        #expect(try await api.send(API.queueDetails(run.id)).alreadyQueued == true)  // sent again: one job
        #expect(server.withState { $0.detailsJobs } == [run.id])
        server.withState { $0.detailsBooked = true }
        await #expect(throws: APIError.http(
            status: 429, detail: "Background full details are booked for the next two days; try again later"
        )) {
            try await api.send(API.queueDetails(run.id))
        }
        await #expect(throws: APIError.http(status: 404, detail: "Activity not found")) {
            try await api.send(API.fetchDetails(UUID()))
        }
    }

    @Test func aFullStravaSyncIsQueuedOnceAndFollowedToTheEnd() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        #expect(API.syncStrava(full: true).query == [URLQueryItem(name: "full", value: "true")])
        // The server's 0.71.0: its admins' only, and `GET /users/me` says who they are.
        #expect(try await api.send(API.me()).isSuperuser == false)
        await #expect(throws: APIError.http(status: 403, detail: "Requires a superuser")) {
            try await api.send(API.syncStrava(full: true))
        }
        #expect(server.withState { $0.stravaSyncs }.isEmpty)
        server.withState { $0.user.isSuperuser = true }
        #expect(try await api.send(API.me()).isSuperuser)
        let job = try await api.send(API.syncStrava(full: true))
        #expect(!job.alreadyQueued)
        // Sent again while it waits: the same job, as the server's `enqueue_once`.
        #expect(job.full == true)
        #expect(try await api.send(API.syncStrava(full: true)) == JobAccepted(
            jobID: job.jobID, status: "queued", alreadyQueued: true, full: true
        ))
        #expect(server.withState { $0.stravaSyncs } == [FakeStravaSync(jobID: job.jobID, full: true)])

        var seen: [StravaSyncProgress] = []
        repeat {
            seen.append(StravaSyncProgress(status: try await api.send(API.job(job.jobID)).status))
        } while !(seen.last?.isOver ?? true)
        #expect(seen == [.waiting, .running, .finished])
        await #expect(throws: APIError.http(status: 404, detail: "Job not found")) {
            try await api.send(API.job("gone"))
        }

        server.withState { $0.stravaLinked = false }
        await #expect(throws: APIError.http(status: 404, detail: "No Strava account linked")) {
            try await api.send(API.syncStrava(full: true))
        }
    }

    /// The server's 0.71.0: each kind's goal, merged on a change, and how much counts as kept.
    @Test func measurementGoalsAreMergedAndKeepLimitsRead() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        #expect(try await api.send(API.me()).measurementGoals == ["weight": "lose"])
        var changed = try await api.send(API.updatePreferences(.measurementGoal(.keep, for: .waist)))
        #expect(changed.measurementGoals == ["weight": "lose", "waist": "keep"])  // weight's stays
        changed = try await api.send(API.updatePreferences(.measurementGoal(nil, for: .weight)))
        #expect(changed.measurementGoals == ["waist": "keep"])
        let kinds = try await api.send(API.measurementKinds())
        #expect(MeasurementKeepLimits(kinds: kinds)[.weight] == 0.5)
        #expect(MeasurementKeepLimits(kinds: kinds).byKind.count == HealthMeasurementKind.allCases.count)
    }

    @Test func anActivitysNotificationsAreSentAgainOrRefusedInTheServersWords() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        let (run, legDay) = server.withState { state in
            (state.activities.first { $0.sportType == "Run" }!.id, state.activities.first { $0.sportType == "WeightTraining" }!.id)
        }
        #expect(API.notifyAgain(run).path == "activities/\(run.uuidString.lowercased())/notify")

        await #expect(throws: APIError.http(status: 409, detail: "None of your phones can get notifications.")) {
            try await api.send(API.notifyAgain(run))
        }
        server.withState { $0.devices[0].hasPushToken = true }
        #expect(try await api.send(API.notifyAgain(run)).alreadyQueued == false)
        // Asked again while it waits: the same job, nothing sent twice.
        #expect(try await api.send(API.notifyAgain(run)).alreadyQueued == true)
        #expect(server.withState { $0.notifiedAgain } == [run])

        await #expect(throws: APIError.http(status: 409, detail: "Nothing to offer: you have no name presets for its sport type.")) {
            try await api.send(API.notifyAgain(legDay))
        }
        let ride = ActivityDTO.sample(name: "Commute", sport: "Ride", start: .now, meters: 5000, seconds: 900)
        server.withState { $0.activities.append(ride) }
        await #expect(throws: APIError.http(status: 422, detail: "Its sport type gets no notifications.")) {
            try await api.send(API.notifyAgain(ride.id))
        }
        await #expect(throws: APIError.http(status: 404, detail: "Activity not found")) {
            try await api.send(API.notifyAgain(UUID()))
        }
        server.withState { $0.sendsNotifications = false }
        await #expect(throws: APIError.http(status: 503, detail: "This server isn't sending notifications.")) {
            try await api.send(API.notifyAgain(run))
        }
    }

    @Test func eachKindOfNotificationHasItsSwitchAndLastTime() async throws {
        let json = """
        {"id": "7c9e6679-7425-40de-944b-e07fc1f90ae7", "email": "ada@example.com", "full_name": null, "units": "metric",
         "week_start": "monday", "time_format": "24h", "notify_new_activities": true, "notify_always": false,
         "daily_step_goal": null, "notify_run_shoes": false, "notify_run_rename": true, "notify_workout": true,
         "notify_yoga": true, "run_shoes_notified_at": "2026-12-14T15:42:00.123456Z", "run_rename_notified_at": null,
         "workout_notified_at": null, "yoga_notified_at": null, "stretch_reminders": true, "stretch_window_h": 4,
         "notify_run_always": true, "run_stretch_notified_at": "2026-12-15T08:10:00Z",
         "notify_sync_done": true, "sync_done_notified_at": null, "check_in_reminders": true,
         "check_in_reminder_hour": 7, "check_in_notified_at": "2026-12-16T07:00:05Z",
         "is_superuser": false, "measurement_goals": {"weight": "lose"},
         "look_up_weather": true, "look_up_air_quality": false, "look_up_open_meteo": true}
        """
        let user = try JSONCoding.makeDecoder().decode(UserDTO.self, from: Data(json.utf8))
        // The server's 0.84.0's weather and air quality switches.
        #expect(user.lookUpWeather && !user.lookUpAirQuality && user.lookUpOpenMeteo)
        let kinds = user.notificationKinds
        #expect(kinds.map(\.kind) == NotificationKind.allCases)
        #expect(kinds.map(\.isOn) == [false, true, true, true])
        #expect(kinds[0].lastSent == ServerDate.parse("2026-12-14T15:42:00.123456Z"))
        #expect(kinds[1].lastSent == nil)  // never sent
        #expect(user.stretch == StretchSettings(isOn: true, windowHours: 4, lastSent: ServerDate.parse("2026-12-15T08:10:00Z")))
        #expect(user.notifyRunAlways)  // the server's 0.61.0
        // The server's 0.68.0's two kinds.
        #expect(user.notifySyncDone)
        #expect(user.syncDoneNotifiedAt == nil)
        #expect(user.checkInReminders)
        #expect(user.checkInReminderHour == 7)
        #expect(user.checkInNotifiedAt == ServerDate.parse("2026-12-16T07:00:05Z"))

        // Turning one off sends only it.
        let body = try JSONCoding.makeEncoder().encode(PreferencesUpdate.notifications(.workout, on: false))
        #expect(String(data: body, encoding: .utf8) == #"{"notify_workout":false}"#)
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        let changed = try await api.send(API.updatePreferences(.notifications(.runShoes, on: false)))
        #expect(changed.notificationKinds.first { $0.kind == .runShoes }?.isOn == false)
        #expect(changed.notificationKinds.first { $0.kind == .runRename }?.isOn == true)  // the rest stay

        // For every run, not only when something's missing.
        let everyRun = try JSONCoding.makeEncoder().encode(PreferencesUpdate.everyRun(true))
        #expect(String(data: everyRun, encoding: .utf8) == #"{"notify_run_always":true}"#)
        #expect(try await api.send(API.updatePreferences(.everyRun(true))).notifyRunAlways)
    }

    @Test func thePostRunStretchIsTurnedOffAndItsWindowChanged() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        #expect(try await api.send(API.me()).stretch == StretchSettings(isOn: true, windowHours: 3, lastSent: nil))
        let body = try JSONCoding.makeEncoder().encode(PreferencesUpdate.stretchWindow(hours: 5))
        #expect(String(data: body, encoding: .utf8) == #"{"stretch_window_h":5}"#)
        #expect(try await api.send(API.updatePreferences(.stretchWindow(hours: 5))).stretch.windowHours == 5)
        let off = try await api.send(API.updatePreferences(.stretch(on: false))).stretch
        #expect(off == StretchSettings(isOn: false, windowHours: 5, lastSent: nil))  // the window stays
        await #expect(throws: APIError.http(status: 422, detail: "Input should be between 1 and 12")) {
            try await api.send(API.updatePreferences(.stretchWindow(hours: 13)))
        }
    }

    /// The server's 0.68.0: the check-in reminder's hour, 0 to 23, refused outside it.
    @Test func theCheckInReminderIsTurnedOnAndItsHourChanged() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        let body = try JSONCoding.makeEncoder().encode(PreferencesUpdate.checkInReminder(hour: 7))
        #expect(String(data: body, encoding: .utf8) == #"{"check_in_reminder_hour":7}"#)
        #expect(try await api.send(API.updatePreferences(.checkInReminders(true))).checkInReminders)
        #expect(try await api.send(API.updatePreferences(.checkInReminder(hour: 0))).checkInReminderHour == 0)
        #expect(try await api.send(API.updatePreferences(.syncDone(true))).notifySyncDone)
        await #expect(throws: APIError.http(status: 422, detail: "Input should be less than or equal to 23")) {
            try await api.send(API.updatePreferences(.checkInReminder(hour: 24)))
        }
        await #expect(throws: APIError.http(status: 422, detail: "Input should be greater than or equal to 0")) {
            try await api.send(API.updatePreferences(.checkInReminder(hour: -1)))
        }
        #expect(try await api.send(API.me()).checkInReminderHour == 0)  // a refused hour changes nothing
    }

    /// The server's 0.69.0: the account's own time zone, `""` back to the server's, an unknown
    /// one refused.
    @Test func theTimeZoneIsSetClearedOrRefused() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        #expect(try await api.send(API.me()).timeZone == nil)  // the server's until picked
        #expect(try await api.send(API.updatePreferences(.timeZone("Asia/Tokyo"))).timeZone == "Asia/Tokyo")
        let clear = try JSONCoding.makeEncoder().encode(PreferencesUpdate.timeZone(nil))
        #expect(String(data: clear, encoding: .utf8) == #"{"time_zone":""}"#)
        #expect(try await api.send(API.updatePreferences(.timeZone(nil))).timeZone == nil)
        await #expect(throws: APIError.http(
            status: 422, detail: "Value error, Unknown time zone: use an IANA name, such as America/New_York"
        )) {
            try await api.send(API.updatePreferences(.timeZone("Mars/Olympus_Mons")))
        }
    }

    /// Laps, splits and best efforts come only from the activity's own endpoints, in `raw`: a
    /// page has none, and before its full details are fetched it has none either.
    @Test func anActivitysOwnEndpointsSendItsDetails() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        let page = try await api.send(API.activities(limit: 50)).items
        #expect(page.allSatisfy { $0.details == nil })
        let fetched = try #require(page.first { $0.detailsFetchedAt != nil })  // fetched by the server on its own
        #expect(fetched.caloriesKcal != nil && fetched.perceivedExertion != nil)  // on every activity

        let one = try await api.send(API.activity(fetched.id))
        let details = try #require(one.details)
        #expect(!details.laps.isEmpty && !details.splitsMetric.isEmpty && !details.bestEfforts.isEmpty)
        #expect(details.splits(in: .imperial) == details.splitsStandard)

        let summary = try #require(page.first { $0.detailsFetchedAt == nil })
        #expect(try await api.send(API.activity(summary.id)).details?.isEmpty == true)
        #expect(try await api.send(API.fetchDetails(summary.id)).details?.laps.isEmpty == false)
        await #expect(throws: APIError.http(status: 404, detail: "Activity not found")) {
            try await api.send(API.activity(UUID()))
        }
    }

    @Test func aSamplesButtonIsADryRunThatChangesNothing() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        let activity = try #require(server.withState { $0.activities.first })
        let json = ServerPayloadTests.runShoes
            .replacingOccurrences(of: ServerPayloadTests.activityID.uuidString.lowercased(), with: activity.id.uuidString.lowercased())
            .replacingOccurrences(of: #""terminator": {"#, with: #""terminator": {"sample": true, "#)
        let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
        let userInfo = try #require(object as? [AnyHashable: Any])
        let payload = try #require(PushPayload.from(userInfo: userInfo))
        #expect(payload.activityID == activity.id)

        // The server answers with what it would be, and the run stays as it was.
        let renamed = await SampleTry.run(.rename("Hill repeats"), activityID: activity.id, payload: payload, api: api)
        #expect(renamed == "The server would rename it to “Hill repeats”. Nothing changed: it was a sample.")
        #expect(server.withState { $0.activities.first { $0.id == activity.id } } == activity)
        #expect(server.withState { $0.dryRuns } == 1)

        // A refusal says the server's detail; shoes that aren't the user's are refused.
        let refused = await SampleTry.run(.shoes(gearID: "g67890"), activityID: activity.id, payload: payload, api: api)
        #expect(refused == "The server would refuse it: That isn't one of your shoes or bikes. Nothing changed: it was a sample.")

        // Offline, it says it couldn't ask.
        server.isOffline = true
        let offline = await SampleTry.run(.rename("Hill repeats"), activityID: activity.id, payload: payload, api: api)
        #expect(offline?.hasPrefix("Couldn't ask the server:") == true)
        #expect(server.withState { $0.activities.first { $0.id == activity.id } } == activity)
    }

    @Test func wrongPasswordIsAnHTTPErrorWithTheServersMessage() async throws {
        await #expect(throws: APIError.unauthorized) {
            try await client.logIn(server: serverURL, email: "ada@example.com", password: "nope", device: device)
        }
        #expect(credentials.load() == nil)
    }

    @Test func readsTheServersVersionOutsideTheAPI() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        let version = try await api.send(API.serverVersion())
        #expect(version.version == "0.92.0")
        #expect(server.requests.last == "GET /version")
        let request = try APIClient.makeRequest(API.serverVersion(), server: serverURL, token: nil)
        #expect(request.url?.absoluteString == "http://localhost:8847/version")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.timeoutInterval == 5)  // About and bug reports don't wait long for it
        #expect(try APIClient.makeRequest(API.me(), server: serverURL, token: nil).timeoutInterval == 30)
    }

    @Test func asksAnyServerForWhatNeedsNoLogin() async throws {
        let api = client  // not logged in
        let version = try await api.send(API.serverVersion(), to: serverURL)
        #expect(version.version == "0.92.0")
        await #expect(throws: APIError.notLoggedIn) {
            try await api.send(API.me(), to: serverURL)  // needs a login: refused, never sent
        }
        #expect(server.requests == ["GET /version"])
    }

    @Test func refreshesAnExpiredAccessTokenOnceAndRetries() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        server.expireAccessToken()

        async let first = api.send(API.me())
        async let second = api.send(API.measurements(limit: 10))
        _ = try await (first, second)

        let refreshes = server.requests.filter { $0 == "POST auth/refresh" }
        #expect(refreshes.count == 1)
        #expect(credentials.load()?.accessToken == server.withState { $0.validAccessToken })
    }

    @Test func aRefreshFinishingAfterLogOutDoesntBringTheLoginBack() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        server.expireAccessToken()
        server.gate.hold("POST auth/refresh")
        let request = Task { try await api.send(API.me()) }
        await server.gate.arrival(of: "POST auth/refresh")  // the refresh is out
        credentials.clear()  // as logging out does, without waiting for the server
        server.gate.release("POST auth/refresh")
        _ = try? await request.value
        #expect(credentials.load() == nil)
    }

    @Test func aRefreshFinishingAfterANewLoginKeepsTheNewOne() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        server.expireAccessToken()
        server.gate.hold("POST auth/refresh")
        let request = Task { try await api.send(API.me()) }
        await server.gate.arrival(of: "POST auth/refresh")  // the refresh is out
        let newer = Credentials(
            serverURL: serverURL, email: "grace@example.com", accessToken: "new-access", refreshToken: "new-refresh", deviceID: nil
        )
        try credentials.save(newer)
        server.gate.release("POST auth/refresh")
        _ = try? await request.value
        #expect(credentials.load() == newer)
    }

    @Test func aRefusedRefreshLogsOutAndSaysSo() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        server.withState {
            $0.validAccessToken = nil
            $0.validRefreshToken = nil
        }
        await #expect(throws: APIError.unauthorized) { try await api.send(API.me()) }
        #expect(credentials.load() == nil)

        var iterator = api.sessionExpired.makeAsyncIterator()
        let expired: Void? = await iterator.next()
        #expect(expired != nil)
    }

    /// A request refused after a log out and a new login belongs to the old login: it fails,
    /// rather than going again with the new login's tokens or ending it (Bugbot on #34).
    @Test func aRequestFromAnEndedLoginLeavesTheNextOneAlone() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        server.gate.hold("GET users/me")
        let old = Task { try await api.send(API.me()) }
        await server.gate.arrival(of: "GET users/me")
        await api.logOut()
        let next = try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        server.gate.release("GET users/me")

        await #expect(throws: APIError.notLoggedIn) { try await old.value }
        #expect(credentials.load() == next)
        #expect(server.requests.filter { $0 == "GET users/me" }.count == 1)
        _ = try await api.send(API.me())  // the new login still works
    }

    @Test func offlineIsReportedAsOfflineAndKeepsTheLogin() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        server.isOffline = true
        await #expect(throws: APIError.offline("The fake server is offline.")) { try await api.send(API.me()) }
        #expect(credentials.load() != nil)
    }

    @Test func logOutRemovesTheDeviceAndForgetsTheLogin() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        await api.logOut()
        #expect(credentials.load() == nil)
        #expect(server.requests.last == "DELETE devices/current")
    }

    @Test func logOutWorksOffline() async throws {
        let api = client
        try await api.logIn(server: serverURL, email: "ada@example.com", password: "password", device: device)
        server.isOffline = true
        await api.logOut()
        #expect(credentials.load() == nil)
    }

    @Test func buildsRequestsUnderTheAPIPrefix() throws {
        let request = try APIClient.makeRequest(
            API.activities(limit: 20, cursor: "eyJ0IjpudWxsfQ"), server: URL(string: "https://example.com/terminator")!, token: "abc"
        )
        #expect(request.url?.absoluteString == "https://example.com/terminator/api/v1/activities?limit=20&cursor=eyJ0IjpudWxsfQ")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer abc")
        #expect(request.httpMethod == "GET")
    }

    @Test("Which errors are worth retrying", arguments: [
        (APIError.offline("x"), true), (.http(status: 503, detail: nil), true), (.http(status: 429, detail: nil), true),
        (.http(status: 422, detail: nil), false), (.http(status: 403, detail: nil), false), (.unauthorized, false)
    ])
    func retryability(error: APIError, retryable: Bool) {
        #expect(error.isRetryable == retryable)
    }
}

@Suite("APIClient: ending logins")
struct APIClientAccountTests {
    @Test func logOutEverywhereEndsTheLogin() async throws {
        let server = FakeTerminatorServer()
        let credentials = InMemoryCredentialStore()
        let api = APIClient(transport: server, credentials: credentials)
        try await api.logIn(
            server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
            device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        )
        try await api.logOutEverywhere()
        #expect(credentials.load() == nil)
        #expect(server.withState { $0.validRefreshToken } == nil)
    }

    @Test func deleteAccountNeedsThePassword() async throws {
        let server = FakeTerminatorServer()
        let credentials = InMemoryCredentialStore()
        let api = APIClient(transport: server, credentials: credentials)
        try await api.logIn(
            server: URL(string: "http://localhost:8847")!, email: "ada@example.com", password: "password",
            device: DeviceInfo(name: "Test", appVersion: "1", pushSandbox: true)
        )
        await #expect(throws: APIError.http(status: 403, detail: "Wrong password")) {
            try await api.deleteAccount(password: "wrong")
        }
        #expect(credentials.load() != nil)
        try await api.deleteAccount(password: "password")
        #expect(credentials.load() == nil)
        #expect(server.withState { $0.activities.isEmpty })
    }
}

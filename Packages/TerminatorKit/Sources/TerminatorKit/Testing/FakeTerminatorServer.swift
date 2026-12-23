import Foundation
import Synchronization

/// A small in-memory stand-in for the terminator server, as an ``HTTPTransport``. Unit tests,
/// SwiftUI previews and UI tests (`-ui-testing`) use it, so none needs a running backend.
/// It implements just the endpoints the app calls, with the server's status codes.
public final class FakeTerminatorServer: HTTPTransport {
    public struct State: Sendable {
        public var password = "password"
        /// Pairing codes shown on the server's Settings › Logins, normalized. Each works once.
        public var pairingCodes: Set<String> = [FakeTerminatorServer.samplePairingCode]
        /// Who may sign up (`GET /auth/signups`).
        public var signups: SignupPolicy = .open
        /// Accounts signed up here, by email: each logs in with its own password.
        public var accounts: [String: String] = [:]
        /// Invite codes from Admin › Invites. Each works once.
        public var inviteCodes: Set<String> = [FakeTerminatorServer.sampleInviteCode]
        public var invites: [String: CreatedInvite] = [:]  // `POST /admin/invites`' by `client_id`
        public var signupsLimited = false  // too many from this address: `POST /auth/register`'s `429`
        public var user: UserDTO
        public var activities: [ActivityDTO]
        public var measurements: [MeasurementDTO]
        public var days: [DayDTO]
        public var devices: [DeviceDTO] = []
        /// `GET /client-config`'s features, as the server's defaults.
        public var clientFeatures = ClientFeatures(
            healthSync: true, backgroundRefresh: true, notificationActions: true, verboseLogging: false
        )
        /// `GET /client-config`'s `web_app`: whether the server has its web app.
        public var webApp = true
        public var conditions = FakeConditions()  // weather and air quality (+Conditions)
        public var exercises = FakeExercises()  // and yoga poses (+Exercises)
        public var workouts = FakeTerminatorServer.sampleWorkouts, afterWorkoutsPage: (@Sendable (inout State) -> Void)?
        /// The notification payload version each device said it reads (`push_payload_version`).
        public var payloadVersions: [UUID: Int] = [:]
        /// The samples asked for (`run`, `workout`, `yoga`), in order.
        public var samplesSent: [String] = []
        /// Activities whose notifications were sent again, in order; `false` answers `503`.
        public var notifiedAgain: [UUID] = []
        /// Full details: Strava's rate limit used up (`fetch-details` answers 429), the
        /// background's booked (`details-job` answers 429), and the jobs queued.
        public var stravaRateLimited = false
        public var detailsBooked = false
        public var detailsJobs: [UUID] = []
        /// Strava: linked (else `POST /strava/sync` answers 404), the syncs asked for, whether a
        /// sync job fails, and every job's state by its id (`GET /jobs/{id}`).
        public var stravaLinked = true
        public var stravaSyncs: [FakeStravaSync] = []
        public var stravaSyncFails = false
        public var jobs: [String: String] = [:]
        public var sendsNotifications = true
        /// Requests sent with `?dry_run=true`, answered as the real ones but changing nothing.
        public var dryRuns = 0
        /// Each install's device, by the `client_id` its login sent.
        public var deviceClientIDs: [String: UUID] = [:]
        public var gear: [GearDTO] = []
        /// Each with all its check-ins (`check_ins`), newest first.
        public var injuries: [InjuryDTO] = []
        /// What `GET /home` answers (the parts the app reads).
        public var home = HomeDTO(strava: nil, rotation: nil)
        /// The `tz` each `GET /home` sent (nil: none), and the zones to answer `422` for as the
        /// server does for one its time zone data lacks (besides names no zone has).
        public var homeTimeZones: [String?] = []
        /// The server's own time zone (its `TIMEZONE`), which `GET /home` answers without `tz`.
        public var serverTimeZone = "UTC"
        /// The workout rotation's rules (`/rotation/rules`). Each `PUT` stored is counted.
        public var routines: [RoutineDTO] = [], trainingSent: [TrainingSent] = [], rotationRules = FakeTerminatorServer.sampleRotationRules
        public var rotationPuts = 0
        /// Bug reports stored, and how many today: a person's, and the app's crash reports apart.
        public var bugReports: [FakeBugReport] = []
        public var bugReportsSentToday = 0, crashReportsSentToday = 0
        public var unknownTimeZones: Set<String> = []
        /// Gear `POST /gear/{id}/refresh` was asked for.
        public var gearRefreshes: [String] = []
        /// The user's name presets by sport type, once changed; nil: the defaults (`namePresetsNow`).
        public var namePresets: [String: [String]]?
        /// The server's "Allow removing gear" setting: without it, `remove_gear` is refused (403).
        public var allowsGearRemoval = false
        public var validAccessToken: String?, validRefreshToken: String?
        public var isOffline = false
        /// Answer every request with this status (for testing server errors).
        public var forcedStatus: Int?
        /// Answer requests starting with one of these (`"POST activities"`) with its status.
        public var failingRoutes: [String: Int] = [:]
        /// Wait this long before answering each request (to slow work down; to act while a request
        /// is under way, hold it with `gate` instead).
        public var responseDelay: Duration?
        /// What `GET /version` answers.
        public var serverVersion = "0.96.0"
        public var tokenCounter = 0
        public var requests: [String] = []
        /// Requests being answered now, and the most there have been at once. One sync sends
        /// one request at a time, so more than one at once means two syncs ran together.
        public var inFlight = 0, maxInFlight = 0
        public var uploads: [HealthUpload] = []
        /// What each cursor `GET /changes` gave stood for, to answer what changed since.
        var changesSnapshots: [String: ChangesSnapshot] = [:], changesCount = 0
        /// The `since` each `GET /changes` sent (nil: none).
        public var changesAsked: [String?] = []
        /// Answer `reset` to every `GET /changes`, as the server does when too much changed.
        public var changesResetsAlways = false
    }

    private let state: Mutex<State>
    /// Holds requests until a test releases them, to act while one is under way.
    public let gate = RequestGate()
    let encoder = JSONCoding.makeEncoder()
    let decoder = JSONCoding.makeDecoder()

    public init(state: State = FakeTerminatorServer.sampleState()) {
        self.state = Mutex(state)
    }

    public func withState<T: Sendable>(_ body: (inout State) -> T) -> T {
        state.withLock { body(&$0) }
    }

    /// Requests seen, as `METHOD path`.
    public var requests: [String] { withState { $0.requests } }

    public var isOffline: Bool {
        get { withState { $0.isOffline } }
        set { withState { $0.isOffline = newValue } }
    }

    /// Makes the current access token stop working, as if it expired.
    public func expireAccessToken() {
        withState { $0.validAccessToken = nil }
    }

    // MARK: HTTPTransport

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url ?? URL(fileURLWithPath: "/")
        let method = request.httpMethod ?? "GET"
        let path = url.path().components(separatedBy: "/\(APIClient.apiPrefix)/").last ?? url.path()
        let token = request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "")
        let delay = withState { state -> Duration? in
            state.inFlight += 1
            state.maxInFlight = max(state.maxInFlight, state.inFlight)
            return state.responseDelay
        }
        defer { withState { $0.inFlight -= 1 } }
        try await gate.pass("\(method) \(path)")
        if let delay {
            try await Task.sleep(for: delay)
        }
        let answer: FakeAnswer = try state.withLock { state in
            if state.isOffline {
                throw APIError.offline("The fake server is offline.")
            }
            state.requests.append("\(method) \(path)")
            if let forced = state.forcedStatus {
                return FakeAnswer(status: forced)
            }
            let line = "\(method) \(path)"
            if let failing = state.failingRoutes.first(where: { line.hasPrefix($0.key) }) {
                return FakeAnswer(status: failing.value)
            }
            // The one route that answers with a header of its own (its next page's `Link`).
            if method == "GET", path.split(separator: "/").joined(separator: "/") == "apple-health/measurements" {
                guard let token, token == state.validAccessToken else {
                    return FakeAnswer(status: 401, body: try encoder.encode(["detail": "Could not validate credentials"]))
                }
                return try routeMeasurements(url: url, state: &state)
            }
            let (status, body) = try route(method: method, path: path, url: url, body: request.httpBody, token: token, state: &state)
            return FakeAnswer(status: status, body: body)
        }
        let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)
        guard let response else { throw APIError.invalidResponse }
        return (answer.body ?? Data(), response)
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length function_parameter_count
    private func route(
        method: String, path: String, url: URL, body: Data?, token: String?, state: inout State
    ) throws -> (Int, Data?) {
        let route = path.split(separator: "/").joined(separator: "/")
        switch (method, route) {
        case ("GET", "version"):
            return (200, try encoder.encode(ServerVersion(version: state.serverVersion)))
        case ("POST", "auth/device-login"):
            let login = try decoder.decode(LoginBody.self, from: body ?? Data())
            guard login.password == (state.accounts[login.email.lowercased()] ?? state.password) else {
                return (401, try encoder.encode(["detail": "Incorrect email or password"]))
            }
            let tokens = issueTokens(&state)
            let device = register(login.device, in: &state)
            return (201, try encoder.encode(DeviceTokens(
                accessToken: tokens.access, refreshToken: tokens.refresh, deviceID: device
            )))
        case ("GET", "auth/signups"):
            return (200, try encoder.encode(SignupsDTO(signups: state.signups)))
        case ("POST", "auth/register"):
            return try routeRegister(body: body, state: &state)
        case ("POST", "auth/device-pair"):
            let pair = try decoder.decode(DevicePairRequest.self, from: body ?? Data())
            guard let code = PairingLink.normalizedCode(pair.code), state.pairingCodes.remove(code) != nil else {
                return (401, try encoder.encode(["detail": "That code is wrong, used or expired"]))
            }
            let tokens = issueTokens(&state)
            let device = register(pair.device, in: &state)
            return (201, try encoder.encode(DeviceTokens(
                accessToken: tokens.access, refreshToken: tokens.refresh, deviceID: device
            )))
        case ("POST", "auth/refresh"):
            let refresh = try decoder.decode([String: String].self, from: body ?? Data())
            guard let sent = refresh["refresh_token"], sent == state.validRefreshToken else {
                return (401, nil)
            }
            let tokens = issueTokens(&state)
            return (200, try encoder.encode(["access_token": tokens.access, "refresh_token": tokens.refresh]))
        default:
            break
        }

        guard let token, token == state.validAccessToken else {
            return (401, try encoder.encode(["detail": "Could not validate credentials"]))
        }

        let parts = route.split(separator: "/").map(String.init)
        let last = parts.last ?? ""
        let dryRun = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .contains { $0.name == "dry_run" && $0.value == "true" } == true
        switch (method, route) {
        case ("POST", "auth/logout-all"):
            state.validAccessToken = nil
            state.validRefreshToken = nil
            state.devices = []
            return (204, nil)
        case ("DELETE", "users/me"):
            let sent = try decoder.decode([String: String].self, from: body ?? Data())
            guard sent["password"] == state.password else {
                return (403, try encoder.encode(["detail": "Wrong password"]))
            }
            state.activities = []
            state.measurements = []
            state.days = []
            state.devices = []
            state.validAccessToken = nil
            state.validRefreshToken = nil
            return (204, nil)
        case ("GET", "users/me"):
            return (200, try encoder.encode(state.user))
        case ("PATCH", "users/me/preferences"):
            return try routePreferences(body: body, state: &state)
        case ("GET", "devices"):
            return (200, try encoder.encode(state.devices))
        case ("GET", "client-config"):
            let config = ClientConfig(features: state.clientFeatures, webApp: state.webApp, conditions: state.conditions.offered)
            return (200, try encoder.encode(config))
        case ("PATCH", "devices/current"):
            guard var device = state.devices.last else { return (409, nil) }
            let update = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any] ?? [:]
            if update.keys.contains("push_token") { device.hasPushToken = update["push_token"] is String }
            if let version = update["push_payload_version"] as? Int { state.payloadVersions[device.id] = version }
            state.devices[state.devices.count - 1] = device
            return (200, try encoder.encode(device))
        case ("DELETE", "devices/current"):
            if !state.devices.isEmpty { state.devices.removeLast() }
            state.validAccessToken = nil
            state.validRefreshToken = nil
            return (204, nil)
        case ("DELETE", _) where parts.count == 2 && parts[0] == "devices":
            let id = last
            state.devices.removeAll { $0.id.uuidString.lowercased() == id }
            return (204, nil)
        case ("POST", "devices/current/test-push") where body != nil:
            // A sample: of the newest activity of its sport, or 404 without one.
            let kind = try decoder.decode([String: String].self, from: body ?? Data())["kind"].flatMap(SampleKind.init)
            guard let kind, state.activities.contains(where: { kind.sportTypes.contains($0.sportType ?? "") }) else {
                return (404, try encoder.encode(["detail": "No \(kind?.rawValue ?? "activity") to send a sample of."]))
            }
            state.samplesSent.append(kind.rawValue)
            return (202, try encoder.encode(JobAccepted(jobID: "test-push", status: "queued", alreadyQueued: false)))
        case ("POST", "devices/current/test-push"):
            return (202, try encoder.encode(JobAccepted(jobID: "test-push", status: "queued", alreadyQueued: false)))
        case ("GET", "activities/totals"):
            return try routeActivityTotals(url: url, state: &state)
        case ("GET", "activities/records"):
            return try routeActivityRecords(url: url, state: state)
        case ("GET", "activities"):
            return try routeActivities(url: url, state: &state)
        case ("POST", _) where parts.count == 3 && parts[0] == "activities" && last == "rename":
            let id = parts[1]
            var rename = try decoder.decode(ActivityRename.self, from: body ?? Data())
            // As the server: tidied (services/names.tidy), and a blank one refused.
            rename.name = ActivityName.tidy(rename.name)
            if rename.name.isEmpty { return (422, try encoder.encode(["detail": "The name is blank"])) }
            guard let index = state.activities.firstIndex(where: { $0.id.uuidString.lowercased() == id }) else {
                return (404, try encoder.encode(["detail": "Activity not found"]))
            }
            if rename.preset, !state.presets.contains(rename.name) {
                return (422, try encoder.encode(["detail": "That isn't one of your name presets."]))
            }
            var activity = state.activities[index]
            activity.presetName = rename.preset ? rename.name : nil
            if rename.strava {
                activity.name = rename.name
                activity.localName = nil
            } else {
                activity.localName = rename.name
            }
            activity.genericName = false
            // A dry run answers as the real one would and stores nothing (the server's 0.51.0).
            if dryRun { state.dryRuns += 1 } else { state.activities[index] = activity }
            return (200, try encoder.encode(Self.served(activity, state: state)))
        case ("PATCH", _) where parts.count == 2 && parts[0] == "activities":
            let id = parts[1]
            guard let index = state.activities.firstIndex(where: { $0.id.uuidString.lowercased() == id }) else {
                return (404, try encoder.encode(["detail": "Activity not found"]))
            }
            let sent = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any] ?? [:]
            if sent.keys.contains("gear_id"), sent["gear_id"] is NSNull || sent["remove_gear"] as? Bool == true {
                return (422, try encoder.encode(["detail": "To remove the gear send remove_gear: true (without gear_id)."]))
            }
            let edit = try decoder.decode(ActivityEdit.self, from: body ?? Data())
            if let problem = Self.problem(with: edit, state: state) {
                return problem.status == 403 ? (403, try encoder.encode(["detail": problem.detail]))
                    : (422, try encoder.encode(["detail": problem.detail]))
            }
            var activity = state.activities[index]
            if let sport = edit.sportType { activity.sportType = sport }
            if let gear = edit.gearID { activity.gearID = gear }
            if edit.removeGear { activity.gearID = nil }
            if let text = edit.description { activity.description = text }
            if let commute = edit.commute { activity.commute = commute }
            if let trainer = edit.trainer { activity.trainer = trainer }
            if dryRun { state.dryRuns += 1 } else { state.activities[index] = activity }
            return (200, try encoder.encode(Self.served(activity, state: state)))
        case ("GET", "gear"):
            return (200, try encoder.encode(state.gear))
        case (_, _) where route.hasPrefix("users/me/name-presets"):
            return try routeNamePresets(method: method, parts: parts, body: body, state: &state)
        case ("GET", "apple-health/kinds"):
            return (200, try encoder.encode(State.measurementKinds))
        case (_, _) where route.hasPrefix("apple-health/measurements"):
            return try routeMeasurement(method: method, parts: parts, body: body, state: &state)
        case ("GET", "apple-health/daily"):
            return try routeDays(url: url, state: &state)
        case ("DELETE", _) where parts.count == 3 && route.hasPrefix("apple-health/daily/"):
            let day = last
            let before = state.days.count
            state.days.removeAll { $0.day.rawValue == day }
            return (state.days.count < before ? 204 : 404, nil)
        case ("POST", "apple-health/samples"):
            let upload = try decoder.decode(HealthUpload.self, from: body ?? Data())
            state.uploads.append(upload)
            let result = HealthUploadResult(
                stored: upload.samples.count, updated: 0, unchanged: 0, deleted: upload.deleted.count, refused: [],
                daily: .init(stored: upload.daily.count, updated: 0, unchanged: 0, refused: [])
            )
            return (200, try encoder.encode(result))
        case ("GET", "changes"):
            return try routeChanges(url: url, state: &state)
        case ("GET", "home"):
            return try routeHome(url: url, state: &state)
        case (_, _) where parts.count == 3 && parts[0] == "activities" && [parts[1], last].contains("conditions"):
            return try routeConditions(method: method, parts: parts, state: &state) ?? (404, nil)
        case ("GET", _) where parts.count == 2 && parts[0] == "activities":
            return try routeActivity(parts[1], state: state)
        case ("POST", _) where parts.count == 3 && parts[0] == "activities" && last == "notify":
            return try routeNotifyAgain(parts[1], state: &state)
        case ("POST", _) where parts.count == 3 && parts[0] == "activities" && ["fetch-details", "details-job"].contains(last):
            return try routeDetails(parts[1], queued: last == "details-job", state: &state)
        case ("GET", _) where parts.count == 3 && parts[0] == "injuries" && last == "course":
            return try routeInjuryCourse(parts[1], url: url, state: &state)
        case ("POST", "strava/sync"):
            return try routeStravaSync(url: url, state: &state)
        case ("GET", _) where parts.count == 2 && parts[0] == "jobs":
            return try routeJob(parts[1], state: &state)
        case ("POST", "admin/invites"):
            return try routeCreateInvite(body: body, state: &state)
        case ("POST", "bug-reports"):
            return try routeBugReport(body: body, state: &state)
        case _ where ["exercises", "workouts", "routines"].contains(parts.first):
            return try routeTraining(method: method, parts: parts, url: url, body: body, state: &state)
        case (_, "rotation/rules"):
            return try routeRotationRules(method: method, body: body, state: &state)
        default:
            if let answer = try routeProfile(method: method, parts: parts, body: body, state: &state) { return answer }
            return (404, try encoder.encode(["detail": "Not Found"]))
        }
    }

    /// Why the server would refuse an edit, with its status, as `check_changes` says it.
    private static func problem(with edit: ActivityEdit, state: State) -> (status: Int, detail: String)? {
        if edit.isEmpty { return (422, "Nothing to change.") }
        if edit.removeGear, !state.allowsGearRemoval {
            return (403, "Removing gear is turned off. Allow it in Settings, under Strava edits, first.")
        }
        if let sport = edit.sportType, !SportType.all.contains(sport) {
            return (422, "That isn't one of Strava's sport types.")
        }
        if let gear = edit.gearID, !state.gear.contains(where: { $0.id == gear }) {
            return (422, "That isn't one of your shoes or bikes.")
        }
        return nil
    }

    /// A login's device, as the server's `devices.register`: one already made with the install's
    /// `client_id` is used again, updated with what was sent; otherwise a new one.
    private func register(_ info: DeviceInfo, in state: inout State) -> UUID {
        var device = DeviceDTO(
            id: UUID(), name: info.name, platform: "ios", appVersion: info.appVersion,
            hasPushToken: info.pushToken != nil, pushSandbox: info.pushSandbox,
            createdAt: .now, lastSeenAt: .now, current: true
        )
        if let clientID = info.clientID, let known = state.deviceClientIDs[clientID],
           let index = state.devices.firstIndex(where: { $0.id == known }) {
            device.id = known
            device.createdAt = state.devices[index].createdAt
            state.devices[index] = device
        } else {
            state.devices.append(device)
            if let clientID = info.clientID { state.deviceClientIDs[clientID] = device.id }
        }
        state.payloadVersions[device.id] = info.pushPayloadVersion
        return device.id
    }

}

// MARK: - Sample data

public extension FakeTerminatorServer {
    /// The code the sample server shows for logging in with a QR code.
    static let samplePairingCode = "K7Q2-M9XD-4TPA"

    static let sampleUserID = UUID(uuidString: "11111111-1111-1111-1111-111111111111") ?? UUID()

    /// A user with a few activities, measurements and days, dated relative to `now`.
    static func sampleState(now: Date = .now) -> State {
        let day: TimeInterval = 86400
        // Today, whatever the time, so it's in this week and today on Home (tests run at midnight too).
        let today = max(Calendar.current.startOfDay(for: now), now - day * 0.2)
        let activities = [
            ActivityDTO.sample(
                name: "Morning Run", sport: "Run", start: today, meters: 8042, seconds: 2580, generic: true
            ),
            ActivityDTO.sample(name: "Leg Day", sport: "WeightTraining", start: now - day * 1.1, meters: 0, seconds: 3600),
            ActivityDTO.sample(name: "Tempo Tuesday", sport: "Run", start: now - day * 2.3, meters: 12070, seconds: 3300),
            ActivityDTO.sample(name: "Evening Yoga", sport: "Yoga", start: now - day * 3.4, meters: 0, seconds: 2700)
        ]
        let measurements = [
            MeasurementDTO(
                id: UUID(), kind: "weight", value: 74.8, unit: "kg", measuredAt: now - day * 0.3,
                source: "health", sourceName: "Withings", sampleID: UUID().uuidString
            ),
            MeasurementDTO(
                id: UUID(), kind: "waist", value: 0.815, unit: "m", measuredAt: now - day * 2,
                source: "manual", sourceName: nil, sampleID: nil
            )
        ]
        let days = (0..<5).map { offset in
            DayDTO(
                day: DayKey(date: now - day * Double(offset)), steps: 9000 + offset * 731,
                runningSteps: offset.isMultiple(of: 2) ? 4100 : 0,
                walkingSteps: offset.isMultiple(of: 2) ? 4900 + offset * 731 : 9000 + offset * 731,
                walkingRunningDistanceMeters: 7200 + Double(offset) * 410, flightsClimbed: 4 + offset,
                activeEnergyKcal: 520 + Double(offset) * 35
            )
        }
        let user = UserDTO(
            id: sampleUserID, email: "ada@example.com", fullName: "Ada", units: "metric", weekStart: "monday",
            timeFormat: "24h", notifyNewActivities: false, notifyAlways: false, notifyRunAlways: false,
            dailyStepGoal: 10000,
            // Every kind on, the stretch's window at its default, a run's shoes sent once; the
            // server's 0.68.0's two off, as it starts them, the reminder at its default hour.
            notifyRunShoes: true, notifyRunRename: true, notifyWorkout: true, notifyYoga: true,
            stretchReminders: true, stretchWindowHours: 3, runShoesNotifiedAt: now - day * 2.3,
            notifySyncDone: false, checkInReminders: false, checkInReminderHour: 19,
            timeZone: nil,  // the server's, until picked
            isSuperuser: false,  // as most users are; a test of the full sync makes her one
            measurementGoals: ["weight": "lose"]
        )
        let gear = [
            GearDTO(
                id: "g1001", kind: "shoe", name: "Daily trainers", isDefault: true, distanceMeters: 412_300, activityCount: 48,
                lastUsedAt: today
            ),
            GearDTO(id: "g1002", kind: "shoe", name: "Race flats", distanceMeters: 86_100, activityCount: 9, lastUsedAt: now - day * 2.3),
            GearDTO(
                id: "b2001", kind: "bike", name: nil, brandName: "Example", modelName: "Roadster", isDefault: true,
                distanceMeters: 1_250_000
            ),
            GearDTO(id: "g1003", kind: "shoe", name: "Old trainers", active: false, distanceMeters: 805_000, activityCount: 102)
        ]
        var state = State(user: user, activities: activities, measurements: measurements, days: days)
        state.gear = gear
        state.injuries = sampleInjuries(now: now)
        state.home = sampleHome(now: now)
        state.activities[0].gearID = "g1001"
        // Its full details fetched by the server on its own, as it does for a new activity.
        fillDetails(&state.activities[2], fetchedAt: now - day * 2.2)
        addSampleExtras(&state)
        return state
    }
}

import Foundation

public enum HTTPMethod: String, Sendable {
    case get = "GET", post = "POST", patch = "PATCH", put = "PUT", delete = "DELETE"
}

/// A `204 No Content` answer.
public struct EmptyResponse: Codable, Sendable, Equatable {
    public init() {}
}

/// One API call: where it goes, what it sends, and what it answers with.
public struct Endpoint<Response: Decodable & Sendable>: Sendable {
    public var method: HTTPMethod
    /// Relative to `<server>/api/v1/`, or to `<server>/` when `outsideAPI`.
    public var path: String
    public var query: [URLQueryItem]
    public var body: Data?
    public var requiresAuth: Bool
    /// The server's few routes outside the versioned API (`/version`, `/health/live`).
    public var outsideAPI: Bool
    /// How long to wait for an answer, in seconds.
    public var timeout: TimeInterval
    /// An address the server gave, sent as it is in place of `path` and `query`: a list's next
    /// page (its `Link` header). Only ever on the logged-in server (``APIClient`` checks).
    public var address: URL?

    public init(
        _ method: HTTPMethod, _ path: String, query: [URLQueryItem] = [], body: Data? = nil,
        requiresAuth: Bool = true, outsideAPI: Bool = false, timeout: TimeInterval = 30
    ) {
        self.method = method
        self.path = path
        self.query = query
        self.body = body
        self.requiresAuth = requiresAuth
        self.outsideAPI = outsideAPI
        self.timeout = timeout
    }

    init(
        _ method: HTTPMethod, _ path: String, query: [URLQueryItem] = [], json: some Encodable, requiresAuth: Bool = true
    ) {
        // The DTOs are plain structs, so encoding them can't fail in practice.
        let body = try? JSONCoding.makeEncoder().encode(json)
        self.init(method, path, query: query, body: body, requiresAuth: requiresAuth)
    }
}

/// Every endpoint the app calls. See the backend's `docs/api.md`.
public enum API {
    static func deviceLogin(email: String, password: String, device: DeviceInfo) -> Endpoint<DeviceTokens> {
        Endpoint(
            .post, "auth/device-login",
            json: DeviceLoginRequest(email: email, password: password, device: device),
            requiresAuth: false
        )
    }

    static func devicePair(code: String, device: DeviceInfo) -> Endpoint<DeviceTokens> {
        Endpoint(.post, "auth/device-pair", json: DevicePairRequest(code: code, device: device), requiresAuth: false)
    }

    /// Who may sign up (the server's 0.76.0), asked before showing sign-up. No login needed.
    static func signups() -> Endpoint<SignupsDTO> {
        Endpoint(.get, "auth/signups", requiresAuth: false, timeout: 10)
    }

    /// Makes an account (the server's 0.76.0). Answers the user and no tokens: log in next.
    static func register(_ request: SignupDetails) -> Endpoint<RegisteredUser> {
        Endpoint(.post, "auth/register", json: request, requiresAuth: false)
    }

    /// A new invite to sign up, with the server's defaults (its superusers only; `403` for anyone
    /// else). `clientID` is the app's own id for it: sent again, the server answers the same
    /// invite (`200`) within 10 minutes, and `409` after.
    static func createInvite(clientID: String) -> Endpoint<CreatedInvite> {
        Endpoint(.post, "admin/invites", json: NewInvite(clientID: clientID))
    }

    static func refresh(_ refreshToken: String) -> Endpoint<TokenPair> {
        Endpoint(.post, "auth/refresh", json: RefreshRequest(refreshToken: refreshToken), requiresAuth: false)
    }

    public static func logoutEverywhere() -> Endpoint<EmptyResponse> {
        Endpoint(.post, "auth/logout-all")
    }

    /// Changes the password (the server's 0.65.0). Ends every other login; this one's new tokens
    /// are the answer. Online only, never from the outbox: it isn't safe to send twice.
    public static func changePassword(current: String, new: String) -> Endpoint<TokenPair> {
        Endpoint(.post, "users/me/password", json: ["current_password": current, "new_password": new])
    }

    /// Deletes the account and everything of the user's, for good. Asks for the password again.
    public static func deleteAccount(password: String) -> Endpoint<EmptyResponse> {
        Endpoint(.delete, "users/me", json: ["password": password])
    }

    /// `GET /version` (outside `/api/v1`, no login needed): the server's version, for About and
    /// bug reports. A short timeout: a server that doesn't answer shouldn't hold either up.
    public static func serverVersion() -> Endpoint<ServerVersion> {
        Endpoint(.get, "version", requiresAuth: false, outsideAPI: true, timeout: 5)
    }

    public static func me() -> Endpoint<UserDTO> {
        Endpoint(.get, "users/me")
    }

    public static func updatePreferences(_ update: PreferencesUpdate) -> Endpoint<UserDTO> {
        Endpoint(.patch, "users/me/preferences", json: update)
    }

    public static func devices() -> Endpoint<[DeviceDTO]> {
        Endpoint(.get, "devices")
    }

    public static func updateCurrentDevice(_ update: DeviceUpdate) -> Endpoint<DeviceDTO> {
        Endpoint(.patch, "devices/current", json: update)
    }

    public static func logOutCurrentDevice() -> Endpoint<EmptyResponse> {
        Endpoint(.delete, "devices/current")
    }

    public static func removeDevice(_ id: UUID) -> Endpoint<EmptyResponse> {
        Endpoint(.delete, "devices/\(id.uuidString.lowercased())")
    }

    /// A test notification, or with `sample` a sample of the newest activity of that sport's own
    /// notifications, every button offered (the server's 0.49.0): `404` when there's none.
    public static func testPush(sample: SampleKind? = nil) -> Endpoint<JobAccepted> {
        guard let sample else { return Endpoint(.post, "devices/current/test-push") }
        return Endpoint(.post, "devices/current/test-push", json: ["kind": sample.rawValue])
    }

    /// Sends an activity's own notifications to the user's phones again, as a new one's: any age,
    /// everything its sport gets offered, and their buttons change it (the server's 0.53.0).
    /// `already_queued` while one for it waits; `422` for a sport that gets none, `409` with no
    /// phone that has a push token or a workout with no presets, `503` when the server sends none.
    public static func notifyAgain(_ id: UUID) -> Endpoint<JobAccepted> {
        Endpoint(.post, "activities/\(id.uuidString.lowercased())/notify")
    }

    /// One activity, with `raw` (Strava's payload): its laps, splits and best efforts once the
    /// server has its full details. For an activity whose details arrived with a sync, which
    /// doesn't carry them. `404` when it's gone.
    public static func activity(_ id: UUID) -> Endpoint<ActivityDTO> {
        Endpoint(.get, "activities/\(id.uuidString.lowercased())")
    }

    /// Has the server get an activity's full details from Strava now (the server's 0.68.0): what
    /// a sync's summary lacks, such as the description. Answers with the activity, its
    /// `details_fetched_at` set, and `raw` with them (``ActivityDTO/details``). `429` when
    /// Strava's rate limit is used up (then ``queueDetails(_:)``), `409` with no Strava account
    /// linked, `404` when Strava hasn't it.
    /// Sent again, it fetches again: nothing is created.
    public static func fetchDetails(_ id: UUID) -> Endpoint<ActivityDTO> {
        Endpoint(.post, "activities/\(id.uuidString.lowercased())/fetch-details")
    }

    /// The same as a background job, when Strava's limit is used up now: `202`, and while one
    /// waits for this activity the same job again (`already_queued`), so sending it twice queues
    /// one. `429` when the server's background details are booked for two days.
    public static func queueDetails(_ id: UUID) -> Endpoint<JobAccepted> {
        Endpoint(.post, "activities/\(id.uuidString.lowercased())/details-job")
    }

    /// Has the server pull activities from Strava: with `full`, every one again, as linking Strava
    /// does. `202` at once with the job; while one is queued or running, that one again
    /// (`already_queued`), so sending it twice queues one. `404` with no Strava account linked.
    public static func syncStrava(full: Bool) -> Endpoint<JobAccepted> {
        Endpoint(.post, "strava/sync", query: full ? [URLQueryItem(name: "full", value: "true")] : [])
    }

    /// A background job of the user's. `404` once the server has let it go (a finished one is kept
    /// for a while) or for another user's.
    public static func job(_ id: String) -> Endpoint<JobStatusDTO> {
        Endpoint(.get, "jobs/\(id)")
    }

    /// The newest activities, then each page after with the last one's `next_cursor` (the
    /// server's 0.73.0), which starts right after it whatever was added or deleted meanwhile.
    public static func activities(limit: Int, cursor: String? = nil) -> Endpoint<ActivityPage> {
        Endpoint(.get, "activities", query: [URLQueryItem(name: "limit", value: String(limit))]
            + (cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? []))
    }

    /// `dryRun`: every check runs and the answer is the activity as it would be, but nothing
    /// changes (the server's 0.51.0). For a sample's buttons.
    public static func renameActivity(_ id: UUID, _ rename: ActivityRename, dryRun: Bool = false) -> Endpoint<ActivityDTO> {
        Endpoint(.post, "activities/\(id.uuidString.lowercased())/rename", query: dryRunQuery(dryRun), json: rename)
    }

    public static func editActivity(_ id: UUID, _ edit: ActivityEdit, dryRun: Bool = false) -> Endpoint<ActivityDTO> {
        Endpoint(.patch, "activities/\(id.uuidString.lowercased())", query: dryRunQuery(dryRun), json: edit)
    }

    private static func dryRunQuery(_ dryRun: Bool) -> [URLQueryItem] {
        dryRun ? [URLQueryItem(name: "dry_run", value: "true")] : []
    }

    public static func gear() -> Endpoint<[GearDTO]> {
        Endpoint(.get, "gear")
    }

    public static func namePresets() -> Endpoint<NamePresets> {
        Endpoint(.get, "users/me/name-presets")
    }

    /// Replaces one sport type's names, in order; none removes it. 422 with the server's reason
    /// when they can't be saved (over 30 names, a name over 255 characters, over 50 sports).
    public static func setNamePresets(sport: String, names: [String]) -> Endpoint<NamePresets> {
        Endpoint(.put, "users/me/name-presets/\(sport)", json: NamePresetNames(names: names))
    }

    public static func removeNamePresets(sport: String) -> Endpoint<NamePresets> {
        Endpoint(.delete, "users/me/name-presets/\(sport)")
    }

    /// Back to the server's defaults.
    public static func resetNamePresets() -> Endpoint<NamePresets> {
        Endpoint(.delete, "users/me/name-presets")
    }

    /// The server's feature switches (its 0.46.0).
    public static func clientConfig() -> Endpoint<ClientConfig> {
        Endpoint(.get, "client-config")
    }

    /// The newest measurements (of `kind`, if given). When there are more, the answer's `Link`
    /// header has the next page (the server's 0.73.0): ``APIClient/sendPage(_:)`` follows it.
    public static func measurements(limit: Int, kind: String? = nil) -> Endpoint<[MeasurementDTO]> {
        Endpoint(.get, "apple-health/measurements", query: [URLQueryItem(name: "limit", value: String(limit))]
            + (kind.map { [URLQueryItem(name: "kind", value: $0)] } ?? []))
    }

    public static func deleteMeasurement(_ id: UUID) -> Endpoint<EmptyResponse> {
        Endpoint(.delete, "apple-health/measurements/\(id.uuidString.lowercased())")
    }

    /// The newest `limit` days with totals, up to `until` (included) if given: the next page is
    /// asked for with the day before the oldest one received, until one comes back with fewer
    /// than `limit` days (the last; no empty page is asked for to find out).
    public static func days(limit: Int, until: DayKey? = nil) -> Endpoint<[DayDTO]> {
        Endpoint(.get, "apple-health/daily", query: [URLQueryItem(name: "limit", value: String(limit))]
            + (until.map { [URLQueryItem(name: "until", value: $0.rawValue)] } ?? []))
    }

    public static func deleteDay(_ day: DayKey) -> Endpoint<EmptyResponse> {
        Endpoint(.delete, "apple-health/daily/\(day.rawValue)")
    }

    /// The kinds of measurement the server keeps; the app reads only each one's `keep_within`
    /// (the server's 0.71.0), for a `keep` goal.
    public static func measurementKinds() -> Endpoint<[MeasurementKindDTO]> {
        Endpoint(.get, "apple-health/kinds")
    }

    public static func uploadHealth(_ upload: HealthUpload) -> Endpoint<HealthUploadResult> {
        Endpoint(.post, "apple-health/samples", json: upload)
    }
}

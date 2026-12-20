import Foundation

/// Talks to the terminator server. An actor, so requests run off the main thread and the token
/// refresh is shared: when several requests get a `401` at once, one refresh runs and they all
/// wait for it.
public actor APIClient {
    public static let apiPrefix = "api/v1"

    private let transport: any HTTPTransport
    private let credentials: any CredentialStore
    private let decoder = JSONCoding.makeDecoder()
    private var refreshTask: Task<Credentials, any Error>?
    /// The login `refreshTask` refreshes: a request under another never shares it.
    private var refreshSession = 0
    /// A password change under way. Its answer's tokens replace the ones it ends, so a request
    /// refused meanwhile waits for them rather than ending this login.
    private var passwordChange: Task<Credentials, any Error>?
    /// Set while the password change's own request runs, so it never waits for itself.
    @TaskLocal private static var changingPassword = false
    /// Which login this is: each login and each end of one (log out, expiry) counts one more. A
    /// request started under an earlier login neither goes again with a later one's tokens nor
    /// ends it, however late its answer comes.
    private var session = 0
    private let expiredContinuation: AsyncStream<Void>.Continuation

    /// Yields when the login stops working (the refresh token is refused): the app logs out.
    nonisolated public let sessionExpired: AsyncStream<Void>

    public init(transport: any HTTPTransport, credentials: any CredentialStore) {
        self.transport = transport
        self.credentials = credentials
        (sessionExpired, expiredContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    public var currentCredentials: Credentials? {
        credentials.load()
    }

    // MARK: Logging in and out

    /// Logs in as this phone (`POST /auth/device-login`) and keeps the login.
    @discardableResult
    public func logIn(server: URL, email: String, password: String, device: DeviceInfo) async throws -> Credentials {
        let tokens = try await perform(
            API.deviceLogin(email: email, password: password, device: device), server: server, token: nil
        ).value
        let login = Credentials(
            serverURL: server, email: email, accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken, deviceID: tokens.deviceID
        )
        try credentials.save(login)
        session += 1
        return login
    }

    /// Logs in as this phone with a QR code's pairing code (`POST /auth/device-pair`), and keeps
    /// the login. A code works once: a used, wrong or expired one is `401`.
    @discardableResult
    public func logIn(pairing: PairingLink, device: DeviceInfo) async throws -> Credentials {
        let tokens = try await perform(API.devicePair(code: pairing.code, device: device), server: pairing.server, token: nil).value
        let login = Credentials(
            serverURL: pairing.server, email: nil, accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken, deviceID: tokens.deviceID
        )
        try credentials.save(login)
        session += 1
        return login
    }

    /// Who may sign up on `server` (`GET /auth/signups`, the server's 0.76.0).
    public func signupPolicy(server: URL) async throws -> SignupPolicy {
        try await perform(API.signups(), server: server, token: nil).value.signups
    }

    /// Makes an account on `server` (`POST /auth/register`, the server's 0.76.0), then logs in to
    /// it as this phone with the same email and password, as the server's "Signing up in the
    /// app" says.
    ///
    /// Sent again safely: the email is the sign-up's key. An answer lost on the way back is sent
    /// once more; a `409` then means the first one made the account, and the login finishes it.
    /// A `409` whose login is refused means the email had an account already, someone else's
    /// or with another password (``SignupError/emailTaken``).
    @discardableResult
    public func signUp(server: URL, _ request: SignupDetails, device: DeviceInfo) async throws -> Credentials {
        var taken = false
        do {
            do {
                _ = try await perform(API.register(request), server: server, token: nil)
            } catch let error as APIError where error.isOffline {
                _ = try await perform(API.register(request), server: server, token: nil)
            }
        } catch APIError.http(status: 409, _) {
            taken = true
        }
        do {
            return try await logIn(server: server, email: request.email, password: request.password, device: device)
        } catch APIError.unauthorized where taken {
            throw SignupError.emailTaken
        }
    }

    /// Makes an invite to sign up (`POST /admin/invites`). An answer lost on the way is sent once
    /// more at once with the same `clientID`, and the server answers the invite it made (its
    /// 0.82.0: a server before it makes a second, left unused). Pass the same `clientID` again for
    /// the same invite, a new one for another.
    public func createInvite(clientID: UUID) async throws -> CreatedInvite {
        let endpoint = API.createInvite(clientID: clientID.uuidString)
        do {
            return try await send(endpoint)
        } catch let error as APIError where error.isOffline {
            return try await send(endpoint)
        }
    }

    /// Logs this phone out: tells the server (so its tokens stop working and it gets no more
    /// notifications), then forgets the login. Works offline too: the login is forgotten either
    /// way, and the tokens expire on their own.
    public func logOut() async {
        if credentials.load() != nil {
            _ = try? await send(API.logOutCurrentDevice())
        }
        credentials.clear()
        session += 1
    }

    /// Swaps the tokens for new ones now (`POST /auth/refresh`), as requests do on their own when
    /// the access token expires. Settings › Developer uses it to check the login still works.
    public func refreshLogin() async throws {
        guard let login = credentials.load() else { throw APIError.notLoggedIn }
        _ = try await refreshedCredentials(replacing: login, session: session)
    }

    /// Ends every login the user has (other phones, browsers, API tokens), this one included.
    public func logOutEverywhere() async throws {
        _ = try await send(API.logoutEverywhere())
        credentials.clear()
        session += 1
    }

    /// Changes the password, and keeps this login with the server's new tokens: the old ones
    /// stop working at once, and every other login ends. This phone keeps its device (its push
    /// token too). The server answers `403` for a wrong current password, counted against the
    /// login limits like a failed login (`429` once there are too many).
    ///
    /// Sent once, never again by itself: if the answer is lost, the password may have changed
    /// and the old tokens may be dead, so the next request asks to log in again.
    public func changePassword(current: String, new: String) async throws {
        let started = session
        let task = Task<Credentials, any Error> {
            try await Self.$changingPassword.withValue(true) {
                let tokens = try await self.send(API.changePassword(current: current, new: new))
                return try self.saveTokens(tokens, session: started)
            }
        }
        passwordChange = task
        // Another change started meanwhile is its own to clear.
        defer { if passwordChange == task { passwordChange = nil } }
        _ = try await task.value
    }

    /// Saves a password change's tokens, unless this login ended (or another began) meanwhile.
    private func saveTokens(_ tokens: TokenPair, session started: Int) throws -> Credentials {
        guard session == started, var login = credentials.load() else { throw APIError.notLoggedIn }
        login.accessToken = tokens.accessToken
        login.refreshToken = tokens.refreshToken
        try credentials.save(login)
        return login
    }

    /// Deletes the account on the server, then forgets the login. The server answers `403` for
    /// a wrong password (counted against the login limits) and `502` when it can't reach
    /// Strava, in which case nothing was deleted.
    public func deleteAccount(password: String) async throws {
        _ = try await send(API.deleteAccount(password: password))
        credentials.clear()
        session += 1
    }

    // MARK: Requests

    /// Sends a request that needs no login (`GET /version`) to any server, logged in or not:
    /// a bug report from the login screen asks the server being logged in to.
    public func send<Response>(_ endpoint: Endpoint<Response>, to server: URL) async throws -> Response {
        guard !endpoint.requiresAuth else { throw APIError.notLoggedIn }
        return try await perform(endpoint, server: server, token: nil).value
    }

    public func send<Response>(_ endpoint: Endpoint<Response>) async throws -> Response {
        try await exchange(endpoint).value
    }

    /// A page of a list the server pages with a `Link` header (`GET /apple-health/measurements`,
    /// its 0.73.0), and the request for the next page when there's one: the header's address,
    /// a path on this server, resolved against this request's.
    public func sendPage<Item>(_ endpoint: Endpoint<[Item]>) async throws -> LinkedPage<Item> {
        let (items, response) = try await exchange(endpoint)
        let next = response.value(forHTTPHeaderField: "Link")
            .flatMap(LinkedPage<Item>.nextTarget)
            .flatMap { URL(string: $0, relativeTo: response.url) }
            .map { address -> Endpoint<[Item]> in
                var page = endpoint
                page.address = address.absoluteURL
                return page
            }
        return LinkedPage(items: items, next: next)
    }

    /// Sends a request with the login, refreshing it once when it's refused.
    private func exchange<Response>(_ endpoint: Endpoint<Response>) async throws -> (value: Response, response: HTTPURLResponse) {
        guard let login = credentials.load() else { throw APIError.notLoggedIn }
        guard endpoint.requiresAuth else {
            return try await perform(endpoint, server: login.serverURL, token: nil)
        }
        let started = session
        do {
            return try await perform(endpoint, server: login.serverURL, token: login.accessToken)
        } catch APIError.unauthorized {
            let refreshed = try await refreshedCredentials(replacing: login, session: started)
            do {
                return try await perform(endpoint, server: refreshed.serverURL, token: refreshed.accessToken)
            } catch APIError.unauthorized {
                // A password change may have ended these tokens and saved new ones meanwhile.
                let replaced = try await afterRefusal(of: refreshed, session: started)
                do {
                    return try await perform(endpoint, server: replaced.serverURL, token: replaced.accessToken)
                } catch APIError.unauthorized {
                    try expire(session: started)
                }
            }
        }
    }

    /// The login to use once the server refused `stale`: the tokens a password change saved (or
    /// is about to), since it ends the old ones; otherwise none, and the login is over.
    /// Only within the login `stale` belongs to (`session`): once that one has ended, the
    /// request is over, and a later login is left alone.
    private func afterRefusal(of stale: Credentials, session started: Int) async throws -> Credentials {
        if !Self.changingPassword, let passwordChange, let changed = try? await passwordChange.value,
           session == started {
            return changed
        }
        guard session == started else { throw APIError.notLoggedIn }
        if let current = credentials.load(), current.accessToken != stale.accessToken {
            return current
        }
        try expire(session: started)
    }

    /// New tokens for a login whose access token was refused. Shared by every request that
    /// needs one at the same time.
    private func refreshedCredentials(replacing stale: Credentials, session started: Int) async throws -> Credentials {
        do {
            return try await refreshing(stale, session: started)
        } catch APIError.unauthorized {
            // Refused: decided outside the shared task, so the password change and a request
            // sharing a refresh never wait for each other.
            return try await afterRefusal(of: stale, session: started)
        }
    }

    private func refreshing(_ stale: Credentials, session started: Int) async throws -> Credentials {
        guard session == started else { throw APIError.notLoggedIn }  // logged out, or in again
        if let refreshTask, refreshSession == started {
            return try await refreshTask.value
        }
        if let current = credentials.load(), current.accessToken != stale.accessToken {
            return current  // another request refreshed it already
        }
        let task = Task<Credentials, any Error> {
            let tokens = try await perform(API.refresh(stale.refreshToken), server: stale.serverURL, token: nil).value
            // The login may have changed while the refresh was out (logged out, or logged in
            // again): saving now would bring the old one back. Checked and saved in one step on
            // this actor.
            guard let current = credentials.load(), current.refreshToken == stale.refreshToken else {
                throw APIError.notLoggedIn
            }
            var updated = current
            updated.accessToken = tokens.accessToken
            updated.refreshToken = tokens.refreshToken
            try credentials.save(updated)
            return updated
        }
        refreshTask = task
        refreshSession = started
        defer { if refreshTask == task { refreshTask = nil } }
        return try await task.value
    }

    /// Ends the login the server refused, if it's still the one in use.
    private func expire(session started: Int) throws -> Never {
        guard session == started else { throw APIError.notLoggedIn }
        credentials.clear()
        session += 1
        expiredContinuation.yield()
        throw APIError.unauthorized
    }

    private func perform<Response>(
        _ endpoint: Endpoint<Response>, server: URL, token: String?
    ) async throws -> (value: Response, response: HTTPURLResponse) {
        let request = try Self.makeRequest(endpoint, server: server, token: token)
        let (data, response) = try await transport.send(request)
        switch response.statusCode {
        case 200..<300:
            if Response.self == EmptyResponse.self, let empty = EmptyResponse() as? Response {
                return (empty, response)
            }
            do {
                return (try decoder.decode(Response.self, from: data), response)
            } catch {
                throw APIError.decoding(String(describing: error))
            }
        case 401:
            throw APIError.unauthorized
        default:
            let detail = (try? decoder.decode(ServerErrorBody.self, from: data))?.message
            throw APIError.http(status: response.statusCode, detail: detail)
        }
    }

    static func makeRequest<Response>(_ endpoint: Endpoint<Response>, server: URL, token: String?) throws -> URLRequest {
        var request = URLRequest(url: try address(of: endpoint, server: server))
        request.httpMethod = endpoint.method.rawValue
        request.timeoutInterval = endpoint.timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body = endpoint.body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private static func address<Response>(of endpoint: Endpoint<Response>, server: URL) throws -> URL {
        if let given = endpoint.address {
            // An address from an answer goes only to the server it came from: the login's
            // token is never sent anywhere else.
            guard given.scheme == server.scheme, given.host() == server.host(), given.port == server.port else {
                throw APIError.transport("The server gave an address on another server: \(given.host() ?? "none")")
            }
            return given
        }
        let base = endpoint.outsideAPI ? server : server.appending(path: apiPrefix)
        let url = base.appending(path: endpoint.path)
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw APIError.transport("Bad server address: \(server)")
        }
        if !endpoint.query.isEmpty {
            components.queryItems = endpoint.query
        }
        guard let finalURL = components.url else { throw APIError.transport("Bad address: \(url)") }
        return finalURL
    }
}

/// A page of a list paged with a `Link` header, and the request for the next one (nil: the last).
public struct LinkedPage<Item: Decodable & Sendable>: Sendable {
    public var items: [Item]
    public var next: Endpoint<[Item]>?

    /// The target of a `Link` header's `rel="next"`: `</api/v1/...?cursor=...>; rel="next"`.
    static func nextTarget(_ header: String) -> String? {
        for link in header.split(separator: ",") {
            let parts = link.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let target = parts.first, target.hasPrefix("<"), target.hasSuffix(">"),
                  parts.dropFirst().contains(where: { $0.replacingOccurrences(of: "\"", with: "") == "rel=next" })
            else { continue }
            return String(target.dropFirst().dropLast())
        }
        return nil
    }
}

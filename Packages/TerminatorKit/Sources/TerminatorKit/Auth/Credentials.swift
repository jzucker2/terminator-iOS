import Foundation
import Security
import Synchronization

/// A login: which server, and the tokens `POST /auth/device-login` (or `/auth/device-pair`) gave
/// for this phone.
public struct Credentials: Codable, Sendable, Equatable {
    public var serverURL: URL
    /// `nil` for a login with a QR code, which doesn't name the account. (Optional, so logins
    /// saved before still decode.)
    public var email: String?
    public var accessToken: String
    public var refreshToken: String
    /// The device the server made for this login. Its tokens stop working when it's removed.
    public var deviceID: UUID?

    public init(serverURL: URL, email: String?, accessToken: String, refreshToken: String, deviceID: UUID?) {
        self.serverURL = serverURL
        self.email = email
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.deviceID = deviceID
    }
}

/// Where the login is kept between launches.
public protocol CredentialStore: Sendable {
    func load() -> Credentials?
    func save(_ credentials: Credentials) throws
    func clear()
}

public enum CredentialStoreError: Error, Equatable {
    case keychain(OSStatus)
}

/// The keychain. Readable after the first unlock, so a notification action or a background
/// refresh can use the login while the phone is locked; never synced to other devices.
public struct KeychainCredentialStore: CredentialStore {
    private let service: String
    private let account = "login"

    public init(service: String = "terminator.credentials") {
        self.service = service
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    public func load() -> Credentials? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(Credentials.self, from: data)
    }

    public func save(_ credentials: Credentials) throws {
        let data = try JSONEncoder().encode(credentials)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(baseQuery.merging(attributes) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CredentialStoreError.keychain(status) }
    }

    public func clear() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}

/// Keeps the login in memory only: for tests, previews and UI tests.
public final class InMemoryCredentialStore: CredentialStore {
    private let state: Mutex<Credentials?>

    public init(_ credentials: Credentials? = nil) {
        state = Mutex(credentials)
    }

    public func load() -> Credentials? {
        state.withLock { $0 }
    }

    public func save(_ credentials: Credentials) throws {
        state.withLock { $0 = credentials }
    }

    public func clear() {
        state.withLock { $0 = nil }
    }
}

import Foundation

/// Switches for features (Settings › Developer). Off switches let a feature be shipped dark, or
/// turned off while it misbehaves.
///
/// Each has three places a value can come from, and the first that has one wins:
/// 1. this phone: set in Settings › Developer, to test or work around something here;
/// 2. the server: `GET /client-config` (its 0.46.0), read when the app refreshes, so a feature
///    can be turned off for everyone without a release. Kept until the next answer, so it holds
///    while the server can't be reached; forgotten at log out (another server may differ);
/// 3. the app's own default.
public enum FeatureFlag: String, CaseIterable, Identifiable, Sendable {
    case healthSync = "feature.healthSync"
    case backgroundRefresh = "feature.backgroundRefresh"
    case notificationActions = "feature.notificationActions"
    case verboseLogging = "feature.verboseLogging"

    /// Where a switch's value comes from.
    public enum Source: Sendable, Equatable {
        case phone, server, appDefault
    }

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .healthSync: "Apple Health sync"
        case .backgroundRefresh: "Background refresh"
        case .notificationActions: "Notification actions"
        case .verboseLogging: "Verbose logging"
        }
    }

    public var defaultValue: Bool {
        switch self {
        case .healthSync, .backgroundRefresh, .notificationActions: true
        case .verboseLogging: false
        }
    }

    /// Its name in the server's `client-config` features.
    public var serverName: String {
        switch self {
        case .healthSync: "health_sync"
        case .backgroundRefresh: "background_refresh"
        case .notificationActions: "notification_actions"
        case .verboseLogging: "verbose_logging"
        }
    }

    /// The phone's own setting is kept under the raw value (as it always was); the server's
    /// beside it.
    private var serverKey: String { "server." + rawValue }

    public func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        phoneValue(in: defaults) ?? serverValue(in: defaults) ?? defaultValue
    }

    public func source(in defaults: UserDefaults = .standard) -> Source {
        if phoneValue(in: defaults) != nil { return .phone }
        if serverValue(in: defaults) != nil { return .server }
        return .appDefault
    }

    /// This phone's setting, which wins over the server's.
    public func set(_ enabled: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: rawValue)
    }

    /// Goes back to the server's value (or the default, without one).
    public func clearPhoneSetting(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: rawValue)
    }

    public func serverValue(in defaults: UserDefaults = .standard) -> Bool? {
        defaults.object(forKey: serverKey) as? Bool
    }

    private func phoneValue(in defaults: UserDefaults) -> Bool? {
        defaults.object(forKey: rawValue) as? Bool
    }

    /// Keeps the server's answer. A switch it didn't mention (a server from before that
    /// feature) goes back to the default; features the app doesn't know are ignored.
    public static func applyServer(_ features: ClientFeatures, in defaults: UserDefaults = .standard) {
        for flag in allCases {
            if let value = features.value(for: flag) {
                defaults.set(value, forKey: flag.serverKey)
            } else {
                defaults.removeObject(forKey: flag.serverKey)
            }
        }
    }

    /// Forgets the server's values (at log out: the next server may set others).
    public static func forgetServer(in defaults: UserDefaults = .standard) {
        for flag in allCases { defaults.removeObject(forKey: flag.serverKey) }
    }
}

/// `GET /client-config`: what the app reads from the server when it refreshes. More sections and
/// features may be added; the app ignores what it doesn't know.
public struct ClientConfig: Codable, Sendable, Equatable {
    public var features: ClientFeatures
    /// Whether the server has its web app (its `WEB_ENABLED`, the server's 0.75.0): without
    /// it, every web app page is a 404, so "Open on the server" is hidden.
    public var webApp: Bool
    /// Which weather and air quality sources it offers (the server's 0.86.0).
    public var conditions: ClientConditions

    public init(features: ClientFeatures, webApp: Bool, conditions: ClientConditions) {
        self.features = features
        self.webApp = webApp
        self.conditions = conditions
    }

    private enum CodingKeys: String, CodingKey {
        case features, conditions
        case webApp = "web_app"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        features = try container.decodeIfPresent(ClientFeatures.self, forKey: .features) ?? ClientFeatures()
        webApp = try container.decode(Bool.self, forKey: .webApp)
        conditions = try container.decode(ClientConditions.self, forKey: .conditions)
    }
}

/// The server's feature switches, each `nil` if it didn't say.
public struct ClientFeatures: Codable, Sendable, Equatable {
    public var healthSync: Bool?
    public var backgroundRefresh: Bool?
    public var notificationActions: Bool?
    public var verboseLogging: Bool?

    public init(
        healthSync: Bool? = nil, backgroundRefresh: Bool? = nil, notificationActions: Bool? = nil,
        verboseLogging: Bool? = nil
    ) {
        self.healthSync = healthSync
        self.backgroundRefresh = backgroundRefresh
        self.notificationActions = notificationActions
        self.verboseLogging = verboseLogging
    }

    private enum CodingKeys: String, CodingKey {
        case healthSync = "health_sync"
        case backgroundRefresh = "background_refresh"
        case notificationActions = "notification_actions"
        case verboseLogging = "verbose_logging"
    }

    public func value(for flag: FeatureFlag) -> Bool? {
        switch flag {
        case .healthSync: healthSync
        case .backgroundRefresh: backgroundRefresh
        case .notificationActions: notificationActions
        case .verboseLogging: verboseLogging
        }
    }
}

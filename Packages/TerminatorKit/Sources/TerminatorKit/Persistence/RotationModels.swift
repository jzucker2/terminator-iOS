import Foundation
import SwiftData

/// The workout rotation's rules (``RotationRules``): one row, so the Profile tab shows and changes
/// them offline (SchemaV7). A change shows at once and waits in the outbox, like gear's. No row:
/// not pulled yet, or a server without them.
@Model
public final class CachedRotation {
    /// The rules as shown: what's queued, or else the server's. Kept as JSON rather than rows:
    /// it's lists of lists, only shown and replaced whole, never queried.
    public var rulesData: Data
    /// The server's, as last pulled or answered: what's shown again when a queued change is
    /// refused.
    public var serverRulesData: Data
    public var syncStateRaw: String

    init(server: RotationRules) {
        let data = Self.encode(server)
        rulesData = data
        serverRulesData = data
        syncStateRaw = SyncState.synced.rawValue
    }

    public var syncState: SyncState {
        get { SyncState(rawValue: syncStateRaw) ?? .synced }
        set { syncStateRaw = newValue.rawValue }
    }

    public var rules: RotationRules {
        get { Self.decode(rulesData) }
        set { rulesData = Self.encode(newValue) }
    }

    public var serverRules: RotationRules {
        get { Self.decode(serverRulesData) }
        set { serverRulesData = Self.encode(newValue) }
    }

    private static func encode(_ rules: RotationRules) -> Data {
        // A plain struct of strings: encoding it can't fail in practice.
        (try? JSONCoding.makeEncoder().encode(rules)) ?? Data()
    }

    private static func decode(_ data: Data) -> RotationRules {
        (try? JSONCoding.makeDecoder().decode(RotationRules.self, from: data)) ?? .none
    }
}

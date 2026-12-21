import Foundation
import SwiftData

/// The user's name presets (``NamePresets``): one row, so renaming, the rotation's editor and
/// Settings offer them offline, and a change to a sport's names shows at once and waits in the
/// outbox (SchemaV17). No row: not pulled yet.
@Model
public final class CachedNamePresets {
    /// The presets as shown: the server's, with what's queued on top. Kept as JSON rather than
    /// rows, like the rotation's rules: only shown and replaced whole, never queried.
    public var presetsData: Data
    /// The server's, as last pulled or answered: what shows again when a queued change is refused.
    public var serverPresetsData: Data
    public var syncStateRaw: String

    init(server: NamePresets) {
        let data = Self.encode(server)
        presetsData = data
        serverPresetsData = data
        syncStateRaw = SyncState.synced.rawValue
    }

    public var syncState: SyncState {
        get { SyncState(rawValue: syncStateRaw) ?? .synced }
        set { syncStateRaw = newValue.rawValue }
    }

    public var presets: NamePresets {
        get { Self.decode(presetsData) }
        set { presetsData = Self.encode(newValue) }
    }

    public var serverPresets: NamePresets {
        get { Self.decode(serverPresetsData) }
        set { serverPresetsData = Self.encode(newValue) }
    }

    private static func encode(_ presets: NamePresets) -> Data {
        // Strings and a flag: encoding it can't fail in practice.
        (try? JSONCoding.makeEncoder().encode(presets)) ?? Data()
    }

    private static func decode(_ data: Data) -> NamePresets {
        (try? JSONCoding.makeDecoder().decode(NamePresets.self, from: data)) ?? NamePresets(presets: [:], defaults: true)
    }
}

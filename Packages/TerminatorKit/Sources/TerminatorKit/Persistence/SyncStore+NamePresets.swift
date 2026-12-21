import Foundation
import SwiftData

// The name presets. A change replaces one sport type's names, so only the newest queued for a
// sport counts: changes show on top of the server's, in the order made, until they're sent, and
// a refused one gives that sport's back. A pull never loses one still queued.
extension SyncStore {
    /// Stores the server's presets, with the changes still queued shown on top.
    public func applyNamePresets(_ presets: NamePresets) throws {
        if let row = try namePresetsRow() {
            row.serverPresets = presets
        } else {
            modelContext.insert(CachedNamePresets(server: presets))
        }
        try showQueuedNamePresets()
        try modelContext.save()
    }

    /// Changes a sport type's names: here at once, and queued, replacing a change to it queued
    /// before (but not one being sent). Refuses what the server would refuse. Not before the
    /// first pull: without the server's presets there's nothing to change them on.
    public func changeNamePresets(_ change: NamePresetChange) throws(NamePresetChange.Problem) {
        do {
            guard let row = try namePresetsRow() else {
                throw NamePresetChange.Problem(message: "Your name presets show after a sync.")
            }
            let checked = try change.checked(against: row.presets)
            try enqueue(.changeNamePresets(checked))
            try showQueuedNamePresets()
            try modelContext.save()
        } catch let problem as NamePresetChange.Problem {
            throw problem
        } catch {
            throw NamePresetChange.Problem(message: error.localizedDescription)
        }
    }

    /// Whether a change to the presets is still waiting to be sent (one being sent included).
    public func hasQueuedNamePresets() throws -> Bool {
        try pendingOperations().contains { if case .changeNamePresets = $0.operation { true } else { false } }
    }

    /// The server took a change: its answer, then what's still queued on top.
    func completeNamePresets(_ presets: NamePresets) throws {
        try namePresetsRow()?.serverPresets = presets
        try showQueuedNamePresets()
    }

    /// Undoes a refused change: the server's names for that sport show again, under any newer
    /// change still queued.
    func failNamePresets(_ change: NamePresetChange, message: String) throws {
        try showQueuedNamePresets()
        let sport = SportType.displayName(change.sport)
        modelContext.insert(SyncIssue(message: "Couldn't change \(sport)'s name presets: \(message)"))
    }

    /// Shows the server's presets with every change queued made on top, oldest first.
    func showQueuedNamePresets() throws {
        guard let row = try namePresetsRow() else { return }
        var shown = row.serverPresets
        var waiting = false
        for case let .changeNamePresets(change) in try pendingOperations().map(\.operation) {
            shown = shown.applying(change)
            waiting = true
        }
        row.presets = shown
        row.syncState = waiting ? .pendingUpdate : .synced
    }

    private func namePresetsRow() throws -> CachedNamePresets? {
        try modelContext.fetch(FetchDescriptor<CachedNamePresets>()).first
    }
}

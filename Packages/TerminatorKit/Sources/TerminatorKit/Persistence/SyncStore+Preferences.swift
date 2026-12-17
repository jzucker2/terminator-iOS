import Foundation
import SwiftData

// The user's preferences (units, the week's first day, the step goal, the notification switches
// and the stretch reminder): a change shows at once and waits in the outbox, a setting at a time,
// like gear's. The profile keeps the server's (``CachedProfile/serverPreferences``) under what's
// shown, so a refused change goes back without the network. A pull never loses one still queued.
extension SyncStore {
    /// Changes preferences here at once and queues each setting it changes, replacing a change
    /// to the same setting queued before (but not one being sent). Nothing before the first pull:
    /// there's no profile to change.
    public func changePreferences(_ update: PreferencesUpdate) throws {
        guard try profile() != nil else { return }
        for part in update.parts {
            try enqueue(.updatePreferences(part))
        }
        try showQueuedPreferences()
        try modelContext.save()
    }

    /// The server took a change: its answer, then what's still queued on top.
    func completePreferences(_ dto: UserDTO) throws {
        guard let row = try profile(), row.userID == dto.id else { return }
        row.update(from: dto)
        try showQueuedPreferences()
    }

    /// Shows the server's preferences with the queued changes on top, oldest first (one being
    /// sent included), and marks the profile waiting while any is. Before the first pull after
    /// 0.22.0 there's no server copy: the queued changes go on what's shown.
    func showQueuedPreferences() throws {
        guard let row = try profile() else { return }
        if let server = row.serverPreferences { row.show(server) }
        var waiting = false
        for case let .updatePreferences(update) in try pendingOperations().map(\.operation) {
            row.apply(update)
            waiting = true
        }
        row.syncState = waiting ? .pendingUpdate : .synced
    }

    private func profile() throws -> CachedProfile? {
        try modelContext.fetch(FetchDescriptor<CachedProfile>()).first
    }
}

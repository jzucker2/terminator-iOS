import Foundation
import SwiftData

// The workout rotation's rules. A change replaces them whole, so only the newest queued one
// counts: it shows on top of the server's until it's sent, and a refused one gives the server's
// back. A pull never loses one still queued.
extension SyncStore {
    /// Stores the server's rules, with a change still queued shown on top. Nil (a server without
    /// them) forgets them, unless a change is queued.
    public func applyRotation(_ rules: RotationRules) throws {
        if let row = try rotationRow() {
            row.serverRules = rules
        } else {
            modelContext.insert(CachedRotation(server: rules))
        }
        try showQueuedRotation()
        try modelContext.save()
    }

    /// Changes the rules: here at once, and queued, replacing any change queued before (but not
    /// one being sent). Refuses rules the server would refuse for their shape.
    public func setRotation(_ rules: RotationRules) throws {
        var tidy = try RotationRulesCheck.validated(rules)
        if try rotationRow() == nil {
            // Changed before the first pull: the server's are taken as none until one comes.
            modelContext.insert(CachedRotation(server: .none))
        }
        // Only a change to the routines is sent, so one made on the web since isn't undone, nor the
        // rest refused for a routine that's gone.
        if tidy.routines == (try rotationRow()?.rules.routines) { tidy.routines = nil }
        if tidy.routines == nil {
            tidy.routines = try queuedRotations().last { $0.id != sending && $0.rules.routines != nil }?.rules.routines
        }
        try enqueue(.setRotation(rules: tidy))
        try showQueuedRotation()
        try modelContext.save()
    }

    /// The server took a change: its answer, then the newest still queued on top.
    func completeRotation(_ rules: RotationRules) throws {
        try rotationRow()?.serverRules = rules
        try showQueuedRotation()
    }

    /// Undoes a refused change to gear's settings, the rotation, a preference or the name
    /// presets: what the server has shows again, under any newer change still queued.
    func failSetting(_ operation: OutboxOperation?, message: String) throws {
        switch operation {
        case .setRotation:
            try showQueuedRotation()
            modelContext.insert(SyncIssue(message: "Couldn't change your workout rotation: \(message)"))
        case .updatePreferences:
            try showQueuedPreferences()
            modelContext.insert(SyncIssue(message: "Couldn't change a setting: \(message)"))
        case let .changeNamePresets(change):
            try failNamePresets(change, message: message)
        default:
            try showQueuedGear()
            modelContext.insert(SyncIssue(message: "Couldn't change your gear: \(message)"))
        }
    }

    /// Shows the newest change queued (one being sent included), or else the server's.
    func showQueuedRotation() throws {
        guard let row = try rotationRow() else { return }
        var shown = row.serverRules
        let queued = try queuedRotations()
        for change in queued {
            let routines = change.rules.routines ?? shown.routines
            shown = change.rules
            shown.routines = routines
        }
        row.rules = shown
        row.syncState = queued.isEmpty ? .synced : .pendingUpdate
    }

    private func queuedRotations() throws -> [(id: UUID, rules: RotationRules)] {
        try pendingOperations().compactMap { queued in
            if case let .setRotation(rules) = queued.operation { (queued.id, rules) } else { nil }
        }
    }

    /// Its routines by the server's ids: one added here had only a local one when it was picked. One
    /// that's gone since (its add refused, or deleted) is left out, unless it's as the server had it.
    func rotationToSend(_ rules: RotationRules) throws -> RotationRules {
        guard let routines = rules.routines else { return rules }
        let known = try modelContext.fetch(FetchDescriptor<CachedRoutine>())
        let server = try rotationRow()?.serverRules
        var sent = rules
        sent.routines = [:]
        for (workout, id) in routines {
            sent.routines?[workout] = known.first { $0.isKnown(as: id) }?.remoteID ?? (server?.routine(for: workout) == id ? id : nil)
        }
        return sent
    }

    private func rotationRow() throws -> CachedRotation? {
        try modelContext.fetch(FetchDescriptor<CachedRotation>()).first
    }
}

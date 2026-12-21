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
        let tidy = try RotationRulesCheck.validated(rules)
        if try rotationRow() == nil {
            // Changed before the first pull: the server's are taken as none until one comes.
            modelContext.insert(CachedRotation(server: .none))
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
        let queued = try pendingOperations().compactMap { queued -> RotationRules? in
            if case let .setRotation(rules) = queued.operation { rules } else { nil }
        }
        if let newest = queued.last {
            row.rules = newest
            row.syncState = .pendingUpdate
        } else {
            row.rules = row.serverRules
            row.syncState = .synced
        }
    }

    private func rotationRow() throws -> CachedRotation? {
        try modelContext.fetch(FetchDescriptor<CachedRotation>()).first
    }
}

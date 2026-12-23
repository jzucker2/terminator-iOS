import Foundation
import SwiftData

// A change whose answer was lost may be on the server.
extension SyncStore {
    /// The one being sent certainly didn't reach the server this time.
    func recordNeverArrived(_ operationID: UUID) throws {
        let target = operationID
        guard let row = try modelContext.fetch(FetchDescriptor<PendingOperation>(predicate: #Predicate { $0.id == target })).first
        else { return }
        row.lastError = errorBefore
        try modelContext.save()
    }

    /// Gives up on one that has failed for the last time, and returns true; or, for an add deleted here
    /// since, keeps it until `nextAttemptAt`, with the delete that needs its answer. One call, so
    /// that a delete made just now comes either before, and is seen, or after.
    func giveUp(_ operationID: UUID, message: String, error: String, nextAttemptAt: Date) throws -> Bool {
        let target = operationID
        let row = try modelContext.fetch(FetchDescriptor<PendingOperation>(predicate: #Predicate { $0.id == target })).first
        if let operation = row?.operation, try isDeletedSince(operation) {
            try recordAttempt(operationID, error: error, nextAttemptAt: nextAttemptAt)
            return false
        }
        try fail(operationID, message: message)
        return true
    }

    /// Whether what it adds has been deleted here since, so that its delete waits for it.
    private func isDeletedSince(_ operation: OutboxOperation) throws -> Bool {
        guard let id = operation.adds else { return false }
        return try modelContext.fetch(FetchDescriptor<PendingOperation>()).contains { $0.operation?.deletes == id }
    }

    /// A pull brought these: the server has them, so an add still queued for one, its answer lost, is
    /// done. Sent again it could only do harm: given up on, it would take the changes and the delete
    /// after it along, and it would make another if that one was deleted elsewhere. Returns the local
    /// ids of those dropped (one being sent isn't).
    @discardableResult
    func dropStoredAdds(_ clientIDs: [String?], key: (UUID) -> String) throws -> Set<UUID> {
        let queued = try modelContext.fetch(FetchDescriptor<PendingOperation>()).filter { $0.id != sending }
        guard !queued.isEmpty else { return [] }
        let ids = Set(clientIDs.compactMap { $0.flatMap(UUID.init(uuidString:)) })
        let stored = Dictionary(uniqueKeysWithValues: ids.map { (key($0) + "add", $0) })
        var dropped: Set<UUID> = []
        for operation in queued {
            guard let id = stored[operation.entityKey] else { continue }
            modelContext.delete(operation)
            dropped.insert(id)
        }
        return dropped
    }

    /// For a delete: drops what's queued for it, and returns whether its add stays, for the delete to
    /// follow. One being sent does, and one sent before without an answer (``PendingOperation/mayHaveArrived``):
    /// the server may have stored it, and a pull would bring it back. Sent again, it's answered
    /// with that one, whose id the delete then has.
    func dropQueued(_ queued: [PendingOperation], butAdd addKey: String) -> Bool {
        var addStays = false
        for operation in queued {
            let isAdd = operation.entityKey == addKey
            if operation.id == sending || (isAdd && operation.mayHaveArrived) {
                addStays = addStays || isAdd
            } else {
                modelContext.delete(operation)
            }
        }
        return addStays
    }
}

extension PendingOperation {
    /// Whether the server may have done it already, its answer lost.
    var mayHaveArrived: Bool { lastError != nil }
}

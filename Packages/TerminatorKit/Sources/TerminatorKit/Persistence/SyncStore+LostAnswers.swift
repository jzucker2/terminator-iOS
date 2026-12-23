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

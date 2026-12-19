import Foundation
import SwiftData

/// The problems a sync stored (``SyncIssue``): changes the server refused, shown in Settings ›
/// Sync and Home's banner.
extension SyncStore {
    /// What the sync problems say, newest first, for a bug report: as Settings › Sync shows
    /// them, but without what each change was about (a name, a day; ``Redaction/hideDetails(_:)``).
    public func issueMessages() throws -> [String] {
        let descriptor = FetchDescriptor<SyncIssue>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        return try modelContext.fetch(descriptor).map { Redaction.hideDetails($0.message) }
    }

    /// What the problems stored since `date` say, oldest first, as Settings shows them: for
    /// telling the user at once about a change sent from a notification's button.
    public func issueMessages(since date: Date) throws -> [String] {
        let descriptor = FetchDescriptor<SyncIssue>(
            predicate: #Predicate { $0.createdAt >= date }, sortBy: [SortDescriptor(\.createdAt)]
        )
        return try modelContext.fetch(descriptor).map(\.message)
    }

    public func dismissIssues() throws {
        try modelContext.delete(model: SyncIssue.self)
        try modelContext.save()
    }
}

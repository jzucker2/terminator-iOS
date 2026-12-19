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

    /// What the server said refusing renames and edits of this activity since `date`, oldest
    /// first, as Settings shows them: for telling the user at once about a change made from a
    /// notification's button, and not about other queued changes refused in the same sync.
    public func refusals(of activityID: UUID, since date: Date) -> [String] {
        refusedActivityChanges.filter { $0.activityID == activityID && $0.at >= date }.map(\.message)
    }

    public func dismissIssues() throws {
        try modelContext.delete(model: SyncIssue.self)
        try modelContext.save()
    }
}

/// A rename or edit the server refused, kept in memory for ``SyncStore/refusals(of:since:)``.
struct RefusedActivityChange: Sendable {
    let activityID: UUID
    let message: String
    let at: Date
}

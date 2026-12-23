import Foundation

/// What a screen asks for: what a sync hasn't brought yet, or all of it again (pull to refresh).
enum ScreenRead: Hashable, Sendable {
    case exercises
    case routines
    case latestWorkouts
    case olderWorkouts
    case workoutOfActivity(UUID)
}

struct ScreenReads {
    /// The next sync does these.
    var wanted: [ScreenRead] = []
    var running: [ScreenRead: Task<Void, any Error>] = [:]
    /// How each last went, if badly.
    var errors: [ScreenRead: any Error] = [:]
    /// Only until the profile is here to keep it under (``SyncEngine/workoutsRead()``).
    var workoutsRead: WorkoutsRead?
}

extension SyncEngine {
    /// Reads it within a sync, after what's queued is sent, so an answer read before a change was
    /// sent can't undo it. Asked for again while it's under way, both get its answer.
    func startRead(_ read: ScreenRead) throws -> Task<Void, any Error> {
        guard stoppingSyncs == 0 else { throw CancellationError() }
        if let running = screenReads.running[read] { return running }
        let task = Task {
            defer { screenReads.running[read] = nil }
            try await readInASync(read)
        }
        screenReads.running[read] = task
        return task
    }

    /// Only one of each at a time (``startRead(_:)``), so how it went is this one's.
    private func readInASync(_ read: ScreenRead) async throws {
        try Task.checkCancellation()  // stopped before it began (``cancelSyncs()``)
        screenReads.wanted.append(read)
        screenReads.errors[read] = nil
        let report = await sync(pull: false)
        if screenReads.wanted.contains(read) {  // the sync ended before it got to it
            screenReads.wanted.removeAll { $0 == read }
            switch report.outcome {
            case .offline: throw APIError.offline("You're offline.")
            case .unauthorized: throw APIError.unauthorized
            case let .failed(message): throw APIError.transport(message)
            case .cancelled, .succeeded: throw CancellationError()
            }
        }
        if let error = screenReads.errors.removeValue(forKey: read) { throw error }
    }

    /// Run by a sync. An error is the screen's to show: it doesn't stop the sync from pulling the rest.
    func readForScreens() async throws {
        while let read = screenReads.wanted.first {
            screenReads.wanted.removeFirst()
            do {
                switch read {
                case .exercises: try await pullExercises()
                case .routines: try await pullRoutines()
                case .latestWorkouts: try await pullLatestWorkouts()
                case .olderWorkouts: try await pullOlderWorkouts()
                case let .workoutOfActivity(id): try await pullWorkout(ofActivity: id)
                }
            } catch {
                screenReads.errors[read] = error
                if error is CancellationError { throw error }
            }
        }
    }
}

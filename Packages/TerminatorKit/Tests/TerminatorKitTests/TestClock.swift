import Foundation
@testable import TerminatorKit

/// The time for a ``SyncEngine`` in tests, moved on by hand: a change the server failed waits
/// before its next try, and a test lets that wait pass without waiting for real.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date()

    var now: @Sendable () -> Date {
        { [self] in lock.withLock { current } }
    }

    func advance(by interval: TimeInterval) {
        lock.withLock { current += interval }
    }

    /// Past the longest wait between tries, so a change that failed may be tried again.
    func passRetryWait() {
        advance(by: (SyncEngine.Limits().retryWaits.max() ?? 0) + 1)
    }
}

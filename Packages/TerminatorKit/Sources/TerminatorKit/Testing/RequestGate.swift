import Foundation
import Synchronization

/// Holds a fake server's requests until a test lets them go, so a test can act while one is
/// under way without guessing how long it takes (a sleep that's long enough on a Mac can be
/// too short on a busy CI machine). Routes are prefixes of `METHOD path`, like the server's
/// `failingRoutes`: `"POST auth/refresh"`, or `"GET "` for every read.
///
///     server.gate.hold("POST auth/refresh")
///     let request = Task { try await api.send(API.me()) }
///     await server.gate.arrival(of: "POST auth/refresh")  // the refresh is out
///     ...                                                // act while it's held
///     server.gate.release("POST auth/refresh")
public final class RequestGate: Sendable {
    private struct Parked {
        let line: String
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct Waiter {
        let route: String
        let continuation: CheckedContinuation<Void, Never>
    }

    private struct State {
        var held: Set<String> = []
        var parked: [UUID: Parked] = [:]
        var arrived: [String] = []
        var waiters: [Waiter] = []
    }

    /// What a request found at the gate.
    private enum Entry {
        case open
        case cancelled
        /// Parked until released, waking tests waiting for its arrival.
        case held(waking: [CheckedContinuation<Void, Never>])
    }

    private let state = Mutex(State())

    public init() {}

    /// From now on, requests on `route` wait at the server until it's released.
    public func hold(_ route: String) {
        state.withLock { _ = $0.held.insert(route) }
    }

    /// Lets the requests waiting on `route` go on, and stops holding it.
    public func release(_ route: String) {
        let freed = state.withLock { state -> [CheckedContinuation<Void, any Error>] in
            state.held.remove(route)
            let ids = state.parked.filter { $0.value.line.hasPrefix(route) }.map(\.key)
            return ids.compactMap { state.parked.removeValue(forKey: $0)?.continuation }
        }
        freed.forEach { $0.resume() }
    }

    /// Returns once a request on `route` has reached the server and is being held (at once, if
    /// one already has).
    public func arrival(of route: String) async {
        await withCheckedContinuation { continuation in
            let already = state.withLock { state -> Bool in
                if state.arrived.contains(where: { $0.hasPrefix(route) }) { return true }
                state.waiters.append(Waiter(route: route, continuation: continuation))
                return false
            }
            if already { continuation.resume() }
        }
    }

    /// Called by the server for each request: waits while its route is held. A cancelled task
    /// stops waiting and throws, as a cancelled URLSession request does.
    func pass(_ line: String) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let entry = state.withLock { state -> Entry in
                    guard state.held.contains(where: { line.hasPrefix($0) }) else { return .open }
                    if Task.isCancelled { return .cancelled }
                    state.parked[id] = Parked(line: line, continuation: continuation)
                    state.arrived.append(line)
                    let ready = state.waiters.filter { line.hasPrefix($0.route) }
                    state.waiters.removeAll { line.hasPrefix($0.route) }
                    return .held(waking: ready.map(\.continuation))
                }
                switch entry {
                case .open: continuation.resume()
                case .cancelled: continuation.resume(throwing: CancellationError())
                case .held(let waking): waking.forEach { $0.resume() }
                }
            }
        } onCancel: {
            state.withLock { $0.parked.removeValue(forKey: id) }?.continuation.resume(throwing: CancellationError())
        }
    }
}

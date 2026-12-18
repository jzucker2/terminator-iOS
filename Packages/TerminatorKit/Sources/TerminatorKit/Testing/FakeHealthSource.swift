import Foundation
import Synchronization

/// Apple Health for tests: samples a test puts in, read from anchors as HealthKit would, with
/// what was asked for and watched recorded. Its calls can be held at ``gate``, by these lines:
/// `"authorize"`, `"read <kind>"`, `"daily"`, and `"delivery on <identifier>"` or
/// `"delivery off <identifier>"`.
public final class FakeHealthSource: HealthSource {
    public struct State: Sendable {
        /// Each kind's samples, oldest first. An anchor is how many of them were read.
        public var samples: [HealthMeasurementKind: [HealthSampleUpload]] = [:]
        public var daily: [DailyTotalUpload] = []
        /// The groups each request for permission asked for, in order.
        public var authorizations: [[HealthSyncGroup]] = []
        public var refusesAuthorization = false
        public var watched: [String] = []
        public var delivery: Set<String> = []
        /// Types whose background delivery HealthKit refuses to change.
        public var refusesDelivery: Set<String> = []
        /// The kinds read, in order (``HealthSync`` reads only the groups switched on).
        public var reads: [HealthMeasurementKind] = []
        public var dailyReads = 0
    }

    public struct Refused: Error {}

    public let gate = RequestGate()
    private let state = Mutex(State())
    private let onChange = Mutex<(@Sendable () async -> Void)?>(nil)

    public init() {}

    public func withState<T: Sendable>(_ body: (inout State) -> T) -> T {
        state.withLock { body(&$0) }
    }

    /// Adds samples, as a watch or a scale would, and tells the observers.
    public func add(_ samples: [HealthSampleUpload], of kind: HealthMeasurementKind) async {
        withState { $0.samples[kind, default: []] += samples }
        let call = onChange.withLock { $0 }
        if let call, withState({ $0.watched.contains(kind.healthKitIdentifier) }) { await call() }
    }

    public func requestAuthorization(for groups: [HealthSyncGroup]) async throws {
        try await gate.pass("authorize")
        let refused = withState { state -> Bool in
            state.authorizations.append(groups)
            return state.refusesAuthorization
        }
        if refused { throw Refused() }
    }

    public func observe(_ identifiers: [String], onChange: @escaping @Sendable () async -> Void) {
        withState { $0.watched = identifiers }
        self.onChange.withLock { $0 = identifiers.isEmpty ? nil : onChange }
    }

    public func setBackgroundDelivery(_ on: Bool, for identifier: String) async -> Bool {
        try? await gate.pass("delivery \(on ? "on" : "off") \(identifier)")
        return withState { state in
            guard !state.refusesDelivery.contains(identifier) else { return false }
            if on { state.delivery.insert(identifier) } else { state.delivery.remove(identifier) }
            return true
        }
    }

    public func readMeasurements(_ kind: HealthMeasurementKind, since anchor: Data?) async throws -> MeasurementRead {
        try await gate.pass("read \(kind.rawValue)")
        let start = anchor.flatMap { String(bytes: $0, encoding: .utf8) }.flatMap { Int($0) } ?? 0
        return withState { state in
            state.reads.append(kind)
            let all = state.samples[kind] ?? []
            return MeasurementRead(samples: Array(all.dropFirst(start)), anchor: Data(String(all.count).utf8))
        }
    }

    public func dailyTotals(days: Int) async throws -> [DailyTotalUpload] {
        try await gate.pass("daily")
        return withState { state in
            state.dailyReads += 1
            return state.daily
        }
    }
}

import Foundation

/// Where the lookups the user's last "Look up missing" asked for have got to
/// (`GET /activities/conditions/lookup-missing`, the server's 0.88.0, its `LookupProgress`): how
/// many there are, with those still pending from the press before; how many have run, finished
/// or out of retries; how many found a reading; and `done` once nothing is left to wait for.
/// Those the press left for a later hour (`deferred`) or didn't ask again (`tried_before`) aren't
/// in it: its job's result says them (``ConditionsLookupResult``).
public struct ConditionsLookupProgress: Codable, Sendable, Equatable {
    /// The press itself is still being queued: more lookups may come.
    public var queueing: Bool
    public var lookups: Int
    /// Waiting for their source's turn (a rate limit), or for a retry.
    public var waiting: Int
    public var running: Int
    /// Run, whether they found something or not.
    public var finished: Int
    /// Out of retries.
    public var failed: Int
    /// With a reading stored now.
    public var found: Int
    public var done: Bool
    /// By kind (`weather`, `air_quality`, `open_meteo_weather`, `open_meteo_air_quality`): how
    /// many were asked and found.
    public var byKind: [String: Kind]

    public struct Kind: Codable, Sendable, Equatable {
        public var lookups: Int
        public var found: Int

        public init(lookups: Int, found: Int) {
            self.lookups = lookups
            self.found = found
        }
    }

    public init(
        queueing: Bool = false, lookups: Int, waiting: Int = 0, running: Int = 0, finished: Int = 0, failed: Int = 0,
        found: Int = 0, done: Bool, byKind: [String: Kind] = [:]
    ) {
        self.queueing = queueing
        self.lookups = lookups
        self.waiting = waiting
        self.running = running
        self.finished = finished
        self.failed = failed
        self.found = found
        self.done = done
        self.byKind = byKind
    }

    private enum CodingKeys: String, CodingKey {
        case queueing, lookups, waiting, running, finished, failed, found, done
        case byKind = "by_kind"
    }

    /// Lookups that have run, found something or not, or given up.
    public var ran: Int { finished + failed }

    /// What Settings says of them, under what the press queued; nil when there are none to
    /// follow (nothing was missing).
    public var message: String? {
        if queueing && lookups == 0 { return "Getting the lookups ready." }
        guard lookups > 0 else { return nil }
        guard done else {
            let soFar = "\(ran) of \(lookups) \(lookups == 1 ? "lookup has" : "lookups have") run so far"
            guard found > 0 else { return soFar + "." }
            return soFar + "; " + (found == 1 ? "1 has found something." : "\(found) have found something.")
        }
        var parts = [lookups == 1 ? "The lookup has run." : "All \(lookups) lookups have run."]
        parts.append(foundSentence)
        if failed > 0 {
            parts.append("\(failed == 1 ? "1 gave up" : "\(failed) gave up") after retries: look up again later.")
        }
        return parts.joined(separator: " ")
    }

    /// What they found, weather and air quality apart (each from any source).
    private var foundSentence: String {
        guard found > 0 else {
            return "None found anything: the sources may have nothing for those places and times."
        }
        let weather = total { $0.hasSuffix("weather") }
        let airQuality = total { $0.hasSuffix("air_quality") }
        let each = [("weather", weather), ("air quality", airQuality)]
            .filter { $0.1.lookups > 0 }
            .map { "\($0.0) for \($0.1.found) of \($0.1.lookups)" }
        guard !each.isEmpty else { return "Found something for \(found) of \(lookups)." }
        return "Found " + each.formatted(.list(type: .and)) + "."
    }

    /// The lookups and finds of the kinds `matching` picks, added up.
    private func total(_ matching: (String) -> Bool) -> Kind {
        byKind.filter { matching($0.key) }.values.reduce(Kind(lookups: 0, found: 0)) {
            Kind(lookups: $0.lookups + $1.lookups, found: $0.found + $1.found)
        }
    }
}

public extension API {
    /// Where the lookups the last "Look up missing" asked for have got to; `404` when it hasn't
    /// been pressed (or not within the server's week of keeping it). Poll it every few seconds
    /// at most, as the server asks, and stop once it's `done`.
    static func conditionsLookupProgress() -> Endpoint<ConditionsLookupProgress> {
        Endpoint(.get, "activities/conditions/lookup-missing")
    }
}

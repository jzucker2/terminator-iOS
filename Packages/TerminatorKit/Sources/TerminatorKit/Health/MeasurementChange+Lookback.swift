import Foundation

/// A measurement's change against about a week and a month ago, beside the one since the one
/// before, as daily weigh-ins wobble too much for that to say much. The server's rule (its 0.74.0:
/// "Against a week and a month ago" in its `docs/apple-health.md`, `apple_health.change_over`),
/// written down case by case in its `tests/measurement_change_cases.json`, which
/// `ServerMeasurementChangeTests` checks this against. Worked out from the cache, so it shows
/// offline and with changes still queued; the server sends nothing for it.
extension MeasurementChange {
    /// How far back: the last one on or before the day `days` back, but no further than `most`.
    public struct Lookback: Sendable, Equatable {
        public let days: Int
        public let most: Int

        /// About a week ago (the server's `LOOKBACKS["week"]`).
        public static let week = Lookback(days: 7, most: 10)
        /// About a month ago (`LOOKBACKS["month"]`).
        public static let month = Lookback(days: 30, most: 45)
    }

    /// A measurement of the kind, as the rule sees it: its day (in the user's time zone) and value.
    public struct Earlier: Sendable, Equatable {
        public var day: DayKey
        public var value: Double

        public init(day: DayKey, value: Double) {
            self.day = day
            self.value = value
        }
    }

    /// The change against one so far back, and over how many days.
    public struct Over: Sendable, Equatable {
        public let change: MeasurementChange
        /// This one less that one, in the stored unit (the server's `amount`).
        public let stored: Double
        /// That as a percentage of that one (the server's `percent`); nil when that one was 0.
        public let percent: Double?
        /// The days between the two.
        public let days: Int
        /// Whether it's further back than asked (after a gap), so the text says how far.
        public let afterGap: Bool
    }

    /// `measurement` against the last of `earlier` (the ones before it in the list's order,
    /// newest first) on or before the day `back.days` back. Nil if there's none, or the first
    /// such is further back than `back.most`: the server stops there, so this does too. It reads
    /// `earlier` only as far as it needs (a lazy one from a long list costs no more).
    public static func over(
        _ back: Lookback, of measurement: Earlier, earlier: some Sequence<Earlier>, kind: HealthMeasurementKind,
        system: UnitSystem, goal: MeasurementGoal? = nil, keepWithin: Double? = nil
    ) -> Over? {
        guard let today = measurement.day.ordinal else { return nil }
        for then in earlier {
            guard let thenDay = then.day.ordinal, today - thenDay >= back.days else { continue }
            let span = today - thenDay
            guard span <= back.most else { return nil }
            let value = measurement.value
            let stored = value - then.value
            return Over(
                change: MeasurementChange(from: then.value, to: value, kind: kind, system: system, goal: goal, keepWithin: keepWithin),
                stored: stored, percent: then.value == 0 ? nil : stored / then.value * 100,
                days: span, afterGap: span != back.days
            )
        }
        return nil
    }
}

extension MeasurementChange.Over {
    /// "▼ 0.8 kg · 1%", or after a gap "▼ 0.8 kg · 1% in 9 days", as the server's web app.
    public func text(kind: HealthMeasurementKind, system: UnitSystem, locale: Locale = .current) -> String {
        change.text(kind: kind, system: system, locale: locale) + (afterGap ? " in \(days) days" : "")
    }

    /// For VoiceOver: "Down 0.8 kg, 1%, over a week, toward your goal" ("over 9 days" after a gap).
    public func spoken(
        _ back: MeasurementChange.Lookback, kind: HealthMeasurementKind, system: UnitSystem, locale: Locale = .current
    ) -> String {
        let span = afterGap ? "\(days) days" : (back == .week ? "a week" : "a month")
        return change.spoken(kind: kind, system: system, since: "over \(span)", locale: locale)
    }
}

extension DayKey {
    /// Days since a fixed day, for counting the days between two: by the date alone, so a clock
    /// change between them never makes one more or less.
    var ordinal: Int? {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(identifier: "GMT") ?? .gmt
        guard let date = date(calendar: gregorian) else { return nil }
        return Int((date.timeIntervalSinceReferenceDate / 86_400).rounded(.down))
    }
}

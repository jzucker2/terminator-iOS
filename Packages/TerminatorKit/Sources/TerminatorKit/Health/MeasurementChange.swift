import Foundation

/// How a measurement differs from the one before it of the same kind: shown beside its value as
/// an arrow, the amount and a percentage, and with a goal coloured toward it or away from it.
/// The server's rule ("Goals" in its `docs/apple-health.md`, its `services/apple_health.change`),
/// so the app and the web app always agree.
public struct MeasurementChange: Equatable, Sendable {
    public enum Direction: Equatable, Sendable { case up, down, none }

    /// Whether the change is the way the user's goal wants.
    public enum Verdict: Equatable, Sendable {
        case toward, away

        /// "toward your goal", as the server's web app says it.
        public var words: String {
            switch self {
            case .toward: "toward your goal"
            case .away: "away from your goal"
            }
        }
    }

    /// `.none` when it's too small to show at one decimal in the user's units ("No change").
    public let direction: Direction
    /// How much, in the user's units (body fat in percentage points), never negative.
    public let amount: Double
    /// How much, as a share of the one before (0.05 for 5%), never negative; nil with no change
    /// shown, or when the one before was 0.
    public let fraction: Double?
    /// Toward the goal or away from it; nil without a goal, or for `lose` and `gain` when no
    /// change shows (never a rise or a fall nobody can see), or for `keep` until the server has
    /// said how much counts as kept.
    public let verdict: Verdict?

    /// The server's margin for floating point: a change this close to a limit counts as at it.
    static let epsilon = 1e-9

    /// From two stored values (the server's units), shown in `system`'s. Worked out from the
    /// values as stored, before they're rounded for showing, as the server does.
    public init(
        from previous: Double, to current: Double, kind: HealthMeasurementKind, system: UnitSystem,
        goal: MeasurementGoal? = nil, keepWithin: Double? = nil
    ) {
        let stored = current - previous
        let shown = kind.fromStoredUnit(value: stored, to: kind.entryUnit(for: system))
        let none = (abs(shown) * 10).rounded() == 0
        direction = none ? .none : (stored > 0 ? .up : .down)
        amount = abs(shown)
        fraction = none || previous == 0 ? nil : abs(stored) / abs(previous)
        verdict = switch goal {
        case nil: nil
        case .keep?: keepWithin.map { abs(stored) <= $0 + Self.epsilon ? .toward : .away }
        case .lose?, .gain?: none ? nil : ((stored < 0) == (goal == .lose) ? .toward : .away)
        }
    }

    /// A measurement's place in the list, for ``listOrder(_:_:)``.
    public struct Place: Sendable {
        public var date: Date
        public var remoteID: UUID?
        public var localID: UUID

        public init(date: Date, remoteID: UUID?, localID: UUID) {
            self.date = date
            self.remoteID = remoteID
            self.localID = localID
        }
    }

    /// The list's order, as the server sorts measurements: newest first, then by the server's id
    /// (ones not on the server yet after, by their own). "The one before" a measurement is the
    /// next in it, so of two taken at the same moment, the one listed second is the one before.
    public static func listOrder(_ first: Place, _ second: Place) -> Bool {
        if first.date != second.date { return first.date > second.date }
        switch (first.remoteID, second.remoteID) {
        case let (one?, two?): return one.uuidString.lowercased() < two.uuidString.lowercased()
        case (.some, nil): return true
        case (nil, .some): return false
        case (nil, nil): return first.localID.uuidString < second.localID.uuidString
        }
    }

    /// "▲ 0.4 kg · 0.5%", "▼ 1.2 pts · 6.1%" (body fat), "No change".
    public func text(kind: HealthMeasurementKind, system: UnitSystem, locale: Locale = .current) -> String {
        guard direction != .none else { return "No change" }
        let arrow = direction == .up ? "▲" : "▼"
        return "\(arrow) \(([amountText(kind: kind, system: system, locale: locale)] + percentText(locale)).joined(separator: " · "))"
    }

    /// For VoiceOver: "Up 0.4 kg, 0.5%, since the one before, toward your goal". `since`: what
    /// it's against ("over a week").
    public func spoken(
        kind: HealthMeasurementKind, system: UnitSystem, since: String = "since the one before", locale: Locale = .current
    ) -> String {
        let judged = verdict.map { ", \($0.words)" } ?? ""
        guard direction != .none else { return "No change \(since)" + judged }
        let way = direction == .up ? "Up" : "Down"
        let parts = [amountText(kind: kind, system: system, locale: locale)] + percentText(locale)
        return "\(way) \(parts.joined(separator: ", ")), \(since)" + judged
    }

    private func amountText(kind: HealthMeasurementKind, system: UnitSystem, locale: Locale) -> String {
        // Body fat is itself a percentage: its change is in points, so the share can follow it.
        if kind == .bodyFat {
            return "\(amount.formatted(.number.precision(.fractionLength(0...1)).locale(locale))) pts"
        }
        return kind.formatted(displayValue: amount, system: system, locale: locale)
    }

    private func percentText(_ locale: Locale) -> [String] {
        guard let fraction else { return [] }
        return [fraction.formatted(.percent.precision(.fractionLength(0...1)).locale(locale))]
    }
}

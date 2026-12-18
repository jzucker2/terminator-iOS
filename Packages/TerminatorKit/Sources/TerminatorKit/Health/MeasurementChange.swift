import Foundation

/// How a measurement differs from the one before it of the same kind: shown beside its value as
/// an arrow, the amount and (but for body fat, already a percentage) a percentage. Not coloured
/// as good or bad: that needs to know whether the user is losing, gaining or keeping, which the
/// server doesn't keep yet.
public struct MeasurementChange: Equatable, Sendable {
    public enum Direction: Equatable, Sendable { case up, down, none }

    public let direction: Direction
    /// How much, in the user's units, never negative.
    public let amount: Double
    /// How much, as a share of the one before (0.05 for 5%), never negative; nil when the one
    /// before was 0, or for body fat.
    public let fraction: Double?

    /// From two stored values (the server's units), shown in `system`'s.
    public init(from previous: Double, to current: Double, kind: HealthMeasurementKind, system: UnitSystem) {
        let unit = kind.entryUnit(for: system)
        let difference = kind.fromStoredUnit(value: current, to: unit) - kind.fromStoredUnit(value: previous, to: unit)
        // What rounds to nothing at the one decimal values are shown with is no change.
        let none = HealthChart.isNoChange(difference)
        direction = none ? .none : (difference > 0 ? .up : .down)
        amount = none ? 0 : abs(difference)
        fraction = none || kind == .bodyFat || previous == 0 ? nil : abs(current - previous) / abs(previous)
    }

    /// "▲ 0.4 kg · 0.5%", "▼ 1.2 in", "No change".
    public func text(kind: HealthMeasurementKind, system: UnitSystem, locale: Locale = .current) -> String {
        guard direction != .none else { return "No change" }
        let arrow = direction == .up ? "▲" : "▼"
        return "\(arrow) \(([amountText(kind: kind, system: system, locale: locale)] + percentText(locale)).joined(separator: " · "))"
    }

    /// For VoiceOver: "Up 0.4 kg, 0.5%, since the one before".
    public func spoken(kind: HealthMeasurementKind, system: UnitSystem, locale: Locale = .current) -> String {
        guard direction != .none else { return "No change since the one before" }
        let way = direction == .up ? "Up" : "Down"
        let parts = [amountText(kind: kind, system: system, locale: locale)] + percentText(locale)
        return "\(way) \(parts.joined(separator: ", ")), since the one before"
    }

    private func amountText(kind: HealthMeasurementKind, system: UnitSystem, locale: Locale) -> String {
        kind.formatted(displayValue: amount, system: system, locale: locale)
    }

    private func percentText(_ locale: Locale) -> [String] {
        guard let fraction else { return [] }
        return [fraction.formatted(.percent.precision(.fractionLength(0...1)).locale(locale))]
    }
}

import Foundation

/// A measurement typed into the app (a waist measured with a tape), for
/// `POST /apple-health/measurements`. Sent as it was typed, in the user's units: the server
/// converts it, and its answer has it in the kind's stored unit.
public struct NewMeasurement: Codable, Sendable, Equatable {
    public var kind: HealthMeasurementKind
    public var value: Double
    /// One of the kind's units (``HealthMeasurementKind/entryUnit(for:)``).
    public var unit: String
    public var measuredAt: Date

    public init(kind: HealthMeasurementKind, value: Double, unit: String, measuredAt: Date) {
        self.kind = kind
        self.value = value
        self.unit = unit
        self.measuredAt = measuredAt
    }

    private enum CodingKeys: String, CodingKey {
        case kind, value, unit
        case measuredAt = "measured_at"
    }

    /// The value in the kind's stored unit, as the server will work it out.
    public var storedValue: Double { kind.toStoredUnit(value: value, from: unit) }

    /// Why a measurement can't be added, in words to show.
    public struct Problem: LocalizedError, Equatable {
        public let message: String
        public var errorDescription: String? { message }
    }

    /// Checks it as the server will (`to_stored` and `_when` in its
    /// `app/services/apple_health.py`), so a slip of the finger is caught here, offline too,
    /// rather than refused later.
    public func validate(now: Date = .now) throws(Problem) {
        guard value.isFinite, kind.storedRange.contains(storedValue) else {
            let low = kind.fromStoredUnit(value: kind.storedRange.lowerBound, to: unit)
            let high = kind.fromStoredUnit(value: kind.storedRange.upperBound, to: unit)
            let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
            let suffix = unit == "count" ? "" : " \(unit)"
            throw Problem(message: "\(kind.label) must be from \(low.formatted(style)) to \(high.formatted(style))\(suffix).")
        }
        // The server allows a day, for a phone whose clock is ahead of its own.
        guard measuredAt <= now + 86400 else { throw Problem(message: "It can't be measured in the future.") }
    }

    /// The number typed in a field, in the phone's language ("81,5" where the comma is the
    /// decimal separator), or nil if it isn't one. Strict on purpose: read leniently, "81,5"
    /// typed where the comma groups thousands would be 815.
    public static func number(from text: String, locale: Locale = .current) -> Double? {
        let separator = locale.decimalSeparator ?? "."
        var plain = ""
        for character in text.trimmingCharacters(in: .whitespaces) {
            if let digit = character.wholeNumberValue, (0...9).contains(digit) {
                plain += String(digit)  // any script's digits, as its keypad types them
            } else if String(character) == separator, !plain.contains(".") {
                plain += "."
            } else {
                return nil
            }
        }
        return Double(plain)
    }
}

extension API {
    /// Adds one typed in, with its local id as its `client_id` (the server's 0.41.0): sent again
    /// after a lost answer, the server answers with the one it stored.
    static func addMeasurement(_ measurement: NewMeasurement, clientID: UUID) -> Endpoint<MeasurementDTO> {
        Endpoint(.post, "apple-health/measurements", json: WithClientID(body: measurement, clientID: clientID))
    }
}

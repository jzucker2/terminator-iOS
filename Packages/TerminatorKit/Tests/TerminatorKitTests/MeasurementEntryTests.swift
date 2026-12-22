import Foundation
import Testing
@testable import TerminatorKit

/// A measurement typed in: reading the number, and the checks the server makes too.
@Suite("Typing a measurement in")
struct MeasurementEntryTests {
    private func measurement(_ kind: HealthMeasurementKind, _ value: Double, _ unit: String, at date: Date = .now) -> NewMeasurement {
        NewMeasurement(kind: kind, value: value, unit: unit, measuredAt: date)
    }

    @Test(arguments: [("81.5", 81.5), (" 81 ", 81), (".5", 0.5)])
    func readsTheNumberTyped(text: String, expected: Double) {
        #expect(NewMeasurement.number(from: text, locale: Locale(identifier: "en_US")) == expected)
    }

    @Test func readsTheNumberAsThePhoneWritesIt() {
        #expect(NewMeasurement.number(from: "81,5", locale: Locale(identifier: "de_DE")) == 81.5)
        #expect(NewMeasurement.number(from: "٨١٫٥", locale: Locale(identifier: "ar_EG")) == 81.5)
        #expect(NewMeasurement.number(from: "81.5", locale: Locale(identifier: "de_DE")) == nil)
    }

    /// Never leniently: "81,5" where the comma groups thousands would be 815.
    @Test(arguments: ["81,5", "1.2.3", "", ".", "-3", "1e5", "abc"])
    func refusesWhatIsntANumber(text: String) {
        #expect(NewMeasurement.number(from: text, locale: Locale(identifier: "en_US")) == nil)
    }

    /// The server's `KINDS` (`app/models/apple_health.py`): `low` and `high`, copied as they are.
    @Test func theRangesAreTheServers() {
        let kinds: [String: ClosedRange<Double>] = [
            "weight": 1...650, "waist": 0.2...3, "body_fat": 0.01...0.8, "lean_body_mass": 1...400, "bmi": 5...150, "height": 0.3...2.8
        ]
        #expect(Dictionary(uniqueKeysWithValues: HealthMeasurementKind.allCases.map { ($0.rawValue, $0.storedRange) }) == kinds)
    }

    @Test func refusesWhatTheServerWould() throws {
        try measurement(.waist, 81.5, "cm").validate()
        try measurement(.bodyFat, 18, "%").validate()
        let refused = #expect(throws: NewMeasurement.Problem.self) { try measurement(.weight, 700, "kg").validate() }
        #expect(refused?.message.hasPrefix("Weight must be from 1 to 650 kg") == true)
        #expect(throws: NewMeasurement.Problem.self) { try measurement(.weight, .nan, "kg").validate() }
        #expect(throws: NewMeasurement.Problem.self) { try measurement(.weight, 70, "kg", at: .now + 2 * 86400).validate() }
    }

    /// The limits an error names are ones it takes, in either system's units.
    @Test(arguments: HealthMeasurementKind.allCases, UnitSystem.allCases)
    func theLimitsNamedAreTaken(kind: HealthMeasurementKind, system: UnitSystem) throws {
        let unit = kind.entryUnit(for: system)
        let range = kind.enterableRange(in: unit)
        try measurement(kind, range.lowerBound, unit).validate()
        try measurement(kind, range.upperBound, unit).validate()
        #expect(throws: NewMeasurement.Problem.self) { try measurement(kind, range.lowerBound - 0.1, unit).validate() }
        #expect(throws: NewMeasurement.Problem.self) { try measurement(kind, range.upperBound + 0.1, unit).validate() }
    }

    @Test func isSentAsTypedWithItsClientID() throws {
        let id = try #require(UUID(uuidString: "3F2B8C1D-6E4A-4F0B-9A7C-2D5E8F1A3B6C"))
        let at = Date(timeIntervalSince1970: 1_765_000_000)
        let endpoint = API.addMeasurement(measurement(.waist, 32.5, "in", at: at), clientID: id)
        let body = try #require(endpoint.body)
        let sent = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(sent["kind"] as? String == "waist")
        #expect(sent["value"] as? Double == 32.5)
        #expect(sent["unit"] as? String == "in")
        #expect(sent["measured_at"] as? String == at.formatted(.iso8601))
        #expect(sent["client_id"] as? String == id.uuidString)
    }
}

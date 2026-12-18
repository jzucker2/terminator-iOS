import Foundation
import Testing
@testable import TerminatorKit

/// A measurement's change against a week and a month ago, case by case: the server's
/// `tests/measurement_change_cases.json` (its 0.74.0), copied into `Resources/` as it is. The
/// server checks its `apple_health.change_over` against every case; this checks
/// `MeasurementChange.over`. When either side changes the rule, the cases go in the server's file
/// first and the file is copied here again. Never add a case only here.
@Suite("Changes over a week and a month, as the server works them out")
struct ServerMeasurementChangeTests {
    struct Cases: Decodable {
        struct Expected: Decodable {
            var amount: Double
            var percent: Double?
            var verdict: String?
            var days: Int
        }

        struct Case: Decodable, CustomTestStringConvertible {
            var note: String
            var kind: String
            var goal: String?
            var day: String
            var value: Double
            var earlier: [[Earlier]]
            var week: Expected?
            var month: Expected?

            var testDescription: String { note }
        }

        /// A `[day, value]` pair's item: a day or a value.
        enum Earlier: Decodable {
            case day(String), value(Double)

            init(from decoder: any Decoder) throws {
                let one = try decoder.singleValueContainer()
                if let day = try? one.decode(String.self) { self = .day(day) } else { self = .value(try one.decode(Double.self)) }
            }
        }

        var cases: [Case]
    }

    static let cases: [Cases.Case] = {
        // A test fails below if the file is missing or doesn't read: there are no cases then.
        guard let url = Bundle.module.url(forResource: "measurement_change_cases", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode(Cases.self, from: data).cases) ?? []
    }()

    /// An `earlier` item that isn't `[day, value]`: the file's shape changed.
    struct NotAPair: Error {}

    /// The kinds' `keep_within` (the server's `GET /apple-health/kinds`), for the `keep` cases.
    static let keepWithin: [HealthMeasurementKind: Double] = [.waist: 0.01]

    @Test func theServersCasesAreThere() {
        #expect(Self.cases.count >= 13)
    }

    @Test("Each is worked out as the server's change_over does", arguments: cases)
    func worksOutAsTheServer(_ example: Cases.Case) throws {
        let kind = try #require(HealthMeasurementKind(rawValue: example.kind))
        let day = try #require(DayKey(rawValue: example.day))
        let earlier = try example.earlier.map { pair in
            guard pair.count == 2, case let .day(day) = pair[0], case let .value(value) = pair[1], let key = DayKey(rawValue: day) else {
                throw NotAPair()
            }
            return MeasurementChange.Earlier(day: key, value: value)
        }
        let goal = try example.goal.map { try #require(MeasurementGoal(rawValue: $0)) }
        for (back, expected) in [(MeasurementChange.Lookback.week, example.week), (.month, example.month)] {
            let found = MeasurementChange.over(
                back, of: .init(day: day, value: example.value), earlier: earlier, kind: kind, system: .metric,
                goal: goal, keepWithin: Self.keepWithin[kind]
            )
            guard let expected else {
                #expect(found == nil, "\(back.days) days back")
                continue
            }
            let over = try #require(found, "\(back.days) days back")
            #expect(abs(over.stored - expected.amount) < 1e-6)
            switch (over.percent, expected.percent) {
            case let (got?, want?): #expect(abs(got - want) < 1e-6)
            case (nil, nil): break
            default: Issue.record("percent \(String(describing: over.percent)), expected \(String(describing: expected.percent))")
            }
            #expect(over.change.verdict.map { $0 == .toward ? "toward" : "away" } == expected.verdict)
            #expect(over.days == expected.days)
        }
    }
}

@Suite("A change over a week and a month, shown")
struct MeasurementChangeOverTests {
    let locale = Locale(identifier: "en_US")
    let day = DayKey(rawValue: "2026-12-18")!

    @Test func itSaysHowFarBackOnlyAfterAGap() throws {
        let exact = try #require(MeasurementChange.over(
            .week, of: .init(day: day, value: 79.2), earlier: [.init(day: DayKey(rawValue: "2026-12-11")!, value: 80.0)],
            kind: .weight, system: .metric, goal: .lose
        ))
        #expect(exact.text(kind: .weight, system: .metric, locale: locale) == "▼ 0.8 kg · 1%")
        #expect(exact.spoken(.week, kind: .weight, system: .metric, locale: locale) == "Down 0.8 kg, 1%, over a week, toward your goal")

        let gap = try #require(MeasurementChange.over(
            .week, of: .init(day: day, value: 79.2), earlier: [.init(day: DayKey(rawValue: "2026-12-09")!, value: 80.0)],
            kind: .weight, system: .metric, goal: .lose
        ))
        #expect(gap.text(kind: .weight, system: .metric, locale: locale) == "▼ 0.8 kg · 1% in 9 days")
        #expect(gap.spoken(.week, kind: .weight, system: .metric, locale: locale) == "Down 0.8 kg, 1%, over 9 days, toward your goal")
    }

    @Test func noChangeSaysSo() throws {
        let same = try #require(MeasurementChange.over(
            .month, of: .init(day: day, value: 80.0), earlier: [.init(day: DayKey(rawValue: "2026-11-18")!, value: 80.0)],
            kind: .weight, system: .metric
        ))
        #expect(same.text(kind: .weight, system: .metric, locale: locale) == "No change")
        #expect(same.spoken(.month, kind: .weight, system: .metric, locale: locale) == "No change over a month")
    }

    /// Days by the date alone: a clock change between them makes no day more or less.
    @Test func daysAcrossAClockChangeAreWholeDays() throws {
        let over = try #require(MeasurementChange.over(
            .month, of: .init(day: DayKey(rawValue: "2026-11-20")!, value: 80.0),
            earlier: [.init(day: DayKey(rawValue: "2026-10-21")!, value: 81.0)],
            kind: .weight, system: .metric
        ))
        #expect(over.days == 30)
    }
}

import Foundation
import Testing
@testable import TerminatorKit

@Suite("A measurement's change since the one before")
struct MeasurementChangeTests {
    let locale = Locale(identifier: "en_US")

    @Test func aWeightDownShowsTheAmountAndThePercentage() {
        let change = MeasurementChange(from: 80.0, to: 79.6, kind: .weight, system: .metric)
        #expect(change.direction == .down)
        #expect(change.text(kind: .weight, system: .metric, locale: locale) == "▼ 0.4 kg · 0.5%")
        #expect(change.spoken(kind: .weight, system: .metric, locale: locale) == "Down 0.4 kg, 0.5%, since the one before")
    }

    @Test func itsShownInTheUsersUnits() {
        // 4 kg is 8.8 lb; the percentage doesn't depend on the units.
        let change = MeasurementChange(from: 80.0, to: 84.0, kind: .weight, system: .imperial)
        #expect(change.text(kind: .weight, system: .imperial, locale: locale) == "▲ 8.8 lb · 5%")
        let waist = MeasurementChange(from: 0.90, to: 0.88, kind: .waist, system: .metric)
        #expect(waist.text(kind: .waist, system: .metric, locale: locale) == "▼ 2 cm · 2.2%")
    }

    @Test func bodyFatIsAlreadyAPercentageSoItHasNoSecondOne() {
        let change = MeasurementChange(from: 0.20, to: 0.195, kind: .bodyFat, system: .metric)
        #expect(change.fraction == nil)
        #expect(change.text(kind: .bodyFat, system: .metric, locale: locale) == "▼ 0.5 %")
    }

    @Test func whatRoundsToNothingIsNoChange() {
        let change = MeasurementChange(from: 80.0, to: 80.04, kind: .weight, system: .metric)
        #expect(change.direction == .none)
        #expect(change.text(kind: .weight, system: .metric, locale: locale) == "No change")
        #expect(change.spoken(kind: .weight, system: .metric, locale: locale) == "No change since the one before")
    }

    /// The rows show one decimal each: the change agrees with what they show, not with the
    /// values behind them.
    @Test func theChangeAgreesWithTheValuesAsShown() {
        // "80" then "80.1": 0.02 apart, but shown 0.1 apart.
        let apart = MeasurementChange(from: 80.04, to: 80.06, kind: .weight, system: .metric)
        #expect(apart.text(kind: .weight, system: .metric, locale: locale) == "▲ 0.1 kg · 0.1%")
        // "80.1" both times: 0.08 apart, but shown the same.
        let same = MeasurementChange(from: 80.06, to: 80.14, kind: .weight, system: .metric)
        #expect(same.direction == .none)
    }

    /// Two taken at the same moment are each compared with the one before both.
    @Test func theOneBeforeIsStrictlyEarlier() {
        let noon = Date(timeIntervalSince1970: 1_800_000_000)
        let dates = [noon, noon, noon.addingTimeInterval(-86_400), noon.addingTimeInterval(-172_800)]  // newest first
        #expect(MeasurementChange.previousIndex(of: 0, in: dates) == 2)
        #expect(MeasurementChange.previousIndex(of: 1, in: dates) == 2)
        #expect(MeasurementChange.previousIndex(of: 2, in: dates) == 3)
        #expect(MeasurementChange.previousIndex(of: 3, in: dates) == nil)  // the first one
        #expect(MeasurementChange.previousIndex(of: 4, in: dates) == nil)
    }

    @Test func aChangeFromNothingHasNoPercentage() {
        let change = MeasurementChange(from: 0, to: 22, kind: .bmi, system: .metric)
        #expect(change.fraction == nil)
        #expect(change.text(kind: .bmi, system: .metric, locale: locale) == "▲ 22")
    }
}

@Suite("A Strava sync's progress")
struct StravaSyncProgressTests {
    @Test("Each of the server's job states", arguments: [
        ("queued", StravaSyncProgress.waiting), ("deferred", .waiting), ("scheduled", .waiting),
        ("started", .running), ("finished", .finished), ("failed", .failed),
        ("stopped", .stopped), ("canceled", .stopped)
    ])
    func fromTheJobsState(_ status: String, _ progress: StravaSyncProgress) {
        #expect(StravaSyncProgress(status: status) == progress)
    }

    @Test func onlyWaitingAndRunningAreAskedAgain() {
        #expect(!StravaSyncProgress.waiting.isOver)
        #expect(!StravaSyncProgress.running.isOver)
        let over: [StravaSyncProgress] = [.finished, .failed, .stopped, .gone]
        #expect(over.allSatisfy { $0.isOver })
    }
}

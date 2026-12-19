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

    /// The server's web app: body fat's change in points, then its share of the one before.
    @Test func bodyFatChangesInPoints() {
        let change = MeasurementChange(from: 0.20, to: 0.195, kind: .bodyFat, system: .metric)
        #expect(change.text(kind: .bodyFat, system: .metric, locale: locale) == "▼ 0.5 pts · 2.5%")
    }

    @Test func whatRoundsToNothingIsNoChange() {
        let change = MeasurementChange(from: 80.0, to: 80.04, kind: .weight, system: .metric)
        #expect(change.direction == .none)
        #expect(change.fraction == nil)
        #expect(change.text(kind: .weight, system: .metric, locale: locale) == "No change")
        #expect(change.spoken(kind: .weight, system: .metric, locale: locale) == "No change since the one before")
    }

    /// As the server: from the values as stored, before they're rounded for showing.
    @Test func itsWorkedOutFromTheStoredValues() {
        // Shown "80" then "80.1", but 0.02 apart: too small to show.
        let close = MeasurementChange(from: 80.04, to: 80.06, kind: .weight, system: .metric)
        #expect(close.direction == .none)
        // Shown "80.1" both times, but 0.08 apart: a change of 0.1.
        let apart = MeasurementChange(from: 80.06, to: 80.14, kind: .weight, system: .metric)
        #expect(apart.text(kind: .weight, system: .metric, locale: locale) == "▲ 0.1 kg · 0.1%")
    }

    @Test func aChangeFromNothingHasNoPercentage() {
        let change = MeasurementChange(from: 0, to: 22, kind: .bmi, system: .metric)
        #expect(change.fraction == nil)
        #expect(change.text(kind: .bmi, system: .metric, locale: locale) == "▲ 22")
    }

    /// The server's order: newest first, then by its id; so of two at the same moment, the one
    /// listed second is the one before the other.
    @Test func theListIsInTheServersOrder() {
        let noon = Date(timeIntervalSince1970: 1_800_000_000)
        let low = UUID(uuidString: "0A000000-0000-4000-8000-000000000000")!
        let high = UUID(uuidString: "B0000000-0000-4000-8000-000000000000")!
        let local = UUID()
        let places = [
            MeasurementChange.Place(date: noon - 86_400, remoteID: UUID(), localID: UUID()),
            MeasurementChange.Place(date: noon, remoteID: nil, localID: local),
            MeasurementChange.Place(date: noon, remoteID: high, localID: UUID()),
            MeasurementChange.Place(date: noon, remoteID: low, localID: UUID())
        ]
        let sorted = places.sorted(by: MeasurementChange.listOrder)
        #expect(sorted.map(\.remoteID).prefix(2) == [low, high])
        #expect(sorted[2].localID == local)  // not on the server yet: after those that are
        #expect(sorted[3].date == noon - 86_400)
    }
}

@Suite("A measurement's change against the user's goal")
struct MeasurementGoalTests {
    let locale = Locale(identifier: "en_US")

    @Test("Lose and gain go by the way it moved", arguments: [
        (MeasurementGoal.lose, 79.6, MeasurementChange.Verdict.toward), (.lose, 80.4, .away),
        (.gain, 80.4, .toward), (.gain, 79.6, .away)
    ])
    func loseAndGain(_ goal: MeasurementGoal, _ now: Double, _ verdict: MeasurementChange.Verdict) {
        #expect(MeasurementChange(from: 80, to: now, kind: .weight, system: .metric, goal: goal).verdict == verdict)
    }

    /// Never a rise or a fall nobody can see.
    @Test func noChangeShownIsNeitherForLoseOrGain() {
        #expect(MeasurementChange(from: 80, to: 80.02, kind: .weight, system: .metric, goal: .lose).verdict == nil)
        #expect(MeasurementChange(from: 80, to: 80, kind: .weight, system: .metric, goal: .gain).verdict == nil)
    }

    @Test func keepCountsASmallChangeEitherWayAsKept() {
        func verdict(_ now: Double, within: Double? = 0.5) -> MeasurementChange.Verdict? {
            MeasurementChange(from: 80, to: now, kind: .weight, system: .metric, goal: .keep, keepWithin: within).verdict
        }
        #expect(verdict(80.5) == .toward)  // exactly at it counts
        #expect(verdict(79.5) == .toward)
        #expect(verdict(80) == .toward)  // no change is kept
        #expect(verdict(80.6) == .away)
        #expect(verdict(79.4) == .away)
        #expect(verdict(80.1, within: nil) == nil)  // until the server has said how much
    }

    @Test func noGoalIsNeither() {
        #expect(MeasurementChange(from: 80, to: 82, kind: .weight, system: .metric).verdict == nil)
    }

    @Test func itsSaidInWordsToo() {
        let down = MeasurementChange(from: 80, to: 79.6, kind: .weight, system: .metric, goal: .lose)
        #expect(down.spoken(kind: .weight, system: .metric, locale: locale) == "Down 0.4 kg, 0.5%, since the one before, toward your goal")
        let kept = MeasurementChange(from: 80, to: 80, kind: .weight, system: .metric, goal: .keep, keepWithin: 0.5)
        #expect(kept.spoken(kind: .weight, system: .metric, locale: locale) == "No change since the one before, toward your goal")
    }

    @Test func goalsTheAppDoesntKnowAreLeftOut() {
        let goals = MeasurementGoal.byKind(["weight": "lose", "waist": "shrink", "hip": "keep"])
        #expect(goals == [.weight: .lose])
    }

    /// `null` removes a goal; the server merges the rest.
    @Test func aChangeOfGoalsIsSentWithNullForNone() throws {
        var update = PreferencesUpdate()
        update.measurementGoals = MeasurementGoalChanges([.weight: .lose, .waist: nil])
        let body = try JSONCoding.makeEncoder().encode(update)
        #expect(String(data: body, encoding: .utf8) == #"{"measurement_goals":{"waist":null,"weight":"lose"}}"#)
        // Kept in the outbox as JSON: a removal must come back a removal, not be dropped.
        let back = try JSONCoding.makeDecoder().decode(PreferencesUpdate.self, from: body)
        #expect(back == update)
        // Queued a kind at a time, so a later change to one replaces only its own.
        #expect(update.parts.map(\.fieldNames) == ["measurement_goals.weight", "measurement_goals.waist"])
        #expect(PreferenceGroup.measurementGoals.waits(amongKeys: ["preferences:measurement_goals.waist"]))
        #expect(!PreferenceGroup.general.waits(amongKeys: ["preferences:measurement_goals.waist"]))
    }

    @Test func keepLimitsAreRememberedOnThePhone() throws {
        let defaults = try #require(UserDefaults(suiteName: "MeasurementGoalTests"))
        defer { defaults.removePersistentDomain(forName: "MeasurementGoalTests") }
        let limits = MeasurementKeepLimits(kinds: [
            MeasurementKindDTO(kind: "weight", keepWithin: 0.5), MeasurementKindDTO(kind: "hip", keepWithin: 0.01)
        ])
        #expect(limits.byKind == [.weight: 0.5])
        limits.save(in: defaults)
        #expect(MeasurementKeepLimits.saved(in: defaults) == limits)
        MeasurementKeepLimits.forget(in: defaults)
        #expect(MeasurementKeepLimits.saved(in: defaults).byKind.isEmpty)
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

@Suite("What Apple Health sends")
struct HealthSyncChoicesTests {
    @Test func everythingIsSentUntilSwitchedOff() {
        let choices = HealthSyncChoices()
        #expect(choices.sending == [.measurements, .dailyTotals])
        #expect(choices.sendsAnything)
    }

    @Test func offAsAWholeNothingIsSentButEachGroupKeepsItsSwitch() {
        var choices = HealthSyncChoices()
        choices.set(.dailyTotals, on: false)
        choices.isOn = false
        #expect(choices.sending.isEmpty)
        #expect(!choices.sendsAnything)
        #expect(choices.isSwitchedOn(.measurements))  // shown as it was, for when it's back on
        choices.isOn = true
        #expect(choices.sending == [.measurements])
    }

    @Test func eachGroupReadsItsOwnTypes() {
        #expect(HealthSyncGroup.measurements.healthKitIdentifiers.contains("HKQuantityTypeIdentifierBodyMass"))
        #expect(!HealthSyncGroup.measurements.healthKitIdentifiers.contains("HKQuantityTypeIdentifierStepCount"))
        #expect(HealthSyncGroup.dailyTotals.healthKitIdentifiers.contains("HKQuantityTypeIdentifierStepCount"))
        #expect(HealthSyncKind.runningSteps.readsWorkouts)  // the steps inside runs
        #expect(HealthSyncKind.runningSteps.healthKitIdentifiers.isEmpty)
        #expect(HealthSyncGroup.measurements.kinds.allSatisfy { !$0.readsWorkouts })
    }

    @Test func eachKindHasItsOwnSwitch() {
        var choices = HealthSyncChoices()
        choices.set(.measurement(.bodyFat), on: false)
        #expect(!choices.sends(.measurement(.bodyFat)))
        #expect(choices.sends(.measurement(.weight)))
        #expect(choices.sending == [.measurements, .dailyTotals])
        // A group's switch off covers its kinds, which keep their own.
        choices.set(.measurements, on: false)
        #expect(!choices.sends(.measurement(.weight)))
        #expect(choices.isSwitchedOn(.measurement(.weight)))
        // Every kind in a group off: the group sends nothing.
        choices = HealthSyncChoices(kindsOff: Set(HealthSyncGroup.measurements.kinds))
        #expect(choices.sending == [.dailyTotals])
    }

    @Test func runningStepsGoOnlyWithSteps() {
        var choices = HealthSyncChoices()
        choices.set(HealthSyncKind.steps, on: false)
        #expect(!choices.sends(HealthSyncKind.runningSteps))
        #expect(!choices.mayChooseRunningSteps)
        #expect(choices.isSwitchedOn(HealthSyncKind.runningSteps))  // back with steps
        choices.set(HealthSyncKind.steps, on: true)
        #expect(choices.sends(HealthSyncKind.runningSteps))
    }

    @Test func automaticAndBackgroundUploads() {
        var choices = HealthSyncChoices()
        #expect(choices.watches && choices.wakesApp)
        choices.uploadsInBackground = false
        #expect(choices.watches && !choices.wakesApp)  // still sent while the app runs
        choices.uploadsInBackground = true
        choices.uploadsAutomatically = false
        #expect(!choices.watches && !choices.wakesApp)  // background is under automatic
        #expect(choices.sendsAnything)  // Send now still sends
    }

    @Test func aKindsSavedNameIsTheServers() {
        #expect(HealthSyncKind.allCases.map(\.rawValue).count == Set(HealthSyncKind.allCases.map(\.rawValue)).count)
        #expect(HealthSyncKind(rawValue: "body_fat") == .measurement(.bodyFat))
        #expect(HealthSyncKind(rawValue: "running_steps") == HealthSyncKind.runningSteps)
        #expect(HealthSyncKind(rawValue: "sleep") == nil)
    }

    @Test func theyreRememberedOnThePhone() throws {
        let defaults = try #require(UserDefaults(suiteName: "HealthSyncChoicesTests"))
        defer { defaults.removePersistentDomain(forName: "HealthSyncChoicesTests") }
        #expect(HealthSyncChoices.saved(in: defaults) == HealthSyncChoices())  // on until changed
        let choices = HealthSyncChoices(
            isOn: false, groupsOff: [.measurements], kindsOff: [.daily(.flightsClimbed)],
            uploadsAutomatically: false, uploadsInBackground: false
        )
        choices.save(in: defaults)
        #expect(HealthSyncChoices.saved(in: defaults) == choices)
    }
}

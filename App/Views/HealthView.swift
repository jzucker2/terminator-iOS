import SwiftData
import SwiftUI
import TerminatorKit

struct HealthView: View {
    @Environment(AppModel.self) private var model
    @Query(filter: CachedMeasurement.visible, sort: \CachedMeasurement.measuredAt, order: .reverse)
    private var measurements: [CachedMeasurement]
    @Query(filter: CachedDay.visible, sort: \CachedDay.date, order: .reverse)
    private var days: [CachedDay]
    @Query private var profiles: [CachedProfile]
    @Query private var pending: [PendingOperation]
    @State private var error: String?
    @State private var isAdding = false

    private var profile: CachedProfile? { profiles.first }
    private var units: UnitSystem { profile?.unitSystem ?? .metric }

    /// One kind's measurements in the server's order (``MeasurementChange/listOrder(_:_:)``):
    /// each one's change is against the next.
    private func rows(of kind: HealthMeasurementKind) -> [CachedMeasurement] {
        measurements.filter { $0.kind == kind.rawValue }.sorted { MeasurementChange.listOrder($0.place, $1.place) }
    }

    private var kindsWithData: [HealthMeasurementKind] {
        HealthMeasurementKind.allCases.filter { kind in measurements.contains { $0.kind == kind.rawValue } }
    }

    var body: some View {
        NavigationStack {
            List {
                if let health = model.health, !health.isConnected {
                    Section {
                        Button("Connect Apple Health", systemImage: "heart.circle") {
                            Task {
                                do { try await model.connectHealth() } catch { self.error = error.localizedDescription }
                            }
                        }
                    } footer: {
                        Text("Sends your weight, body measurements and daily steps to your server, "
                            + "in the background as Health gets them.")
                    }
                }

                if let error {
                    Text(error).foregroundStyle(.red)
                }

                if !days.isEmpty {
                    Section {
                        ForEach(days.prefix(14)) { day in
                            DayRow(day: day, units: units, goal: profile?.dailyStepGoal)
                                .todayHighlight(day.date)
                        }
                        .onDelete { offsets in
                            let keys = offsets.compactMap { DayKey(rawValue: Array(days.prefix(14))[$0].dayKey) }
                            Task { for key in keys { try? await model.deleteDay(key) } }
                        }
                    } header: {
                        ChartHeader(title: "Daily totals", id: "days") { DailyTotalsChartView() }
                    }
                }

                ForEach(kindsWithData) { kind in
                    Section {
                        let rows = rows(of: kind)
                        ForEach(Array(rows.prefix(10).enumerated()), id: \.element.localID) { index, measurement in
                            MeasurementRow(
                                measurement: measurement, earlier: rows[(index + 1)...],
                                kind: kind, units: units, goal: profile?.measurementGoals[kind], keepWithin: model.keepLimits[kind]
                            )
                                .todayHighlight(measurement.measuredAt)
                        }
                        .onDelete { offsets in
                            let ids = offsets.map { Array(rows.prefix(10))[$0].localID }
                            Task { for id in ids { try? await model.deleteMeasurement(localID: id) } }
                        }
                    } header: {
                        ChartHeader(title: kind.label, id: kind.rawValue) { MeasurementChartView(kind: kind) }
                    }
                }
            }
            .accessibilityIdentifier("health.list")
            .overlay {
                if measurements.isEmpty && days.isEmpty {
                    ContentUnavailableView(
                        "No health data yet", systemImage: "heart.text.square",
                        description: Text("Connect Apple Health to send your measurements and daily totals, or add a measurement with +.")
                    )
                }
            }
            .refreshable {
                // Sends what's new in Health first (if it's on), then pulls everything, as pull
                // to refresh does on every tab.
                if model.health?.isConnected == true {
                    await model.uploadHealth()
                }
                await model.refresh(everything: true)
            }
            .navigationTitle("Health")
            .toolbar {
                OpenOnServerLink(page: .measurements)
                Button("Add a measurement", systemImage: "plus") { isAdding = true }
                    .accessibilityIdentifier("health.add")
            }
            .sheet(isPresented: $isAdding) { AddMeasurementSheet(units: units) }
            .safeAreaInset(edge: .bottom) { SyncStatusBanner(pending: pending) }
        }
    }
}

struct DayRow: View {
    let day: CachedDay
    let units: UnitSystem
    let goal: Int?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(DisplayFormat.day(day.date, format: .dateTime.weekday(.wide).month().day()))
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let steps = day.steps {
                HStack(spacing: 4) {
                    if let goal, goal > 0, steps >= goal {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                            .accessibilityLabel("Met your step goal")
                    }
                    Text("\(steps.formatted()) steps")
                        .monospacedDigit()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var details: String {
        var parts: [String] = []
        if let meters = day.distanceMeters {
            parts.append(DisplayFormat.distance(meters: meters, system: units))
        }
        if let running = day.runningSteps, running > 0 {
            parts.append("\(running.formatted()) running")
        }
        if let kcal = day.activeEnergyKcal {
            parts.append("\(Int(kcal)) kcal")
        }
        return parts.joined(separator: " · ")
    }
}

struct MeasurementRow: View {
    let measurement: CachedMeasurement
    /// The ones before it of the same kind, in the list's order (newest first): the first is the
    /// one before, for its change, and the rest are for its change over a week and a month.
    let earlier: ArraySlice<CachedMeasurement>
    let kind: HealthMeasurementKind
    let units: UnitSystem
    /// The user's goal for the kind, which colours the change; nil: none.
    let goal: MeasurementGoal?
    /// How much counts as kept, for a `keep` goal; nil until the server has said.
    let keepWithin: Double?

    private var change: MeasurementChange? {
        earlier.first.map {
            MeasurementChange(from: $0.value, to: measurement.value, kind: kind, system: units, goal: goal, keepWithin: keepWithin)
        }
    }

    /// Against about a week and a month ago, by days in the phone's time zone, as each row's day
    /// is shown (the server's rule, `MeasurementChange.over`).
    private func over(_ back: MeasurementChange.Lookback) -> MeasurementChange.Over? {
        MeasurementChange.over(
            back, of: MeasurementChange.Earlier(day: DayKey(date: measurement.measuredAt), value: measurement.value),
            earlier: earlier.lazy.map { MeasurementChange.Earlier(day: DayKey(date: $0.measuredAt), value: $0.value) },
            kind: kind, system: units, goal: goal, keepWithin: keepWithin
        )
    }

    /// A change over a week or a month, with the name the row gives it.
    private struct OverTime {
        let name: String
        let back: MeasurementChange.Lookback
        let over: MeasurementChange.Over
    }

    private var overTime: [OverTime] {
        [("Week", MeasurementChange.Lookback.week), ("Month", .month)].compactMap { name, back in
            over(back).map { OverTime(name: name, back: back, over: $0) }
        }
    }

    /// Green toward the goal, red away from it, as the server's web app; grey without one. Never
    /// by colour alone: the arrow and numbers say how it moved, VoiceOver which way that is.
    private func colour(_ verdict: MeasurementChange.Verdict?) -> Color {
        switch verdict {
        case .toward: .green
        case .away: .red
        case nil: .secondary
        }
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(kind.formatted(storedValue: measurement.value, system: units))
                        .font(.body.monospacedDigit())
                    if let change {
                        // Which way that is, in words too, as the server's web app says it.
                        Text(change.text(kind: kind, system: units) + (change.verdict.map { " · \($0.words)" } ?? ""))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(colour(change.verdict))
                            .accessibilityLabel(change.spoken(kind: kind, system: units))
                            .accessibilityIdentifier("health.measurement.change")
                    }
                }
                let overTime = overTime
                if !overTime.isEmpty {
                    // Daily weigh-ins wobble: a week and a month back say more, as the web app's
                    // "Over a week" and "Over a month" do.
                    HStack(spacing: 12) {
                        ForEach(overTime, id: \.name) { item in
                            Text("\(item.name) \(item.over.text(kind: kind, system: units))")
                                .foregroundStyle(colour(item.over.change.verdict))
                                .accessibilityLabel(item.over.spoken(item.back, kind: kind, system: units))
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .accessibilityIdentifier("health.measurement.overTime")
                }
                Text(source)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            NotSentIcon(state: measurement.syncState)
            Text(DisplayFormat.day(measurement.measuredAt, format: .dateTime.year().month(.abbreviated).day()))
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var source: String {
        if measurement.source == "manual" { return "Added by hand" }
        if let name = measurement.sourceName { return "\(name), via Apple Health" }
        return "Apple Health"
    }
}

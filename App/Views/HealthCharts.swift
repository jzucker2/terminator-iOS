import Charts
import SwiftData
import SwiftUI
import TerminatorKit

/// A Health section's header with a link to its chart, as Health's sections show it.
struct ChartHeader<Destination: View>: View {
    let title: String
    let id: String
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            NavigationLink(destination: destination) {
                Label("Chart", systemImage: "chart.xyaxis.line")
                    .font(.footnote)
            }
            .textCase(nil)
            .accessibilityIdentifier("health.chart.\(id)")
        }
    }
}

/// Under the range picker: on "All", how reading the rest of the history from the server is
/// going (the cache keeps only the newest, until "All" has read the rest once).
private struct HistoryFooter: View {
    let read: HistoryRead?

    var body: some View {
        switch read {
        case .reading: Text("Reading the rest from the server…")
        case .failed(let message): Text(message)
        case .done, nil: Text("All of it, kept on this phone once read.")
        }
    }
}

/// The range picker every chart has, above it.
private struct RangePicker: View {
    @Binding var range: ChartRange

    var body: some View {
        Picker("Range", selection: $range) {
            ForEach(ChartRange.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("chart.range")
    }
}

/// One kind of measurement over time, from the cache, so it shows offline. "All" reads the rest
/// of its history into the cache first (the server's 0.73.0).
struct MeasurementChartView: View {
    let kind: HealthMeasurementKind
    @Environment(AppModel.self) private var model
    @Query(filter: CachedMeasurement.visible, sort: \CachedMeasurement.measuredAt) private var measurements: [CachedMeasurement]
    @Query private var profiles: [CachedProfile]
    @State private var range = ChartRange.threeMonths

    private var units: UnitSystem { profiles.first?.unitSystem ?? .metric }

    private var points: [ChartPoint] {
        let values = measurements.filter { $0.kind == kind.rawValue }.map { (date: $0.measuredAt, storedValue: $0.value) }
        return HealthChart.points(values, kind: kind, system: units, range: range, now: .now)
    }

    var body: some View {
        let points = points
        List {
            Section {
                RangePicker(range: $range)
            } footer: {
                if range == .all { HistoryFooter(read: model.historyReads[kind.rawValue]) }
            }
            if points.isEmpty {
                ContentUnavailableView("Nothing in this range", systemImage: "chart.xyaxis.line")
            } else {
                Section {
                    chart(points).frame(height: 240).padding(.vertical, 8)
                }
                Section {
                    if let last = points.last {
                        LabeledContent("Latest", value: kind.formatted(displayValue: last.value, system: units))
                    }
                    if let change = HealthChart.change(points) {
                        LabeledContent("Change", value: signed(change))
                    }
                }
            }
        }
        .navigationTitle(kind.label)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: range) {
            // Apart from the view's task, so changing the range doesn't stop a read half done.
            if range == .all { Task { await model.readHistory(of: kind) } }
        }
    }

    private func chart(_ points: [ChartPoint]) -> some View {
        Chart(points) { point in
            LineMark(x: .value("Date", point.date), y: .value(kind.label, point.value))
                .interpolationMethod(.monotone)
            if points.count <= 60 {
                PointMark(x: .value("Date", point.date), y: .value(kind.label, point.value))
                    .symbolSize(20)
            }
        }
        // A weight's change is small beside the weight itself: start the axis near the values.
        .chartYScale(domain: .automatic(includesZero: false))
        .accessibilityIdentifier("health.chart")
    }

    /// "+1.2 kg", "−0.4 in", "No change".
    private func signed(_ change: Double) -> String {
        if HealthChart.isNoChange(change) { return "No change" }
        return (change > 0 ? "+" : "−") + kind.formatted(displayValue: abs(change), system: units)
    }
}

/// A daily total over time: steps, distance, flights or energy, as bars, with the step goal.
/// "All" reads every day's totals into the cache first.
struct DailyTotalsChartView: View {
    @Environment(AppModel.self) private var model
    @Query(filter: CachedDay.visible, sort: \CachedDay.date) private var days: [CachedDay]
    @Query private var profiles: [CachedProfile]
    @State private var kind = DailyChartKind.steps
    @State private var range = ChartRange.month

    private var units: UnitSystem { profiles.first?.unitSystem ?? .metric }
    private var goal: Int? { profiles.first?.dailyStepGoal.flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        let points = HealthChart.points(days.map { $0.totals() }, kind: kind, system: units, range: range, now: .now)
        List {
            Section {
                Picker("Show", selection: $kind) {
                    ForEach(DailyChartKind.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("chart.kind")
                RangePicker(range: $range)
            } footer: {
                if range == .all { HistoryFooter(read: model.historyReads["days"]) }
            }
            if points.isEmpty {
                ContentUnavailableView("Nothing in this range", systemImage: "chart.bar")
            } else {
                Section {
                    chart(points).frame(height: 240).padding(.vertical, 8)
                }
                Section {
                    if let average = HealthChart.average(points) {
                        LabeledContent("Daily average", value: kind.formatted(average, system: units))
                    }
                    if kind == .steps, let goal {
                        LabeledContent("Your goal (dashed line)", value: "\(goal.formatted()) steps")
                        LabeledContent(
                            "Met your goal", value: "\(HealthChart.daysMeeting(goal, in: points)) of \(points.count) days"
                        )
                    }
                }
            }
        }
        .navigationTitle("Daily totals")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: range) {
            if range == .all { Task { await model.readHistory(of: nil) } }
        }
    }

    private func chart(_ points: [ChartPoint]) -> some View {
        Chart {
            ForEach(points) { point in
                BarMark(x: .value("Day", point.date, unit: .day), y: .value(kind.label, point.value))
                    .foregroundStyle(barColor(point))
            }
            if kind == .steps, let goal {
                RuleMark(y: .value("Goal", goal))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("health.chart")
    }

    /// A day that met the step goal in green, and the rest grey rather than red: a day short of it
    /// isn't an error. The summary says how many met it in words too.
    private func barColor(_ point: ChartPoint) -> Color {
        guard kind == .steps, let goal else { return .accentColor }
        return point.value >= Double(goal) ? .green : .gray
    }
}

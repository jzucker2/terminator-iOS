import Charts
import SwiftUI
import TerminatorKit

/// Totals of the activities Activities' filter shows, per week, month or year
/// (`GET /activities/totals`), as a bar chart of distance, time, elevation or count, optionally
/// split by sport. Read from the server as it shows: it sums every activity, not just the newest
/// cached ones, so it's online only.
struct ActivityTotalsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let filter: ActivityFilter
    let units: UnitSystem
    @State private var period = ActivityTotalsDTO.Period.week
    @State private var measure = Measure.distance
    @State private var bySport = false
    @State private var totals: ActivityTotalsDTO?
    @State private var error: String?
    /// Counts the reads started: only the latest one's answer is shown.
    @State private var reads = 0

    /// What a read depends on: a new one starts when any changes.
    private struct Request: Equatable {
        var period: ActivityTotalsDTO.Period
        var bySport: Bool
    }

    enum Measure: String, CaseIterable, Identifiable {
        case distance = "Distance", time = "Time", elevation = "Elevation", count = "Activities"

        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Period", selection: $period) {
                        Text("Weeks").tag(ActivityTotalsDTO.Period.week)
                        Text("Months").tag(ActivityTotalsDTO.Period.month)
                        Text("Years").tag(ActivityTotalsDTO.Period.year)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("totals.period")
                    Picker("Show", selection: $measure) {
                        ForEach(Measure.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("By sport", isOn: $bySport)
                        .accessibilityIdentifier("totals.bySport")
                } footer: {
                    if !filter.isEmpty { Text("Only what Activities' filter shows.") }
                }
                content
            }
            .navigationTitle("Totals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { OpenOnServerLink(page: .totals) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .refreshable { await load(Request(period: period, bySport: bySport)) }
            .task(id: Request(period: period, bySport: bySport)) { await load(Request(period: period, bySport: bySport)) }
        }
    }

    @ViewBuilder private var content: some View {
        if let totals {
            if totals.buckets.isEmpty {
                ContentUnavailableView("Nothing to add up", systemImage: "chart.bar", description: Text(
                    filter.isEmpty ? "No activities yet." : "No activities match Activities' filter."
                ))
            } else {
                Section {
                    chart(totals)
                        .frame(height: 220)
                        .accessibilityIdentifier("totals.chart")
                } header: {
                    Text(summary(totals.total)).textCase(nil)
                } footer: {
                    // Garmin asks totals built from its devices' data to name them.
                    if !totals.garminDevices.isEmpty { Text(totals.garminDevices.joined(separator: ", ")) }
                }
                Section {
                    ForEach(totals.periods.reversed(), id: \.start) { row in
                        LabeledContent(Self.periodTitle(row.start, period: totals.period), value: value(row.sums))
                    }
                }
            }
        } else if let error {
            ContentUnavailableView("Can't show the totals", systemImage: "wifi.slash", description: Text(error))
        } else {
            ProgressView().frame(maxWidth: .infinity)
        }
    }

    private func chart(_ totals: ActivityTotalsDTO) -> some View {
        // The server's weeks, not the locale's: each bar in the week its rows below say.
        let calendar = totals.calendar()
        return Chart(totals.buckets, id: \.self) { bucket in
            let start = bucket.start.date(calendar: calendar) ?? .distantPast
            if totals.buckets.contains(where: { $0.sportType != nil }) {
                BarMark(
                    x: .value("Period", start, unit: Self.unit(totals.period), calendar: calendar),
                    y: .value(measure.rawValue, amount(bucket.sums))
                )
                .foregroundStyle(by: .value("Sport", ActivityFilterMenu.sportName(bucket.sportType ?? ActivityFilter.noSport)))
            } else {
                BarMark(
                    x: .value("Period", start, unit: Self.unit(totals.period), calendar: calendar),
                    y: .value(measure.rawValue, amount(bucket.sums))
                )
            }
        }
        .environment(\.calendar, calendar)
        .chartYAxisLabel(axisLabel)
    }

    private func load(_ request: Request) async {
        reads += 1
        let read = reads
        do {
            let answer = try await model.activityTotals(period: request.period, bySport: request.bySport, filter: filter)
            guard read == reads else { return }  // a newer read is on its way
            totals = answer
            error = nil
        } catch is CancellationError {
            return
        } catch {
            guard read == reads else { return }
            self.error = error.localizedDescription
            totals = nil
        }
    }

    /// The bar's height in the units shown: kilometres or miles, hours, metres or feet, or a count.
    private func amount(_ sums: ActivityTotalsDTO.Sums) -> Double {
        switch measure {
        case .distance: sums.distanceMeters / (units == .imperial ? 1609.344 : 1000)
        case .time: Double(sums.movingTimeSeconds) / 3600
        case .elevation: sums.elevationGainMeters * (units == .imperial ? 3.28084 : 1)
        case .count: Double(sums.count)
        }
    }

    private var axisLabel: String {
        switch measure {
        case .distance: units == .imperial ? "mi" : "km"
        case .time: "hours"
        case .elevation: units == .imperial ? "ft" : "m"
        case .count: "activities"
        }
    }

    private func value(_ sums: ActivityTotalsDTO.Sums) -> String {
        switch measure {
        case .distance: DisplayFormat.distance(meters: sums.distanceMeters, system: units)
        case .time: DisplayFormat.duration(seconds: sums.movingTimeSeconds)
        case .elevation: DisplayFormat.elevation(meters: sums.elevationGainMeters, system: units)
        case .count: sums.count == 1 ? "1 activity" : "\(sums.count) activities"
        }
    }

    /// "42 activities · 312 km · 28h 10m".
    private func summary(_ total: ActivityTotalsDTO.Sums) -> String {
        [
            total.count == 1 ? "1 activity" : "\(total.count) activities",
            DisplayFormat.distance(meters: total.distanceMeters, system: units),
            DisplayFormat.duration(seconds: total.movingTimeSeconds)
        ].joined(separator: " · ")
    }

    /// "Week of Dec 14" ("Week of Dec 15, 2025" in another year, so weeks of different years
    /// never read alike), "December 2026", "2026".
    static func periodTitle(_ start: DayKey, period: ActivityTotalsDTO.Period, now: Date = .now) -> String {
        guard let date = start.date() else { return start.rawValue }
        let thisYear = Calendar.current.isDate(date, equalTo: now, toGranularity: .year)
        return switch period {
        case .week where thisYear: "Week of " + date.formatted(.dateTime.month(.abbreviated).day())
        case .week: "Week of " + date.formatted(.dateTime.month(.abbreviated).day().year())
        case .month: date.formatted(.dateTime.month(.wide).year())
        case .year: date.formatted(.dateTime.year())
        }
    }

    static func unit(_ period: ActivityTotalsDTO.Period) -> Calendar.Component {
        switch period {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
    }
}

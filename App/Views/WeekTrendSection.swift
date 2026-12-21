import Charts
import SwiftUI
import TerminatorKit

/// Home's small charts: the main sports (runs together) over the last weeks, one bar a week,
/// this week's bar full and the earlier ones lighter, as the server's web Home shows them.
struct WeekTrendSection: View {
    /// The last weeks' totals, oldest first, ending with this one.
    let weeks: [HomeSummary.Week]
    /// The Garmin devices behind those weeks' activities.
    let garminDevices: [String]
    let units: UnitSystem
    @ScaledMetric(relativeTo: .body) private var iconSize = 22.0
    @ScaledMetric(relativeTo: .body) private var chartHeight = 36.0

    var body: some View {
        let trends = HomeSummary.trends(weeks)
        if !trends.isEmpty {
            Section {
                ForEach(trends) { trend in
                    HStack {
                        Label {
                            Text(SportType.displayName(trend.sport))
                        } icon: {
                            Image(ServerIcon.forSport(trend.sport))
                                .resizable()
                                .scaledToFit()
                                .frame(width: iconSize, height: iconSize)
                                .foregroundStyle(.tint)
                                .accessibilityHidden(true)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            chart(trend)
                            Text("\(trend.measure.formatted(trend.values.last ?? 0, units: units)) this week")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("home.trend")
                }
            } header: {
                Text("Last \(weeks.count) weeks")
            } footer: {
                // Garmin asks totals built from its devices' data to name them.
                if !garminDevices.isEmpty { Text(garminDevices.joined(separator: ", ")) }
            }
        }
    }

    private func chart(_ trend: HomeSummary.Trend) -> some View {
        Chart {
            ForEach(Array(zip(weeks, trend.values).enumerated()), id: \.offset) { index, week in
                // Each week a category (its place, oldest first), so Charts sizes the bars to their
                // band: a number would be a continuous scale, where a bar has no width of its own
                // ("Falling back to a fixed dimension size for a mark").
                BarMark(x: .value("Week", String(index)), y: .value(trend.measure == .distance ? "Distance" : "Time", week.1))
                    .foregroundStyle(.tint.opacity(index == weeks.count - 1 ? 1 : 0.35))
                    .accessibilityLabel("Week of \(week.0.interval.start.formatted(.dateTime.day().month()))")
                    .accessibilityValue(trend.measure.formatted(week.1, units: units))
            }
            // A baseline, so weeks without any show as weeks.
            RuleMark(y: .value("None", 0.0))
                .lineStyle(StrokeStyle(lineWidth: 1))
                .foregroundStyle(.secondary.opacity(0.5))
                .accessibilityHidden(true)
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(width: 16 * Double(weeks.count), height: chartHeight)
    }
}

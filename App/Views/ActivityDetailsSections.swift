import SwiftUI
import TerminatorKit

/// An activity's laps, splits (by the user's units) and best efforts, from its full details as
/// the cache stored them (0.24.0), so they show offline once fetched. Strava's own words for each
/// best effort ("5K", "1 mile"); nothing when it has none.
struct ActivityDetailsSections: View {
    let details: ActivityDetails
    let units: UnitSystem

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // One lap is the whole activity: nothing a lap table would add.
            if details.laps.count > 1 {
                DetailTable(title: "Laps", columns: ["Lap", "Distance", "Time", "Pace"], identifier: "activity.laps") {
                    details.laps.enumerated().map { index, lap in
                        [
                            lap.name ?? "Lap \(lap.lapIndex ?? index + 1)",
                            lap.distanceMeters.map { DisplayFormat.distance(meters: $0, system: units) } ?? "–",
                            lap.movingTimeSeconds.map { DisplayFormat.duration(seconds: Int($0.rounded())) } ?? "–",
                            lap.averageSpeed.flatMap { DisplayFormat.pace(metersPerSecond: $0, system: units) } ?? "–"
                        ]
                    }
                }
            }
            let splits = details.splits(in: units)
            if splits.count > 1 {
                DetailTable(
                    title: units == .metric ? "Splits (km)" : "Splits (mi)",
                    columns: [units == .metric ? "Km" : "Mi", "Pace", "Elev", "HR"], identifier: "activity.splits"
                ) {
                    splits.enumerated().map { index, split in
                        [
                            split.label(position: index + 1, units: units),
                            split.averageSpeed.flatMap { DisplayFormat.pace(metersPerSecond: $0, system: units) } ?? "–",
                            split.elevationDifferenceMeters.map { Self.signed(DisplayFormat.elevation(meters: $0, system: units), $0) }
                                ?? "–",
                            split.averageHeartrate.map { "\(Int($0.rounded()))" } ?? "–"
                        ]
                    }
                }
            }
            if !details.bestEfforts.isEmpty {
                DetailTable(title: "Best efforts", columns: ["Distance", "Time", ""], identifier: "activity.bestEfforts") {
                    details.bestEfforts.map { effort in
                        [
                            effort.name ?? effort.distanceMeters.map { DisplayFormat.distance(meters: $0, system: units) } ?? "–",
                            effort.movingTimeSeconds.map { DisplayFormat.duration(seconds: Int($0.rounded())) } ?? "–",
                            Self.record(effort.prRank)
                        ]
                    }
                }
            }
        }
    }

    /// "+12 m" or "−4 m".
    static func signed(_ text: String, _ value: Double) -> String {
        value > 0 ? "+\(text)" : text.replacingOccurrences(of: "-", with: "−")
    }

    /// Strava's rank among the user's own efforts: 1 is their best.
    static func record(_ rank: Int?) -> String {
        switch rank {
        case 1: "Your best"
        case 2: "2nd best"
        case 3: "3rd best"
        default: ""
        }
    }
}

/// A titled grid of rows, the first column leading and the rest trailing, in tabular digits.
private struct DetailTable: View {
    let title: String
    let columns: [String]
    let identifier: String
    let rows: [[String]]

    init(title: String, columns: [String], identifier: String, rows: () -> [[String]]) {
        self.title = title
        self.columns = columns
        self.identifier = identifier
        self.rows = rows()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    ForEach(columns.indices, id: \.self) { index in
                        Text(columns[index])
                            .gridColumnAlignment(index == 0 ? .leading : .trailing)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                Divider()
                ForEach(rows.indices, id: \.self) { row in
                    GridRow {
                        ForEach(rows[row].indices, id: \.self) { column in
                            Text(rows[row][column])
                        }
                    }
                    .font(.subheadline.monospacedDigit())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(.background.secondary, in: .rect(cornerRadius: 12))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }
}

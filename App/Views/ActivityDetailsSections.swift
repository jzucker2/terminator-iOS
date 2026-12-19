import SwiftUI
import TerminatorKit

/// An activity's best efforts, splits (by the user's units) and laps, in the web app's order, from
/// its full details as the cache stored them (0.24.0), so they show offline once fetched. Each
/// table as the web app's (its 0.77.0): best efforts by elapsed time, as Records ranks them, with
/// Strava's PR rank; splits and laps with distance, time, pace and elevation, and heart rate when
/// one was recorded. Units go in the headings, so the columns fit a phone. Strava's own words for
/// each best effort ("5K", "1 mile"); nothing when it has none.
struct ActivityDetailsSections: View {
    @Environment(AppModel.self) private var model
    let details: ActivityDetails
    let units: UnitSystem

    private var distanceUnit: String { units == .metric ? "km" : "mi" }
    private var elevationUnit: String { units == .metric ? "m" : "ft" }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !details.bestEfforts.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    DetailTable(
                        title: "Best efforts", columns: ["Distance", "Time", "/" + distanceUnit, ""], identifier: "activity.bestEfforts"
                    ) {
                        details.bestEfforts.map { effort in
                            let seconds = effort.elapsedTimeSeconds ?? effort.movingTimeSeconds
                            return [
                                effort.name ?? effort.distanceMeters.map { DisplayFormat.distance(meters: $0, system: units) } ?? "–",
                                seconds.map { DisplayFormat.duration(seconds: Int($0.rounded())) } ?? "–",
                                Self.pace(meters: effort.distanceMeters, seconds: seconds, units: units),
                                Self.record(effort.prRank)
                            ]
                        }
                    }
                    Button("Your records", systemImage: "trophy") { model.showsRecords = true }
                        .font(.subheadline)
                        .accessibilityIdentifier("activity.records")
                }
            }
            let splits = details.splits(in: units)
            // One split or lap is the whole activity: nothing a table would add.
            if splits.count > 1 {
                let heartRate = splits.contains { $0.averageHeartrate != nil }
                DetailTable(
                    title: units == .metric ? "Splits (km)" : "Splits (mi)",
                    columns: ["Split", distanceUnit, "Time", "/" + distanceUnit, elevationUnit] + (heartRate ? ["HR"] : []),
                    identifier: "activity.splits"
                ) {
                    splits.enumerated().map { index, split in
                        [
                            "\(split.split ?? index + 1)",
                            split.distanceMeters.map { DisplayFormat.distanceValue(meters: $0, system: units) } ?? "–",
                            split.movingTimeSeconds.map { DisplayFormat.duration(seconds: Int($0.rounded())) } ?? "–",
                            split.averageSpeed.flatMap { DisplayFormat.paceValue(metersPerSecond: $0, system: units) } ?? "–",
                            split.elevationDifferenceMeters.map { Self.signed(Self.elevation($0, units: units)) } ?? "–"
                        ] + (heartRate ? [split.averageHeartrate.map { "\(Int($0.rounded()))" } ?? "–"] : [])
                    }
                }
            }
            if details.laps.count > 1 {
                let heartRate = details.laps.contains { $0.averageHeartrate != nil }
                DetailTable(
                    title: "Laps", columns: ["Lap", distanceUnit, "Time", "/" + distanceUnit, elevationUnit] + (heartRate ? ["HR"] : []),
                    identifier: "activity.laps"
                ) {
                    details.laps.enumerated().map { index, lap in
                        [
                            lap.name ?? "Lap \(lap.lapIndex ?? index + 1)",
                            lap.distanceMeters.map { DisplayFormat.distanceValue(meters: $0, system: units) } ?? "–",
                            lap.movingTimeSeconds.map { DisplayFormat.duration(seconds: Int($0.rounded())) } ?? "–",
                            lap.averageSpeed.flatMap { DisplayFormat.paceValue(metersPerSecond: $0, system: units) } ?? "–",
                            lap.elevationGainMeters.map { "\(Self.elevation($0, units: units))" } ?? "–"
                        ] + (heartRate ? [lap.averageHeartrate.map { "\(Int($0.rounded()))" } ?? "–"] : [])
                    }
                }
            }
        }
    }

    /// A best effort's pace without its unit (`5:12`), from its distance and time.
    static func pace(meters: Double?, seconds: Double?, units: UnitSystem) -> String {
        guard let meters, let seconds, seconds > 0 else { return "–" }
        return DisplayFormat.paceValue(metersPerSecond: meters / seconds, system: units) ?? "–"
    }

    /// Metres or feet, whole.
    static func elevation(_ meters: Double, units: UnitSystem) -> Int {
        Int((units == .metric ? meters : meters / 0.3048).rounded())
    }

    /// "+12", "0" or "−4": signed by the whole number shown, so a climb of 0.3 m reads "0", not "+0".
    static func signed(_ value: Int) -> String {
        value > 0 ? "+\(value)" : value < 0 ? "−\(-value)" : "0"
    }

    /// Strava's rank among the user's own efforts when it was recorded, as the web app says it.
    static func record(_ rank: Int?) -> String {
        switch rank {
        case 1: "PR"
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

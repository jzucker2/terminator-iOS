import Charts
import SwiftData
import SwiftUI
import TerminatorKit

/// How an exercise has gone: its best sets, and a line from day to day. Its page reads it, as
/// a section with nothing in it yet never runs a task.
struct ExerciseProgressSection: View {
    let progress: ExerciseProgressDTO
    @Query private var profiles: [CachedProfile]

    var body: some View {
        let units = profiles.first?.unitSystem ?? .metric
        if !progress.days.isEmpty {
            Section("Progress") {
                ForEach(progress.bests(units)) { best in
                    LabeledContent {
                        Text(best.text).monospacedDigit()
                    } label: {
                        Text(best.title)
                        Text([best.set.map { "from \($0)" }, WorkoutWords.day(best.best.doneOn)].compactMap(\.self).joined(separator: ", "))
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("exercise.best")
                }
                if let line = progress.line { chart(progress.days, line, units) }
            }
        }
    }

    private func chart(_ days: [ExerciseProgressDTO.Day], _ line: ExerciseProgressDTO.Line, _ units: UnitSystem) -> some View {
        let points = days.compactMap { day in
            line.amount(day, units).flatMap { amount in day.doneOn.date().map { (date: $0, amount: amount) } }
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text(line.rawValue).font(.subheadline).foregroundStyle(.secondary)
            Chart(points, id: \.date) { point in
                LineMark(x: .value("Day", point.date), y: .value(line.rawValue, point.amount))
                    .interpolationMethod(.monotone)
                if points.count <= 60 {
                    PointMark(x: .value("Day", point.date), y: .value(line.rawValue, point.amount)).symbolSize(20)
                }
            }
            // A few kilograms more is small beside the weight itself.
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxisLabel(line.axisLabel(units))
            .frame(height: 180)
            .accessibilityIdentifier("exercise.progress")
        }
    }
}

import SwiftUI
import TerminatorKit

/// The workout rotation from `GET /home`: yesterday, today and tomorrow, with the workouts done.
/// Kept from the last pull, so it shows offline (``HomeSummary/rotationDays(_:now:calendar:)``
/// leaves out the days that have passed).
struct RotationSection: View {
    let rotation: RotationStatusDTO
    let now: Date
    /// Logs a workout from the routine with this server id.
    let onStart: (UUID) -> Void

    var body: some View {
        let days = HomeSummary.rotationDays(rotation, now: now)
        if !days.isEmpty {
            Section {
                ForEach(days, id: \.day.date) { shown in
                    LabeledContent {
                        Text(Self.workouts(shown.day))
                            .multilineTextAlignment(.trailing)
                    } label: {
                        Text(Self.title(offset: shown.offset))
                        if let number = shown.day.rotationDay {
                            Text("Day \(number)")
                        }
                    }
                    .accessibilityElement(children: .combine)
                    // Not on the section, which would give it to the buttons too.
                    .accessibilityIdentifier("home.rotation")
                    if shown.offset == 0 {
                        ForEach(shown.day.routinesToStart) { routine in
                            Button("Start \(routine.name)", systemImage: "play.circle") { onStart(routine.routineID) }
                                .accessibilityHint("Logs a workout for \(routine.workout)")
                                .accessibilityIdentifier("home.startRoutine")
                        }
                    }
                }
            } header: {
                // In the header, not a row: Home keeps its rows for what's to do.
                HStack {
                    Text("Rotation")
                    Spacer()
                    OpenOnServerLink(page: .rotation)
                        .font(.footnote)
                        .textCase(nil)
                }
            } footer: {
                if let footer = Self.footer(rotation, days: days.map(\.day)) {
                    Text(footer)
                }
            }
        }
    }

    private static func title(offset: Int) -> String {
        switch offset {
        case -1: "Yesterday"
        case 0: "Today"
        default: "Tomorrow"
        }
    }

    /// "✓ Leg day, Core": the day's workouts, each done one ticked. A yesterday with nothing
    /// from the rotation done has none.
    private static func workouts(_ day: RotationDayDTO) -> String {
        guard day.rotationDay != nil, !day.workouts.isEmpty else { return "Nothing from the rotation" }
        return day.workouts.map { day.done.contains($0) ? "✓ \($0)" : $0 }.joined(separator: ", ")
    }

    /// The paused workouts, and the Garmin devices behind what was done (Garmin asks for them to
    /// be named with what's built from their data).
    private static func footer(_ rotation: RotationStatusDTO, days: [RotationDayDTO]) -> String? {
        var lines: [String] = []
        if !rotation.paused.isEmpty {
            lines.append("Paused: " + rotation.paused.joined(separator: ", "))
        }
        let devices = HomeSummary.garminDevices(days.flatMap(\.garminDevices))
        if !devices.isEmpty {
            lines.append(devices.joined(separator: ", "))
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}

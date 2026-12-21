import SwiftUI
import TerminatorKit

/// An activity's weather and air quality at its start, from each source the server asked, as the
/// web app's "Conditions at the start" shows them (the server's 0.84.0): one source as one block;
/// more than one with a heading each, observations (NWS, AirNow) first, Open-Meteo's models after.
/// Each source's credit is under them: Open-Meteo's licence asks for it, with a link, and AirNow
/// says its data is preliminary.
struct ActivityConditionsSection: View {
    let conditions: ActivityConditions
    let units: UnitSystem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Conditions at the start")
                .font(.headline)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(conditions.weatherSources.indices, id: \.self) { index in
                    let weather = conditions.weatherSources[index]
                    VStack(alignment: .leading, spacing: 6) {
                        if conditions.weatherSources.count > 1 {
                            Text(ConditionsFormat.heading(weather))
                                .font(.subheadline.weight(.semibold))
                        }
                        ForEach(ConditionsFormat.rows(weather, units: units), id: \.label) { row in
                            LabeledContent(row.label, value: row.value)
                        }
                    }
                }
                ForEach(conditions.airQualitySources.indices, id: \.self) { index in
                    let air = conditions.airQualitySources[index]
                    LabeledContent(ConditionsFormat.label(air, among: conditions.airQualitySources.count)) {
                        HStack(spacing: 6) {
                            if let color = ConditionsFormat.color(category: air.categoryNumber) {
                                // The EPA's colour, beside the words that say the same.
                                Circle()
                                    .fill(Color(red: color.red, green: color.green, blue: color.blue))
                                    .overlay(Circle().strokeBorder(.secondary.opacity(0.5), lineWidth: 0.5))
                                    .frame(width: 10, height: 10)
                                    .accessibilityHidden(true)
                            }
                            Text(ConditionsFormat.value(air))
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(ConditionsFormat.credits(conditions, time: Self.time).enumerated()), id: \.offset) { credit in
                        Text(credit.element)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(.background.secondary, in: .rect(cornerRadius: 12))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("activity.conditions")
    }

    /// A reading's time, as the page shows the start's: the phone's zone.
    private static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

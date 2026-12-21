import SwiftUI
import TerminatorKit

/// An activity's weather and air quality on its row (the server's summary): `8 °C Clear · ● AQI 57
/// Moderate`, and under it the sources' credit in the server's words, since Open-Meteo's licence
/// and AirNow ask for it wherever their figures show.
struct ConditionsSummaryLine: View {
    let summary: ConditionsSummaryDTO
    let units: UnitSystem

    var body: some View {
        let weather = ConditionsFormat.weather(summary, units: units)
        let air = ConditionsFormat.airQuality(summary)
        if weather != nil || air != nil {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if let weather {
                        Text(weather)
                    }
                    if weather != nil, air != nil {
                        Text("·")
                    }
                    if let air {
                        if let color = summary.aqiCategoryNumber.flatMap(ConditionsFormat.color(category:)) {
                            // The EPA's colour, beside the words that say the same.
                            Circle()
                                .fill(Color(red: color.red, green: color.green, blue: color.blue))
                                .overlay(Circle().strokeBorder(.secondary.opacity(0.5), lineWidth: 0.5))
                                .frame(width: 8, height: 8)
                                .accessibilityHidden(true)
                        }
                        Text(air)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                if let credit = ConditionsFormat.credit(summary) {
                    Text(credit)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("activity.row.conditions")
        }
    }
}

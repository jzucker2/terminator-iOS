import SwiftData
import SwiftUI
import TerminatorKit

/// Settings › Weather and air quality (the server's 0.84.0 and 0.86.0): the three switches that
/// look them up for new outdoor activities, each off until turned on, since each sends the start's
/// location to that service. The cached profile's, so they change offline, through the outbox, as
/// the other preferences do. A source the server hasn't set up is hidden, and one an admin turned
/// off says so, as the web app's Settings does (`conditions` in `GET /client-config`); before the
/// server's first answer all three show. "Look up missing" asks the server now (online only),
/// and says how its lookups are getting on, also those of a press from before the app opened.
struct ConditionsSettingsSection: View {
    @Environment(AppModel.self) private var model
    @Query private var profiles: [CachedProfile]
    @AppStorage(AppModel.conditionsKey) private var offeredData: Data?
    @Query(filter: #Predicate<PendingOperation> { $0.entityKey.starts(with: "preferences:") })
    private var queuedPreferences: [PendingOperation]
    @Binding var message: String?

    private var profile: CachedProfile? { profiles.first }
    private var offered: ClientConditions? { AppModel.offeredConditions(offeredData) }

    /// The switches to show: each the server has set up, or all three before it has said.
    private var choices: [ConditionsChoice] {
        ConditionsChoice.allCases.filter { offered.map($0.source(in:))?.configured ?? true }
    }

    var body: some View {
        Section {
            // Nil until the first pull after 0.40.0.
            if let profile, profile.lookUpWeather != nil {
                ForEach(choices) { choice in
                    Toggle(isOn: Binding(
                        get: { profile.looksUp(choice) ?? false },
                        set: { change(.lookUp(choice, on: $0)) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Self.title(choice))
                            if let note = note(choice) {
                                Text(note)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("settings.conditions.\(choice.rawValue)")
                }
                NotSentYetLabel(.conditions)
                if looksUpAny(profile) {
                    Button("Look up missing weather and air quality") {
                        // The model's, so leaving Settings doesn't stop it or lose what it says.
                        Task { await model.lookUpMissingConditions() }
                    }
                    // The server looks up with the switches it has: a change still queued
                    // here would be left out, so it waits until that's sent.
                    .disabled(model.conditionsLookup?.running == true || model.isOffline || switchesWait)
                    .accessibilityIdentifier("settings.conditions.lookUpMissing")
                    if let lookupMessage = model.conditionsLookup?.message {
                        Text(lookupMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("settings.conditions.lookUpMissing.message")
                    }
                    if let progress = model.conditionsLookup?.progress {
                        Text(progress)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("settings.conditions.lookUpMissing.progress")
                    }
                }
            } else {
                Text("Shows after the next sync.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Weather and air quality")
        } footer: {
            Text(footer)
        }
        // The model's, so leaving Settings doesn't stop it.
        .task { Task { await model.resumeConditionsLookup() } }
    }

    /// A change to one of the switches is still queued.
    private var switchesWait: Bool {
        PreferenceGroup.conditions.waits(amongKeys: queuedPreferences.map(\.entityKey))
    }

    private static func title(_ choice: ConditionsChoice) -> String {
        switch choice {
        case .weather: "Weather, from the National Weather Service"
        case .airQuality: "Air quality, from AirNow"
        case .openMeteo: "Also from Open-Meteo"
        }
    }

    /// Why a switch does nothing for now, or what Open-Meteo's adds.
    private func note(_ choice: ConditionsChoice) -> String? {
        if let source = offered.map(choice.source(in:)), !source.enabled {
            return "Off on this server for now. Your choice is kept for when it's back."
        }
        return choice == .openMeteo ? "Worldwide, from weather and air quality models, for whichever of those is on." : nil
    }

    /// Whether any switch that's on would look something up, as the web app offers "Look up
    /// missing": a source the server has on, and Open-Meteo's only with one of the other two.
    private func looksUpAny(_ profile: CachedProfile) -> Bool {
        let chosen = { (choice: ConditionsChoice) in
            profile.looksUp(choice) == true && (offered.map(choice.source(in:))?.on ?? true)
        }
        let either = profile.lookUpWeather == true || profile.lookUpAirQuality == true
        return chosen(.weather) || chosen(.airQuality) || (either && chosen(.openMeteo))
    }

    private var footer: String {
        var text = "Off until you turn them on: each sends an outdoor activity's start location to that service, "
            + "and its page shows what was found. The National Weather Service and AirNow cover the US only."
        if let offered {
            let reach = choices.map { choice in
                let name = choice == .weather ? "the weather" : choice == .airQuality ? "air quality" : "Open-Meteo's"
                return "\(choice.source(in: offered).daysBack) days for \(name)"
            }
            if !reach.isEmpty { text += " Look up missing reaches back " + reach.formatted(.list(type: .and)) + "." }
        }
        return text
    }

    /// Shown at once from the cache and queued.
    private func change(_ update: PreferencesUpdate) {
        Task {
            do { try await model.setPreferences(update) } catch {
                message = error.localizedDescription
            }
        }
    }
}

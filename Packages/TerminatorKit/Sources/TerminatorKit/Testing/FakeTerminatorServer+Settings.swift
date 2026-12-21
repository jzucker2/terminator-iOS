import Foundation

// Preferences and name presets, as the server answers them (its routes/users.py and
// services/presets.py).
extension FakeTerminatorServer.State {
    /// The fake's defaults (not the server's names, which `ServerIcon` has).
    public static let defaultNamePresets: [String: [String]] = ["Workout": ["Leg day", "Upper body", "Full body"]]

    /// `GET /apple-health/kinds`' `keep_within`s, as the server's 0.71.0 has them (its `KINDS`).
    public static let measurementKinds = [
        MeasurementKindDTO(kind: "weight", keepWithin: 0.5), MeasurementKindDTO(kind: "waist", keepWithin: 0.01),
        MeasurementKindDTO(kind: "body_fat", keepWithin: 0.005), MeasurementKindDTO(kind: "lean_body_mass", keepWithin: 0.5),
        MeasurementKindDTO(kind: "bmi", keepWithin: 0.2), MeasurementKindDTO(kind: "height", keepWithin: 0.01)
    ]

    /// The user's name presets by sport type, the defaults until changed.
    public var namePresetsNow: [String: [String]] { namePresets ?? Self.defaultNamePresets }

    /// Every preset, by sport type: a rename with `preset: true` must be one of them.
    public var presets: [String] {
        namePresetsNow.keys.sorted().flatMap { namePresetsNow[$0] ?? [] }
    }
}

extension FakeTerminatorServer {
    func routePreferences(body: Data?, state: inout State) throws -> (Int, Data?) {
        let prefs = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any] ?? [:]
        func refuse(_ detail: String) throws -> (Int, Data?) { (422, try encoder.encode(["detail": detail])) }
        // Checked before anything changes, as the server validates the whole body first.
        if let refused = Self.refusedHours(prefs) ?? Self.refusedTimeZone(prefs) ?? Self.refusedGoals(prefs) {
            return try refuse(refused)
        }
        if let units = prefs["units"] as? String {
            guard ["metric", "imperial"].contains(units) else { return try refuse("Input should be 'metric' or 'imperial'") }
            state.user.units = units
        }
        if let start = prefs["week_start"] as? String {
            guard ["monday", "sunday"].contains(start) else { return try refuse("Input should be 'monday' or 'sunday'") }
            state.user.weekStart = start
        }
        if let goal = prefs["daily_step_goal"] as? Int {
            guard (0...UserDTO.stepGoalMax).contains(goal) else {
                return try refuse("Input should be less than or equal to \(UserDTO.stepGoalMax)")
            }
            // 0 removes the goal, as the server stores it.
            state.user.dailyStepGoal = goal == 0 ? nil : goal
        }
        Self.applySwitches(prefs, to: &state.user)
        if let hours = prefs["stretch_window_h"] as? Int { state.user.stretchWindowHours = hours }
        if let hour = prefs["check_in_reminder_hour"] as? Int { state.user.checkInReminderHour = hour }
        if let zone = prefs["time_zone"] as? String {
            // Trimmed, and "" back to the server's, as its validator and `set_preferences` do.
            let name = zone.trimmingCharacters(in: .whitespaces)
            state.user.timeZone = name.isEmpty ? nil : name
        }
        Self.mergeGoals(prefs, into: &state.user)
        return (200, try encoder.encode(state.user))
    }

    /// The server's 422 detail for an hour setting out of its range, as Pydantic words it.
    private static func refusedHours(_ prefs: [String: Any]) -> String? {
        if let hours = prefs["stretch_window_h"] as? Int, !UserDTO.stretchWindowRange.contains(hours) {
            return "Input should be between 1 and 12"
        }
        if let hour = prefs["check_in_reminder_hour"] as? Int {
            if hour < 0 { return "Input should be greater than or equal to 0" }
            if hour > 23 { return "Input should be less than or equal to 23" }
        }
        return nil
    }

    /// The server's 422 detail for a time zone it doesn't know (its `Preferences` validator, the
    /// server's 0.69.0, as Pydantic words a `ValueError`).
    private static func refusedTimeZone(_ prefs: [String: Any]) -> String? {
        guard let zone = prefs["time_zone"] as? String else { return nil }
        let name = zone.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !TimeZone.knownTimeZoneIdentifiers.contains(name) else { return nil }
        return "Value error, Unknown time zone: use an IANA name, such as America/New_York"
    }

    /// Merged, as the server's `set_preferences`: null removes a kind's goal, the others stay.
    private static func mergeGoals(_ prefs: [String: Any], into user: inout UserDTO) {
        guard let goals = prefs["measurement_goals"] as? [String: Any] else { return }
        for (kind, goal) in goals {
            user.measurementGoals[kind] = goal as? String
        }
    }

    /// The server's 422 detail for a measurement goal it doesn't know, or a kind (as Pydantic
    /// words an enum's).
    private static func refusedGoals(_ prefs: [String: Any]) -> String? {
        guard let goals = prefs["measurement_goals"] as? [String: Any] else { return nil }
        for (kind, goal) in goals {
            if HealthMeasurementKind(rawValue: kind) == nil {
                return "Input should be 'weight', 'waist', 'body_fat', 'lean_body_mass', 'bmi' or 'height'"
            }
            if let goal = goal as? String, MeasurementGoal(rawValue: goal) == nil {
                return "Input should be 'lose', 'gain' or 'keep'"
            }
        }
        return nil
    }

    /// The preferences' on-off switches: each sent one is set.
    private static func applySwitches(_ prefs: [String: Any], to user: inout UserDTO) {
        let switches: [(String, WritableKeyPath<UserDTO, Bool>)] = [
            ("notify_new_activities", \.notifyNewActivities), ("notify_always", \.notifyAlways),
            ("notify_run_always", \.notifyRunAlways), ("notify_run_shoes", \.notifyRunShoes),
            ("notify_run_rename", \.notifyRunRename), ("notify_workout", \.notifyWorkout),
            ("notify_yoga", \.notifyYoga), ("stretch_reminders", \.stretchReminders),
            ("notify_sync_done", \.notifySyncDone), ("check_in_reminders", \.checkInReminders),
            ("look_up_weather", \.lookUpWeather), ("look_up_air_quality", \.lookUpAirQuality),
            ("look_up_open_meteo", \.lookUpOpenMeteo)
        ]
        for (key, path) in switches {
            if let on = prefs[key] as? Bool { user[keyPath: path] = on }
        }
    }

    /// `GET`, `PUT /{sport}`, `DELETE /{sport}` and `DELETE` (back to the defaults); each
    /// answers with the presets as they are then.
    func routeNamePresets(method: String, parts: [String], body: Data?, state: inout State) throws -> (Int, Data?) {
        let sport = parts.count == 4 ? parts[3] : nil
        switch (method, sport) {
        case ("GET", nil):
            break
        case ("DELETE", nil):
            state.namePresets = nil
        case ("PUT", let sport?):
            let names = try decoder.decode(NamePresetNames.self, from: body ?? Data()).names
            if let problem = setNamePresets(sport, names, state: &state) {
                return (422, try encoder.encode(["detail": problem]))
            }
        case ("DELETE", let sport?):
            _ = setNamePresets(sport, [], state: &state)
        default:
            return (404, nil)
        }
        let answer = NamePresets(presets: state.namePresetsNow, defaults: state.namePresets == nil)
        return (200, try encoder.encode(answer))
    }

    /// The server's `set_for_sport`: the reason it refuses, or nil once saved. Saving what's
    /// already there keeps the defaults the defaults.
    private func setNamePresets(_ sport: String, _ names: [String], state: inout State) -> String? {
        let cleaned = NamePresets.cleaned(names)
        if cleaned.contains(where: { $0.count > NamePresets.maxNameLength }) {
            return "Names can be at most \(NamePresets.maxNameLength) characters."
        }
        if cleaned.count > NamePresets.maxNamesPerSport {
            return "At most \(NamePresets.maxNamesPerSport) names per sport type."
        }
        var current = state.namePresetsNow
        guard cleaned != current[sport, default: []] else { return nil }
        current[sport] = cleaned.isEmpty ? nil : cleaned
        if current.count > NamePresets.maxSports {
            return "Presets for at most \(NamePresets.maxSports) sport types."
        }
        state.namePresets = current
        return nil
    }
}

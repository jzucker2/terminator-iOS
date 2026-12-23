import Foundation

/// The server's rules for a rotation (its `services/rotation.py`), checked here before a change
/// is queued, so the outbox never holds one it would refuse for its shape. Whether each workout
/// is one of the user's name presets is left to the server: the app may not have them offline.
public enum RotationRulesCheck {
    public static let maxDays = 7
    public static let maxWorkoutsPerDay = 10

    public struct Problem: LocalizedError, Equatable {
        public var message: String
        public var errorDescription: String? { message }
    }

    /// The rules as the server stores them: names tidied as renames are, blanks and repeats in a
    /// day dropped (the first spelling kept), empty days dropped, and only paused workouts that
    /// are in a day, spelled as there. Or the server's reason for refusing them.
    public static func validated(_ rules: RotationRules) throws(Problem) -> RotationRules {
        var days: [[String]] = []
        var seen: Set<String> = []
        for names in rules.days {
            let day = try cleaned(names)
            guard !day.isEmpty else { continue }
            guard day.count <= maxWorkoutsPerDay else {
                throw Problem(message: "At most \(maxWorkoutsPerDay) workouts a day.")
            }
            for name in day where !seen.insert(NamePresets.key(name)).inserted {
                throw Problem(message: "\(name) is in more than one day: put each workout in one.")
            }
            days.append(day)
        }
        if days.count == 1 { throw Problem(message: "A rotation needs at least two days.") }
        if days.count > maxDays { throw Problem(message: "A rotation can have at most \(maxDays) days.") }
        let spelling = Dictionary(days.joined().map { (NamePresets.key($0), $0) }, uniquingKeysWith: { first, _ in first })
        var paused: [String] = []
        for name in rules.paused {
            if let spelled = spelling[NamePresets.key(name)], !paused.contains(spelled) { paused.append(spelled) }
        }
        return RotationRules(days: days, showOnHome: rules.showOnHome, paused: days.isEmpty ? [] : paused, routines: rules.routines)
    }

    /// A day's workouts tidied as renames are, without blanks or repeats (the first spelling kept).
    private static func cleaned(_ names: [String]) throws(Problem) -> [String] {
        var day: [String] = []
        var seen: Set<String> = []
        for name in names {
            let tidy = ActivityName.tidy(name)
            guard !tidy.isEmpty else { continue }
            guard tidy.count <= ActivityName.maxLength else {
                throw Problem(message: "Names can be at most \(ActivityName.maxLength) characters.")
            }
            if seen.insert(NamePresets.key(tidy)).inserted { day.append(tidy) }
        }
        return day
    }

    /// A workout the editor offers: a name preset (with its sport type) or one already in the
    /// rotation that no longer is (none).
    public struct Choice: Sendable, Equatable, Identifiable {
        public var name: String
        public var sport: String?
        public var id: String { NamePresets.key(name) }
    }

    /// What a rotation can hold, as the server's `choices` gives it: the presets, by sport type
    /// (in name order here, as the app's presets don't keep the server's), each name once; then
    /// what's already in the rotation and isn't one. Without the presets (offline before the
    /// first answer), only the rotation's own.
    public static func choices(presets: NamePresets?, rules: RotationRules) -> [Choice] {
        var found: [Choice] = []
        var seen: Set<String> = []
        let bySport = (presets?.presets ?? [:]).sorted { SportType.displayName($0.key) < SportType.displayName($1.key) }
        for (sport, names) in bySport {
            for name in names where seen.insert(NamePresets.key(name)).inserted {
                found.append(Choice(name: name, sport: sport))
            }
        }
        for name in rules.days.joined() where seen.insert(NamePresets.key(name)).inserted {
            found.append(Choice(name: name, sport: nil))
        }
        return found
    }

    /// The rules the editor makes, checked (``validated(_:)``): each workout's day and whether
    /// it's paused, by ``NamePresets/key(_:)``. What's already in `current` keeps its place in its
    /// day, and its spelling, with new workouts after it; paused ones too. So an editor where
    /// nothing changed makes `current` again, and saving moves only what was moved.
    public static func rules(
        choices: [Choice], current: RotationRules, dayOf: (String) -> Int?, isPaused: (String) -> Bool, showOnHome: Bool,
        routines: [String: UUID]? = nil
    ) throws(Problem) -> RotationRules {
        let kept = Array(current.days.joined())
        let keptKeys = Set(kept.map(NamePresets.key))
        let ordered = kept + choices.map(\.name).filter { !keptKeys.contains(NamePresets.key($0)) }
        let days = try days(workouts: ordered) { dayOf(NamePresets.key($0)) }
        let pausedKeys = Set(current.paused.map(NamePresets.key))
        let paused = current.paused.filter { isPaused(NamePresets.key($0)) }
            + ordered.filter { isPaused(NamePresets.key($0)) && !pausedKeys.contains(NamePresets.key($0)) }
        return try validated(RotationRules(days: days, showOnHome: showOnHome, paused: paused, routines: routines))
    }

    /// Each preset's routine in the editor, by ``NamePresets/key(_:)``: as they are in `current`, which
    /// a sync may have changed since it opened, but for those the user picked (`edits`, nil: none).
    public static func picked(current: RotationRules, edits: [String: UUID?]) -> [String: UUID] {
        var picked: [String: UUID] = [:]
        for (name, id) in current.routines ?? [:] { picked[NamePresets.key(name)] = id }
        for (key, id) in edits { picked[key] = id }
        return picked
    }

    /// The routines picked in the editor (`picked`, by ``NamePresets/key(_:)``), under the names
    /// they had in `current`, so one where nothing changed makes `current`'s again. Only name presets
    /// are picked for: what else is tied stays.
    public static func routines(choices: [Choice], current: RotationRules, picked: [String: UUID]) -> [String: UUID]? {
        let offered = Dictionary(choices.filter { $0.sport != nil }.map { ($0.id, $0.name) }) { first, _ in first }
        var names = offered
        var routines: [String: UUID] = [:]
        for (name, id) in current.routines ?? [:] {
            if offered[NamePresets.key(name)] == nil { routines[name] = id } else { names[NamePresets.key(name)] = name }
        }
        for (key, name) in names { routines[name] = picked[key] }
        return routines.isEmpty && current.routines == nil ? nil : routines
    }

    /// The days from the editor, as the server's web page builds them: a day number (1 on) for
    /// each workout given one, in the order shown. Day numbers can't skip one.
    public static func days(workouts: [String], dayOf: (String) -> Int?) throws(Problem) -> [[String]] {
        var days: [[String]] = Array(repeating: [], count: maxDays)
        for workout in workouts {
            guard let number = dayOf(workout) else { continue }
            guard (1...maxDays).contains(number) else { throw Problem(message: "Choose a day for each workout from the list.") }
            days[number - 1].append(workout)
        }
        while days.last?.isEmpty == true { days.removeLast() }
        let gaps = days.indices.filter { days[$0].isEmpty }.map { String($0 + 1) }
        if !gaps.isEmpty {
            let which = gaps.count == 1 ? "Day \(gaps[0]) has" : "Days \(gaps.joined(separator: ", ")) have"
            throw Problem(message: "\(which) no workouts: number the days in order.")
        }
        return days
    }
}

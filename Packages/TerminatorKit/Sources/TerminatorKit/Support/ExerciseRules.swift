import Foundation

/// The words for exercises and poses, and which there are to pick from: the server's
/// (`GET /labels`' `exercises`, its `services/labels.py`), checked against it by `ServerExerciseTests`.
public enum ExerciseWords {
    public static let exercise = "exercise", pose = "pose"
    public static let kinds = [exercise, pose]
    public static let library = "library", customized = "customized", own = "own"

    public static func categories(of kind: String) -> [String] {
        kind == pose
            ? ["standing", "floor", "arm_balance", "inversion", "chair", "breath", "transition"]
            : ["strength", "stretching", "plyometrics", "powerlifting", "cardio", "olympic_weightlifting", "strongman"]
    }

    public static let muscles = [
        "abdominals", "abductors", "adductors", "biceps", "calves", "chest", "forearms", "glutes", "hamstrings", "hip_flexors", "lats",
        "lower_back", "middle_back", "neck", "quadriceps", "shoulders", "traps", "triceps"
    ]
    public static let equipment = [
        "band", "barbell", "body_weight", "cable", "dumbbell", "exercise_ball", "ez_curl_bar", "foam_roller", "kettlebell", "machine",
        "medicine_ball", "other"
    ]
    public static let levels = ["beginner", "intermediate", "expert"]
    public static let mechanics = ["compound", "isolation"]
    public static let forces = ["push", "pull", "static"]

    /// "lower_back" as "Lower back", also for a value this version doesn't know.
    public static func label(_ value: String) -> String {
        if value == "ez_curl_bar" { return "EZ curl bar" }
        let words = value.replacing("_", with: " ").lowercased()
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    public static func kindLabel(_ kind: String) -> String { kind == pose ? "Yoga pose" : label(kind) }
    /// The server's icon for the kind (``ServerIcon``).
    public static func icon(of kind: String) -> String { ServerIcon.asset(kind == pose ? "yoga" : "weights") }
}

/// The server's rules for an exercise (its `services/exercises.py` and `models/exercise.py`),
/// checked here before a change is queued, so one it would refuse isn't shown and then taken back.
public enum ExerciseRules {
    public static let nameMax = 100
    public static let lineMax = 200
    public static let linesMax = 20
    public static let descriptionMax = 5000
    public static let holdRange = 1...3600
    /// Added and changed together.
    public static let maxPerUser = 500

    public struct Problem: LocalizedError, Equatable {
        public var message: String
        public var errorDescription: String? { message }

        static let tooMany = Problem(
            message: "You already have \(maxPerUser) exercises and poses added or changed: delete one first."
        )
        static let gone = Problem(message: "That exercise is gone.")
        static let beingUndone = Problem(message: "Your changes to it are still being undone. Try again once that's sent.")
    }

    /// Tidied as the server stores it, or the reason it would refuse it.
    public static func validated(_ fields: ExerciseFields, kind: String) throws(Problem) -> ExerciseFields {
        var tidy = fields
        tidy.name = ActivityName.tidy(fields.name)
        if tidy.name.isEmpty { throw Problem(message: "Give it a name.") }
        if length(tidy.name) > nameMax { throw Problem(message: "Its name can be at most \(nameMax) characters.") }
        let oneLine: [(WritableKeyPath<ExerciseFields, String?>, String)] = [
            (\.sanskrit, "Its Sanskrit name"), (\.breath, "Breath"), (\.gaze, "Gaze")
        ]
        for (path, title) in oneLine {
            tidy[keyPath: path] = nilIfEmpty(ActivityName.tidy(fields[keyPath: path] ?? ""))
            if length(tidy[keyPath: path]) > lineMax { throw Problem(message: "\(title) can be at most \(lineMax) characters.") }
        }
        tidy.description = text(fields.description)
        if length(tidy.description) > descriptionMax {
            throw Problem(message: "How it's done can be at most \(descriptionMax) characters.")
        }
        tidy.altNames = try list(fields.altNames)
        tidy.cues = try list(fields.cues)
        tidy.modifications = try list(fields.modifications)
        tidy.avoidIf = try list(fields.avoidIf)
        tidy.muscles = unique(fields.muscles)
        tidy.secondaryMuscles = unique(fields.secondaryMuscles).filter { !tidy.muscles.contains($0) }
        if let hold = fields.holdSeconds, !holdRange.contains(hold) {
            throw Problem(message: "How long it's held is from \(holdRange.lowerBound) to \(holdRange.upperBound) seconds.")
        }
        if let category = fields.category, !ExerciseWords.categories(of: kind).contains(category) {
            throw Problem(message: "\(ExerciseWords.label(category)) isn't a category of this kind.")
        }
        return tidy
    }

    /// An edit made to one, tidied. Only what's edited is checked, since only that is sent: the rest
    /// is the server's, and a newer one may allow what this version doesn't.
    static func validated(_ edit: ExerciseChange, on current: ExerciseFields, kind: String) throws(Problem) -> ExerciseFields {
        var checked = edit.changed
        if !checked.isDisjoint(with: [.muscles, .secondaryMuscles]) { checked.formUnion([.muscles, .secondaryMuscles]) }
        let edited = ExerciseFields(name: "Not edited").taking(checked, from: edit.applied(to: current))
        return current.taking(checked, from: try validated(edited, kind: kind))
    }

    /// A number of seconds as it's typed: nil when blank. Any script's digits; nothing else.
    public static func hold(from typed: String) throws(Problem) -> Int? {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty { return nil }
        var seconds = 0
        for character in typed {
            guard let digit = character.wholeNumberValue, (0...9).contains(digit), seconds <= holdRange.upperBound else {
                throw Problem(message: "How long it's held is from \(holdRange.lowerBound) to \(holdRange.upperBound) seconds.")
            }
            seconds = seconds * 10 + digit
        }
        return seconds
    }

    /// The non-empty lines, each a cue, another name and so on, of a box they're typed in.
    public static func lines(from typed: String) -> [String] {
        typed.split(whereSeparator: \.isNewline).map { ActivityName.tidy(String($0)) }.filter { !$0.isEmpty }
    }

    private static func list(_ values: [String]) throws(Problem) -> [String] {
        let tidy = values.map(ActivityName.tidy).filter { !$0.isEmpty }
        if tidy.count > linesMax { throw Problem(message: "There can be at most \(linesMax) lines of each.") }
        if tidy.contains(where: { length($0) > lineMax }) {
            throw Problem(message: "Each line can have at most \(lineMax) characters.")
        }
        return tidy
    }

    /// Text over several lines, without control characters but those.
    private static func text(_ value: String?) -> String? {
        let lines = (value ?? "").replacing("\r\n", with: "\n").replacing("\r", with: "\n")
        var kept = String.UnicodeScalarView()
        kept.append(contentsOf: lines.unicodeScalars.filter {
            $0 == "\n" || $0 == "\t" || $0.properties.generalCategory != .control
        })
        return nilIfEmpty(String(kept).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { seen.insert($0).inserted }
    }

    private static func nilIfEmpty(_ text: String) -> String? { text.isEmpty ? nil : text }
    /// As Python's `len`.
    private static func length(_ text: String?) -> Int { InjuryRules.length(text) }
}

/// The credit a pose's licence asks for (CC BY-SA 4.0), with links to its source and the licence.
public enum ExerciseCredit {
    public static let licenceName = "CC BY-SA 4.0"
    static let licenceURL = "https://creativecommons.org/licenses/by-sa/4.0/"

    public static func linked(_ attribution: String) -> AttributedString {
        var text = AttributedString(attribution)
        if let match = attribution.firstMatch(of: /https?:\/\/[^\s)]+/), let range = text.range(of: String(match.output)) {
            text[range].link = URL(string: String(match.output))
        }
        if let range = text.range(of: licenceName) { text[range].link = URL(string: licenceURL) }
        return text
    }
}

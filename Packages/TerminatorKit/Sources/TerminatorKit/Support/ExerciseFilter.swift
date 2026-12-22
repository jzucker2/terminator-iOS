import Foundation

/// Which exercises and poses to list, and the search, worked out on the phone as the server does
/// (`services/exercises.py`), so it works offline and with changes not sent yet.
public struct ExerciseFilter: Sendable, Equatable {
    public var kind: String? {
        didSet {
            // Each kind has categories of its own: one of the other's would match nothing.
            if let kind, let category, !ExerciseWords.categories(of: kind).contains(category) { self.category = nil }
        }
    }
    public var category: String?
    /// Worked most, or helping.
    public var muscle: String?
    public var equipment: String?
    public var level: String?
    /// Only what the user added or changed.
    public var onlyMine = false

    public init() {}

    public var isEmpty: Bool { self == ExerciseFilter() }

    /// What matches, by name; with a search, the closest names first.
    public func results(in exercises: [CachedExercise], search: String = "") -> [CachedExercise] {
        let wanted = Self.plain(search)
        if wanted.isEmpty, !search.allSatisfy(\.isWhitespace) { return [] }  // nothing but punctuation
        return exercises.compactMap { item -> (rank: Int, item: CachedExercise)? in
            guard matches(item), let rank = wanted.isEmpty ? 0 : Self.rank(item, wanted) else { return nil }
            return (rank, item)
        }
        .sorted { ($0.rank, $0.item.sortName, $0.item.localID.uuidString) < ($1.rank, $1.item.sortName, $1.item.localID.uuidString) }
        .map(\.item)
    }

    private func matches(_ item: CachedExercise) -> Bool {
        (kind == nil || item.kind == kind)
            && (category == nil || item.category == category)
            && (equipment == nil || item.equipment == equipment)
            && (level == nil || item.level == level)
            && (!onlyMine || item.source != ExerciseWords.library)
            && (muscle.map { item.works($0) } ?? true)
    }

    /// How well it matches (lower is closer), or nil: every word must be in its names, however
    /// they're joined ("pushup" finds "Push-Up").
    private static func rank(_ item: CachedExercise, _ wanted: String) -> Int? {
        let name = item.sortName
        if name == wanted { return 0 }
        if name.hasPrefix(wanted) { return 1 }
        let words = wanted.split(separator: " ")
        if words.allSatisfy({ name.contains($0) }) { return 2 }
        let text = item.searchText
        let joined = text.replacing(" ", with: "")
        if words.allSatisfy({ text.contains($0) || joined.contains($0) }) { return 3 }
        return joined.contains(wanted.replacing(" ", with: "")) ? 3 : nil
    }

    /// Lowercase words without accents or punctuation: "Push-Up" as "push up", "Śavāsana" as "savasana".
    static func plain(_ text: String) -> String {
        var words = String.UnicodeScalarView()
        for scalar in text.decomposedStringWithCompatibilityMapping.lowercased().unicodeScalars {
            if scalar.properties.canonicalCombiningClass != .notReordered || scalar == "'" || scalar == "\u{2019}" { continue }
            let isWord = scalar == "_" || scalar.properties.isAlphabetic || scalar.properties.numericType != nil
            words.append(isWord ? scalar : " ")
        }
        return String(words).split(separator: " ").joined(separator: " ")
    }
}

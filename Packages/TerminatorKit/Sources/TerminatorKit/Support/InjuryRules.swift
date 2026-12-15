import Foundation

/// The server's rules for injuries and check-ins (its `services/injuries.py`), checked here
/// before a change is queued, so one it would refuse isn't shown and then taken back.
public enum InjuryRules {
    public static let nameMax = 100
    public static let bodyPartMax = 50
    public static let noteMax = 2000
    public static let painRange = 0...10
    /// A first check-in's pain: the middle of the range, so it moves either way.
    public static let firstPain = 5

    /// Where a new check-in's pain starts: the last one scored (pains newest first, nil for a
    /// check-in without a score), or ``firstPain`` when none was.
    public static func startingPain(after pains: [Int?]) -> Int {
        pains.lazy.compactMap(\.self).first.map { min(max($0, painRange.lowerBound), painRange.upperBound) } ?? firstPain
    }

    public struct Problem: LocalizedError, Equatable {
        public var message: String
        public var errorDescription: String? { message }
    }

    /// Trimmed, with blank text as nil, as the server stores them; or the server's reason for
    /// refusing them. `firstCheckIn`: the earliest check-in, which the start can't move past.
    public static func validated(
        _ fields: InjuryFields, firstCheckIn: DayKey? = nil, today: DayKey = DayKey(date: .now)
    ) throws(Problem) -> InjuryFields {
        var tidy = fields
        tidy.name = fields.name.trimmingCharacters(in: .whitespacesAndNewlines)
        tidy.bodyPart = blankToNil(fields.bodyPart)
        tidy.note = blankToNil(fields.note)
        if tidy.name.isEmpty { throw Problem(message: "Say what it is.") }
        if length(tidy.name) > nameMax { throw Problem(message: "Its name can be at most \(nameMax) characters.") }
        if length(tidy.bodyPart) > bodyPartMax {
            throw Problem(message: "Where it is can be at most \(bodyPartMax) characters.")
        }
        if length(tidy.note) > noteMax { throw Problem(message: "The note can be at most \(noteMax) characters.") }
        if tidy.startedOn > today { throw Problem(message: "It can't start after today.") }
        if let ended = tidy.endedOn {
            if ended < tidy.startedOn { throw Problem(message: "It can't be over before it started.") }
            if ended > today { throw Problem(message: "It can't be over after today: leave the end blank while it lasts.") }
        }
        if let firstCheckIn, tidy.startedOn > firstCheckIn {
            throw Problem(message: "It can't start after its first check-in: delete that check-in first, or start it on or before then.")
        }
        return tidy
    }

    /// The check-in with its note trimmed, or the server's reason for refusing it.
    public static func validated(
        _ fields: CheckInFields, startedOn: DayKey, today: DayKey = DayKey(date: .now)
    ) throws(Problem) -> CheckInFields {
        var tidy = fields
        tidy.note = blankToNil(fields.note)
        if tidy.pain == nil, tidy.feeling == nil, tidy.note == nil {
            throw Problem(message: "A check-in needs a pain score, how it feels or a note.")
        }
        if let pain = tidy.pain, !painRange.contains(pain) { throw Problem(message: "Pain is a score from 0 to 10.") }
        if length(tidy.note) > noteMax { throw Problem(message: "The note can be at most \(noteMax) characters.") }
        if tidy.checkedOn > today { throw Problem(message: "A check-in can't be after today.") }
        if tidy.checkedOn < startedOn { throw Problem(message: "A check-in can't be before the injury started.") }
        return tidy
    }

    /// "Knee (left)", or just the part, or nil when it doesn't say where.
    public static func place(bodyPart: String?, side: InjurySide?) -> String? {
        guard let bodyPart, !bodyPart.isEmpty else { return side.map { $0.rawValue.capitalized } }
        guard let side else { return bodyPart }
        return "\(bodyPart) (\(side.rawValue))"
    }

    /// A length as the server counts it: Python's `len`, in code points (Unicode scalars), not
    /// Swift's characters, which count a flag or an accented letter made of two as one.
    static func length(_ text: String?) -> Int { text?.unicodeScalars.count ?? 0 }

    private static func blankToNil(_ text: String?) -> String? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}

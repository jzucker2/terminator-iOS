import Foundation

/// A row's place in a list that isn't by time, and what its cursor holds: the next page starts
/// right after it, whether or not the row is still there.
struct FakeListKey: Codable, Comparable, Sendable {
    var name: String
    var time: Double = 0
    var id: String

    static func < (one: FakeListKey, other: FakeListKey) -> Bool {
        (one.name, one.time, one.id) < (other.name, other.time, other.id)
    }
}

extension ExerciseDTO {
    var listKey: FakeListKey { FakeListKey(name: fields.name.lowercased(), id: id.uuidString) }
}

extension WorkoutDTO {
    var listKey: FakeListKey {
        FakeListKey(name: fields.doneOn.rawValue, time: createdAt.timeIntervalSinceReferenceDate, id: id.uuidString)
    }
}

extension FakeTerminatorServer {
    /// The rows after `cursor`, and the next page's cursor (nil: that's all). Nil for a cursor it
    /// didn't give.
    static func page<Row>(
        of rows: [Row], limit: Int, after cursor: String?, key: (Row) -> FakeListKey, isBefore: (FakeListKey, FakeListKey) -> Bool
    ) -> (rows: [Row], next: String?)? {
        var rest = rows
        if let cursor {
            guard let data = Data(base64Encoded: cursor), let last = try? JSONDecoder().decode(FakeListKey.self, from: data) else {
                return nil
            }
            rest = rows.filter { isBefore(last, key($0)) }
        }
        let page = Array(rest.prefix(limit))
        guard rest.count > limit, let last = page.last else { return (page, nil) }
        return (page, try? JSONEncoder().encode(key(last)).base64EncodedString())
    }
}

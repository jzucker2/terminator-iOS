import Foundation
import Testing

@testable import TerminatorKit

/// The server's words for its notifications: the "Wording" table of its `push-notifications.md`
/// (from its 0.61.0; its 0.68.0's), copied as it is. The server is their source of truth: when it changes them,
/// copy the new table here, then change the app's names to match. Never change a name here
/// first (see AGENTS.md, "Notifications' words come from the server").
@Suite("The server's notification wording")
struct ServerWordingTests {
    static let table = """
        | Kind (`aps.category`) | Name (`GET /labels`; Settings, beside each one's switch) | Title | Body |
        | --- | --- | --- | --- |
        | `terminator.run.shoes` | A run's shoes | The run's name | Which shoes did you wear? |
        | `terminator.run.rename` | A run's name | The run's name | Give it a name? |
        | `terminator.workout` | A workout's preset | The workout's name | Which workout was it? |
        | `terminator.yoga` | A yoga session's name | The session's name | Give it a name? |
        | `terminator.run.stretch` | Stretch after a run | The run's name | Time for your post-run stretch. |
        | `terminator.sync.done` | A Strava sync finishing | Strava sync done | New activities: {count}. |
        | `terminator.injury.check_in` | Checking in on an injury | Injury check-in | How are you feeling today? |
        | `terminator.test` | Test notification | Notifications work | This phone gets them. |
        """

    struct Row: Equatable {
        var name: String
        var title: String
        var body: String
    }

    /// The table's rows by category.
    static var rows: [String: Row] {
        var rows: [String: Row] = [:]
        for line in table.split(separator: "\n").dropFirst(2) {
            let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count == 4 else { continue }
            rows[cells[0].trimmingCharacters(in: CharacterSet(charactersIn: "`"))] = Row(name: cells[1], title: cells[2], body: cells[3])
        }
        return rows
    }

    static let categories: [NotificationKind: String] = [
        .runShoes: PushCategory.runShoes, .runRename: PushCategory.runRename,
        .workout: PushCategory.workout, .yoga: PushCategory.yoga
    ]

    @Test func everyKindTheServerSendsIsInTheTable() {
        #expect(Set(Self.rows.keys) == [
            PushCategory.runShoes, PushCategory.runRename, PushCategory.workout, PushCategory.yoga,
            PushCategory.runStretch, PushCategory.syncDone, PushCategory.checkIn, PushCategory.test
        ])
    }

    @Test func settingsNamesEachKindAsTheServerDoes() throws {
        for kind in NotificationKind.allCases {
            let category = try #require(Self.categories[kind])
            #expect(kind.title == Self.rows[category]?.name, "\(kind)")
        }
        #expect(StretchSettings.title == Self.rows[PushCategory.runStretch]?.name)
        for kind in StandaloneNotification.allCases {
            #expect(kind.title == Self.rows[kind.category]?.name, "\(kind)")
        }
    }

    /// A body as the table words it, `{count}` standing for any number.
    static func matches(_ body: String, _ worded: String) -> Bool {
        let pattern = "^" + NSRegularExpression.escapedPattern(for: worded)
            .replacingOccurrences(of: "\\{count\\}", with: "[0-9]+") + "$"
        return body.range(of: pattern, options: .regularExpression) != nil
    }

    /// The server's example notifications (`ServerPayloadTests`, copied from the same docs) say
    /// what the table says, so a change to one and not the other shows here.
    @Test func theServersExamplesSayWhatTheTableSays() throws {
        let examples = [
            ServerPayloadTests.runShoes, ServerPayloadTests.runRename, ServerPayloadTests.runStretch,
            ServerPayloadTests.workout, ServerPayloadTests.yoga, ServerPayloadTests.syncDone,
            ServerPayloadTests.checkIn, ServerPayloadTests.test
        ]
        for example in examples {
            let object = try #require(JSONSerialization.jsonObject(with: Data(example.utf8)) as? [String: Any])
            let aps = try #require(object["aps"] as? [String: Any])
            let alert = try #require(aps["alert"] as? [String: Any])
            let category = try #require(aps["category"] as? String)
            let row = try #require(Self.rows[category])
            #expect(Self.matches(alert["body"] as? String ?? "", row.body), "\(category)")
        }
        let test = try #require(JSONSerialization.jsonObject(with: Data(ServerPayloadTests.test.utf8)) as? [String: Any])
        let testAlert = (test["aps"] as? [String: Any])?["alert"] as? [String: Any]
        #expect(testAlert?["title"] as? String == Self.rows[PushCategory.test]?.title)  // the one title that isn't an activity's
    }
}

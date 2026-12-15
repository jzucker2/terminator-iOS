import Foundation
import Testing
@testable import TerminatorKit

/// The Edit sheet's gear order, against the server's `gear.for_edit`.
@Suite("Gear offered when editing an activity")
struct EditGearOrderTests {
    struct Gear: EditableGear, Equatable {
        var gearID: String
        var running = false
        var isDefault = false
        var lastUsedAt: Date?
    }

    let now = Date(timeIntervalSince1970: 1_796_666_531)
    var gear: [Gear] {
        [
            Gear(gearID: "bike", isDefault: true, lastUsedAt: now),
            Gear(gearID: "trail shoes", running: true, lastUsedAt: now - 86400),
            Gear(gearID: "walking shoes", lastUsedAt: now - 3600),
            Gear(gearID: "racers", running: true, isDefault: true, lastUsedAt: now - 86400 * 9),
            Gear(gearID: "never used", running: true)
        ]
    }

    @Test(arguments: ["Run", "TrailRun", "VirtualRun"])
    func aRunGetsItsRunningGearFirstThenDefaults(sport: String) {
        let order = EditGearOrder.sorted(gear, sportType: sport).map(\.gearID)
        #expect(order == ["racers", "trail shoes", "never used", "bike", "walking shoes"])
    }

    @Test(arguments: ["Ride", "Workout", "", nil] as [String?])
    func anythingElseGetsDefaultsFirstThenTheMostRecent(sport: String?) {
        let order = EditGearOrder.sorted(gear, sportType: sport).map(\.gearID)
        #expect(order == ["bike", "racers", "walking shoes", "trail shoes", "never used"])
    }
}

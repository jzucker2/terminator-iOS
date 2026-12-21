import Foundation
import Testing

@testable import TerminatorKit

/// The server web app's icon tables and sport labels (`app/services/labels.py` from its 0.60.0,
/// `sport_label` run on every sport type the app knows), and its sport groups and the sports each
/// kind of gear is for (`app/services/sports.py`, from its 0.90.0), as the server has them. When the server changes
/// them, copy them here, then change `ServerIcon` and `SportType` to match (and copy any new SVG
/// from its `static/icons.svg`).
@Suite("The server's icons and words")
struct ServerIconTests {
    static let sportIcons: [String: String] = [
        "AlpineSki": "snow",
        "BackcountrySki": "snow",
        "Canoeing": "paddle",
        "Crossfit": "weights",
        "EBikeRide": "ride",
        "EMountainBikeRide": "ride",
        "GravelRide": "ride",
        "Handcycle": "ride",
        "HighIntensityIntervalTraining": "workout",
        "Hike": "hike",
        "Kayaking": "paddle",
        "MountainBikeRide": "ride",
        "NordicSki": "snow",
        "Pilates": "yoga",
        "Ride": "ride",
        "RockClimbing": "hike",
        "Rowing": "paddle",
        "Run": "run",
        "Snowboard": "snow",
        "Snowshoe": "snow",
        "StandUpPaddling": "paddle",
        "Swim": "swim",
        "TrailRun": "run",
        "Velomobile": "ride",
        "VirtualRide": "ride",
        "VirtualRow": "paddle",
        "VirtualRun": "run",
        "Walk": "walk",
        "WeightTraining": "weights",
        "Workout": "workout",
        "Yoga": "yoga"
    ]

    static let gearIcons: [String: String] = [
        "bike": "ride",
        "other": "gear-other",
        "shoe": "shoe"
    ]

    static let presetIcons: [String: String] = [
        "Back & Bis": "curl",
        "Chest & Tris": "bench",
        "Leg Day": "squat",
        "Planks & Abs": "plank",
        "Post Run Stretch": "stretch"
    ]

    static let labels: [String: String] = [
        "AlpineSki": "Alpine Ski",
        "BackcountrySki": "Backcountry Ski",
        "Badminton": "Badminton",
        "Basketball": "Basketball",
        "Canoeing": "Canoeing",
        "Cricket": "Cricket",
        "Crossfit": "Crossfit",
        "Dance": "Dance",
        "EBikeRide": "E Bike Ride",
        "EMountainBikeRide": "E Mountain Bike Ride",
        "Elliptical": "Elliptical",
        "Golf": "Golf",
        "GravelRide": "Gravel Ride",
        "Handcycle": "Handcycle",
        "HighIntensityIntervalTraining": "High Intensity Interval Training",
        "Hike": "Hike",
        "IceSkate": "Ice Skate",
        "InlineSkate": "Inline Skate",
        "Kayaking": "Kayaking",
        "Kitesurf": "Kitesurf",
        "MountainBikeRide": "Mountain Bike Ride",
        "NordicSki": "Nordic Ski",
        "Padel": "Padel",
        "PhysicalTherapy": "Physical Therapy",
        "Pickleball": "Pickleball",
        "Pilates": "Pilates",
        "Racquetball": "Racquetball",
        "Ride": "Ride",
        "RockClimbing": "Rock Climbing",
        "RollerSki": "Roller Ski",
        "Rowing": "Rowing",
        "Run": "Run",
        "Sail": "Sail",
        "Skateboard": "Skateboard",
        "Snowboard": "Snowboard",
        "Snowshoe": "Snowshoe",
        "Soccer": "Soccer",
        "Squash": "Squash",
        "StairStepper": "Stair Stepper",
        "StandUpPaddling": "Stand Up Paddling",
        "Surfing": "Surfing",
        "Swim": "Swim",
        "TableTennis": "Table Tennis",
        "Tennis": "Tennis",
        "TrailRun": "Trail Run",
        "Velomobile": "Velomobile",
        "VirtualRide": "Virtual Ride",
        "VirtualRow": "Virtual Row",
        "VirtualRun": "Virtual Run",
        "Volleyball": "Volleyball",
        "Walk": "Walk",
        "WeightTraining": "Weight Training",
        "Wheelchair": "Wheelchair",
        "Windsurf": "Windsurf",
        "Workout": "Workout",
        "Yoga": "Yoga"
    ]

    @Test func eachSportGetsTheServersIcon() {
        #expect(ServerIcon.sports == Self.sportIcons)
        #expect(ServerIcon.generic == "activity")
        #expect(ServerIcon.forSport("Badminton") == "ServerIcon/activity")  // not listed
        #expect(ServerIcon.forSport(nil) == "ServerIcon/activity")
    }

    @Test func eachGearKindAndPresetGetsTheServersIcon() {
        #expect(ServerIcon.gear == Self.gearIcons)
        #expect(ServerIcon.presets == Self.presetIcons)
        #expect(ServerIcon.forGear(kind: "unknown") == "ServerIcon/gear-other")
        #expect(ServerIcon.forPreset("My own preset") == nil)
    }

    /// `SPORT_GROUPS` and `GROUP_ICONS` (from its 0.72.0), as `GET /labels`' `sport_groups` lists
    /// them: name, label, icon and sport types.
    static let sportGroups: [ServerGroup] = [
        ServerGroup(group: "Running", label: "Running", icon: "run", sportTypes: ["Run", "TrailRun", "VirtualRun"])
    ]

    struct ServerGroup {
        var group: String
        var label: String
        var icon: String
        var sportTypes: [String]
    }

    @Test func sportTypesCountTogetherAsTheServerGroupsThem() {
        #expect(SportGroup.all.map(\.name) == Self.sportGroups.map(\.group))
        for server in Self.sportGroups {
            let (group, label, icon, types) = (server.group, server.label, server.icon, server.sportTypes)
            let ours = SportGroup.named(group)
            #expect(ours?.label == label)
            #expect(ours?.icon == icon)
            #expect(ours?.sportTypes == types)
            #expect(!SportType.all.contains(group), "a group's name is never a sport type")
            #expect(SportType.displayName(group) == label)
            #expect(ServerIcon.forSport(group) == "ServerIcon/\(icon)")
            for type in types { #expect(SportGroup.countedAs(type) == group) }
        }
        #expect(SportGroup.countedAs("Ride") == "Ride")
        #expect(SportGroup.countedAs(nil) == nil)
    }

    /// `GEAR_SPORTS` (`app/services/sports.py`, from its 0.90.0), as `GET /labels`' `gear_kinds`
    /// list them in `sport_types`: the sport types done in each kind of gear.
    static let gearSports: [String: [String]] = [
        "shoe": ["Run", "TrailRun", "VirtualRun", "Walk", "Hike"],
        "bike": [
            "Ride", "GravelRide", "MountainBikeRide", "EBikeRide", "EMountainBikeRide", "VirtualRide", "Handcycle", "Velomobile"
        ],
        "other": []
    ]

    /// The quick menu offers only the kind the sport is done in, and none for a workout or yoga.
    @Test func eachSportGetsTheServersKindOfGear() {
        for sport in SportType.all {
            let server = Self.gearSports.first { $0.value.contains(sport) }?.key
            #expect(SportType.gearKind(sport) == server, "\(sport)")
        }
        for (kind, sports) in Self.gearSports { #expect(SportType.gearSports[kind, default: []] == Set(sports), "\(kind)") }
        #expect(SportType.gearKind("Workout") == nil && SportType.gearKind("Yoga") == nil && SportType.gearKind(nil) == nil)
    }

    @Test func everyIconUsedIsInTheCatalogList() {
        let used = Set(ServerIcon.sports.values).union(ServerIcon.gear.values).union(ServerIcon.presets.values)
            .union([ServerIcon.generic]).union(SportGroup.all.map(\.icon))
        #expect(used.isSubset(of: Set(ServerIcon.all)))
    }

    @Test func aWorkoutNamedLikeAPresetGetsThePresetsIcon() {
        #expect(ServerIcon.forActivity(sport: "Workout", presetName: "Leg Day", name: "Squats") == "ServerIcon/squat")
        #expect(ServerIcon.forActivity(sport: "Workout", presetName: nil, name: "Back & Bis") == "ServerIcon/curl")
        #expect(ServerIcon.forActivity(sport: "Workout", presetName: nil, name: "Evening Workout") == "ServerIcon/workout")
        #expect(ServerIcon.forActivity(sport: "Run", presetName: nil, name: "Morning Run") == "ServerIcon/run")
    }

    @Test func sportTypesReadAsTheServerWritesThem() {
        for sport in SportType.all {
            #expect(SportType.displayName(sport) == Self.labels[sport], "\(sport)")
        }
        #expect(SportType.displayName(nil) == "Other")
        #expect(SportType.displayName("") == "Other")
    }
}

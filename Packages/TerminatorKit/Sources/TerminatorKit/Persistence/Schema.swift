import CoreData
import Foundation
import SwiftData

/// The first version of the cache's schema. When a model changes, add a schema with the new
/// models and a stage in ``TerminatorMigrationPlan``. The cache can always be rebuilt from the
/// server, but not its queued changes, so prefer a migration to wiping it.
///
/// A model that changed later keeps its old shape here, frozen (``SchemaV1/CachedActivity``);
/// the others are shared with the later schemas.
public enum SchemaV1: VersionedSchema {
    public static let versionIdentifier = Schema.Version(1, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            SchemaV1.CachedActivity.self, CachedMeasurement.self, CachedDay.self, SchemaV2.CachedProfile.self,
            SchemaV7.PendingOperation.self, SyncIssue.self
        ]
    }

    /// An activity before 0.3.0: no description, commute or trainer. Don't change it: the
    /// migration reads stores of this shape.
    @Model
    public final class CachedActivity {
        #Index<CachedActivity>([\.startDate])

        @Attribute(.unique) public var remoteID: UUID
        public var stravaID: Int64
        public var displayName: String
        public var sportType: String?
        public var startDate: Date?
        public var distanceMeters: Double?
        public var movingTimeSeconds: Int?
        public var elapsedTimeSeconds: Int?
        public var elevationGainMeters: Double?
        public var averageHeartrate: Double?
        public var gearID: String?
        public var presetName: String?
        public var attribution: String?
        public var isGenericName: Bool
        public var syncStateRaw: String

        init(remoteID: UUID, stravaID: Int64, displayName: String, startDate: Date?, gearID: String?) {
            self.remoteID = remoteID
            self.stravaID = stravaID
            self.displayName = displayName
            self.startDate = startDate
            self.gearID = gearID
            isGenericName = false
            syncStateRaw = SyncState.synced.rawValue
        }
    }
}

/// 0.3.0: activities keep their description, commute and trainer, so they can be edited.
public enum SchemaV2: VersionedSchema {
    public static let versionIdentifier = Schema.Version(2, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            SchemaV3.CachedActivity.self, CachedMeasurement.self, CachedDay.self, SchemaV2.CachedProfile.self,
            SchemaV7.PendingOperation.self, SyncIssue.self
        ]
    }

    /// The profile before 0.5.0: no week start. Don't change it: the migration reads stores of
    /// this shape.
    @Model
    public final class CachedProfile {
        @Attribute(.unique) public var userID: UUID
        public var email: String
        public var fullName: String?
        public var units: String
        public var notifyNewActivities: Bool
        public var notifyAlways: Bool
        public var dailyStepGoal: Int?
        public var lastSyncedAt: Date?

        init(userID: UUID, email: String, units: String) {
            self.userID = userID
            self.email = email
            self.units = units
            notifyNewActivities = true
            notifyAlways = false
        }
    }
}

/// 0.5.0: the profile keeps the user's week start, for Home's "This week".
public enum SchemaV3: VersionedSchema {
    public static let versionIdentifier = Schema.Version(3, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            SchemaV3.CachedActivity.self, CachedMeasurement.self, CachedDay.self, SchemaV8.CachedProfile.self,
            SchemaV7.PendingOperation.self, SyncIssue.self
        ]
    }

    /// An activity from 0.3.0 to 0.5.0: no `missing`. Don't change it: the migration reads stores
    /// of this shape (SchemaV2's too).
    @Model
    public final class CachedActivity {
        #Index<CachedActivity>([\.startDate])

        @Attribute(.unique) public var remoteID: UUID
        public var stravaID: Int64
        public var displayName: String
        public var sportType: String?
        public var startDate: Date?
        public var distanceMeters: Double?
        public var movingTimeSeconds: Int?
        public var elapsedTimeSeconds: Int?
        public var elevationGainMeters: Double?
        public var averageHeartrate: Double?
        public var gearID: String?
        public var presetName: String?
        public var activityDescription: String?
        public var commute: Bool?
        public var trainer: Bool?
        public var attribution: String?
        public var isGenericName: Bool
        public var syncStateRaw: String

        init(remoteID: UUID, stravaID: Int64, displayName: String, sportType: String?, startDate: Date?) {
            self.remoteID = remoteID
            self.stravaID = stravaID
            self.displayName = displayName
            self.sportType = sportType
            self.startDate = startDate
            isGenericName = false
            syncStateRaw = SyncState.synced.rawValue
        }
    }
}

/// 0.6.0: activities keep what they're missing, for Home's "Needs doing".
public enum SchemaV4: VersionedSchema {
    public static let versionIdentifier = Schema.Version(4, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            SchemaV9.CachedActivity.self, CachedMeasurement.self, CachedDay.self, SchemaV8.CachedProfile.self,
            SchemaV7.PendingOperation.self, SyncIssue.self
        ]
    }
}

/// 0.7.0: gear, injuries and their check-ins, for the Profile tab. New models only: the others
/// are SchemaV4's.
public enum SchemaV5: VersionedSchema {
    public static let versionIdentifier = Schema.Version(5, 0, 0)

    public static var models: [any PersistentModel.Type] {
        SchemaV4.models + [CachedGear.self, CachedInjury.self, CachedCheckIn.self]
    }
}

/// 0.10.0: what Home shows from `GET /home` (the Strava account's freshness, the workout
/// rotation). A new model only: the others are SchemaV5's.
public enum SchemaV6: VersionedSchema {
    public static let versionIdentifier = Schema.Version(6, 0, 0)

    public static var models: [any PersistentModel.Type] {
        SchemaV5.models + [CachedHome.self]
    }
}

/// 0.12.0: the workout rotation's rules, set up in the Profile tab. A new model only: the others
/// are SchemaV6's.
public enum SchemaV7: VersionedSchema {
    public static let versionIdentifier = Schema.Version(7, 0, 0)

    public static var models: [any PersistentModel.Type] {
        SchemaV6.models + [CachedRotation.self]
    }

    /// A queued change before 0.18.0: no `nextAttemptAt`. Don't change it: the migration reads
    /// stores of this shape (SchemaV1's to SchemaV6's too).
    @Model
    public final class PendingOperation {
        @Attribute(.unique) public var id: UUID
        public var createdAt: Date
        public var entityKey: String
        public var payload: Data
        public var attempts: Int
        public var lastError: String?

        init(operation: OutboxOperation, createdAt: Date = .now) throws {
            id = UUID()
            self.createdAt = createdAt
            entityKey = operation.entityKey
            payload = try JSONCoding.makeEncoder().encode(operation)
            attempts = 0
        }

        var operation: OutboxOperation? {
            try? JSONCoding.makeDecoder().decode(OutboxOperation.self, from: payload)
        }
    }
}

/// 0.18.0: a queued change the server keeps failing waits before its next try, and when that is
/// is stored (``PendingOperation/nextAttemptAt``). Only that changed: the other models are
/// SchemaV7's.
public enum SchemaV8: VersionedSchema {
    public static let versionIdentifier = Schema.Version(8, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            SchemaV9.CachedActivity.self, CachedMeasurement.self, CachedDay.self, SchemaV8.CachedProfile.self,
            PendingOperation.self, SyncIssue.self, CachedGear.self, CachedInjury.self, CachedCheckIn.self,
            CachedHome.self, CachedRotation.self
        ]
    }

    /// The profile from 0.5.0 to 0.22.0: no notification switches, server copy or sync state.
    /// Don't change it: the migration reads stores of this shape (SchemaV3's to SchemaV7's too).
    @Model
    public final class CachedProfile {
        @Attribute(.unique) public var userID: UUID
        public var email: String
        public var fullName: String?
        public var units: String
        public var notifyNewActivities: Bool
        public var notifyAlways: Bool
        public var dailyStepGoal: Int?
        public var lastSyncedAt: Date?
        public var weekStart: String?

        init(userID: UUID, email: String, units: String) {
            self.userID = userID
            self.email = email
            self.units = units
            notifyNewActivities = true
            notifyAlways = false
        }
    }
}

/// 0.22.0: preferences change offline, through the outbox. The profile keeps the notification
/// switches, the stretch reminder and when each kind was last sent (so Settings works from the
/// cache), the server's preferences as last pulled or answered (``CachedProfile/serverPreferences``,
/// shown again when a queued change is refused), and its sync state. Only the profile changed:
/// the other models are SchemaV8's.
public enum SchemaV9: VersionedSchema {
    public static let versionIdentifier = Schema.Version(9, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            SchemaV9.CachedActivity.self, CachedMeasurement.self, CachedDay.self, SchemaV9.CachedProfile.self,
            PendingOperation.self, SyncIssue.self, CachedGear.self, CachedInjury.self, CachedCheckIn.self,
            CachedHome.self, CachedRotation.self
        ]
    }

    /// An activity from 0.6.0 to 0.22.0: no `detailsFetchedAt`. Don't change it: the migration
    /// reads stores of this shape (SchemaV4's to SchemaV8's too).
    @Model
    public final class CachedActivity {
        #Index<CachedActivity>([\.startDate])

        @Attribute(.unique) public var remoteID: UUID
        public var stravaID: Int64
        public var displayName: String
        public var sportType: String?
        public var startDate: Date?
        public var distanceMeters: Double?
        public var movingTimeSeconds: Int?
        public var elapsedTimeSeconds: Int?
        public var elevationGainMeters: Double?
        public var averageHeartrate: Double?
        public var gearID: String?
        public var presetName: String?
        public var activityDescription: String?
        public var commute: Bool?
        public var trainer: Bool?
        public var attribution: String?
        public var isGenericName: Bool
        public var syncStateRaw: String
        public var missingRaw: String?

        init(remoteID: UUID, stravaID: Int64, displayName: String) {
            self.remoteID = remoteID
            self.stravaID = stravaID
            self.displayName = displayName
            isGenericName = false
            syncStateRaw = SyncState.synced.rawValue
        }
    }

    /// The profile in 0.22.0: no sync-finishing or check-in reminder preferences. Don't change
    /// it: the migration reads stores of this shape.
    @Model
    public final class CachedProfile {
        @Attribute(.unique) public var userID: UUID
        public var email: String
        public var fullName: String?
        public var units: String
        public var notifyNewActivities: Bool
        public var notifyAlways: Bool
        public var dailyStepGoal: Int?
        public var lastSyncedAt: Date?
        public var weekStart: String?
        public var notifyRunAlways: Bool?
        public var notifyRunShoes: Bool?
        public var notifyRunRename: Bool?
        public var notifyWorkout: Bool?
        public var notifyYoga: Bool?
        public var stretchReminders: Bool?
        public var stretchWindowHours: Int?
        public var runShoesNotifiedAt: Date?
        public var runRenameNotifiedAt: Date?
        public var workoutNotifiedAt: Date?
        public var yogaNotifiedAt: Date?
        public var runStretchNotifiedAt: Date?
        public var serverPreferencesData: Data?
        public var syncStateRaw: String?

        init(userID: UUID, email: String, units: String) {
            self.userID = userID
            self.email = email
            self.units = units
            notifyNewActivities = true
            notifyAlways = false
        }
    }
}

/// 0.23.0: the server's 0.68.0. The profile keeps the two new kinds of notification's switches,
/// the check-in reminder's hour and when each was last sent; an activity keeps when its full
/// details were fetched (``CachedActivity/detailsFetchedAt``), for its page's button. Only those
/// two changed: the other models are SchemaV9's.
public enum SchemaV10: VersionedSchema {
    public static let versionIdentifier = Schema.Version(10, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            SchemaV10.CachedActivity.self, CachedMeasurement.self, CachedDay.self, SchemaV10.CachedProfile.self,
            PendingOperation.self, SyncIssue.self, CachedGear.self, CachedInjury.self, CachedCheckIn.self,
            CachedHome.self, CachedRotation.self
        ]
    }

    /// An activity in 0.23.0: when its full details were fetched, but none of what they add.
    /// Don't change it: the migration reads stores of this shape.
    @Model
    public final class CachedActivity {
        #Index<CachedActivity>([\.startDate])

        @Attribute(.unique) public var remoteID: UUID
        public var stravaID: Int64
        public var displayName: String
        public var sportType: String?
        public var startDate: Date?
        public var distanceMeters: Double?
        public var movingTimeSeconds: Int?
        public var elapsedTimeSeconds: Int?
        public var elevationGainMeters: Double?
        public var averageHeartrate: Double?
        public var gearID: String?
        public var presetName: String?
        public var activityDescription: String?
        public var commute: Bool?
        public var trainer: Bool?
        public var attribution: String?
        public var isGenericName: Bool
        public var syncStateRaw: String
        public var missingRaw: String?
        public var detailsFetchedAt: Date?

        init(remoteID: UUID, stravaID: Int64, displayName: String) {
            self.remoteID = remoteID
            self.stravaID = stravaID
            self.displayName = displayName
            isGenericName = false
            syncStateRaw = SyncState.synced.rawValue
        }
    }

    /// The profile in 0.23.0: no time zone. Don't change it: the migration reads stores of this
    /// shape.
    @Model
    public final class CachedProfile {
        @Attribute(.unique) public var userID: UUID
        public var email: String
        public var fullName: String?
        public var units: String
        public var notifyNewActivities: Bool
        public var notifyAlways: Bool
        public var dailyStepGoal: Int?
        public var lastSyncedAt: Date?
        public var weekStart: String?
        public var notifyRunAlways: Bool?
        public var notifyRunShoes: Bool?
        public var notifyRunRename: Bool?
        public var notifyWorkout: Bool?
        public var notifyYoga: Bool?
        public var stretchReminders: Bool?
        public var stretchWindowHours: Int?
        public var runShoesNotifiedAt: Date?
        public var runRenameNotifiedAt: Date?
        public var workoutNotifiedAt: Date?
        public var yogaNotifiedAt: Date?
        public var runStretchNotifiedAt: Date?
        public var notifySyncDone: Bool?
        public var checkInReminders: Bool?
        public var checkInReminderHour: Int?
        public var syncDoneNotifiedAt: Date?
        public var checkInNotifiedAt: Date?
        public var serverPreferencesData: Data?
        public var syncStateRaw: String?

        init(userID: UUID, email: String, units: String) {
            self.userID = userID
            self.email = email
            self.units = units
            notifyNewActivities = true
            notifyAlways = false
        }
    }
}

/// 0.24.0: the server's 0.69.0. The profile keeps the account's time zone
/// (``CachedProfile/timeZone``); an activity keeps what its full details add: calories,
/// temperature and perceived exertion, and its laps, splits and best efforts
/// (``CachedActivity/details``). Only those two changed: the other models are SchemaV10's.
public enum SchemaV11: VersionedSchema {
    public static let versionIdentifier = Schema.Version(11, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            CachedActivity.self, CachedMeasurement.self, CachedDay.self, SchemaV11.CachedProfile.self,
            PendingOperation.self, SyncIssue.self, CachedGear.self, CachedInjury.self, CachedCheckIn.self,
            CachedHome.self, CachedRotation.self
        ]
    }

    /// The profile in 0.24.0 to 0.26.0: no measurement goals, nor whether the user is an admin.
    /// Don't change it: the migration reads stores of this shape.
    @Model
    public final class CachedProfile {
        @Attribute(.unique) public var userID: UUID
        public var email: String
        public var fullName: String?
        public var units: String
        public var notifyNewActivities: Bool
        public var notifyAlways: Bool
        public var dailyStepGoal: Int?
        public var lastSyncedAt: Date?
        public var weekStart: String?
        public var notifyRunAlways: Bool?
        public var notifyRunShoes: Bool?
        public var notifyRunRename: Bool?
        public var notifyWorkout: Bool?
        public var notifyYoga: Bool?
        public var stretchReminders: Bool?
        public var stretchWindowHours: Int?
        public var runShoesNotifiedAt: Date?
        public var runRenameNotifiedAt: Date?
        public var workoutNotifiedAt: Date?
        public var yogaNotifiedAt: Date?
        public var runStretchNotifiedAt: Date?
        public var notifySyncDone: Bool?
        public var checkInReminders: Bool?
        public var checkInReminderHour: Int?
        public var syncDoneNotifiedAt: Date?
        public var checkInNotifiedAt: Date?
        public var timeZone: String?
        public var serverPreferencesData: Data?
        public var syncStateRaw: String?

        init(userID: UUID, email: String, units: String) {
            self.userID = userID
            self.email = email
            self.units = units
            notifyNewActivities = true
            notifyAlways = false
        }
    }
}

/// 0.27.0: the server's 0.71.0. The profile keeps each kind's measurement goal
/// (``CachedProfile/measurementGoalsJSON``) and whether the user is one of the server's admins
/// (``CachedProfile/isSuperuser``). Only the profile changed: the other models are SchemaV11's.
public enum SchemaV12: VersionedSchema {
    public static let versionIdentifier = Schema.Version(12, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            CachedActivity.self, CachedMeasurement.self, CachedDay.self, CachedProfile.self,
            PendingOperation.self, SyncIssue.self, CachedGear.self, CachedInjury.self, CachedCheckIn.self,
            CachedHome.self, CachedRotation.self
        ]
    }
}

public enum TerminatorMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] {
        [SchemaV1.self, SchemaV2.self, SchemaV3.self, SchemaV4.self, SchemaV5.self, SchemaV6.self, SchemaV7.self,
         SchemaV8.self, SchemaV9.self, SchemaV10.self, SchemaV11.self, SchemaV12.self]
    }

    public static var stages: [MigrationStage] {
        // Each added only optional properties or new models, which a lightweight migration
        // fills with nil or leaves empty; the next pull fills them in. (SchemaV8's
        // `nextAttemptAt` stays nil: a queued change waits only once a try of it fails. SchemaV9's
        // and SchemaV10's profile fields stay nil until the next pull: Settings shows the switches
        // once it has. SchemaV10's `detailsFetchedAt` too: no activity offers the button until then.
        // SchemaV11's time zone and full details likewise: the first pull, a full one, fills them.
        // SchemaV12's goals and admin flag too: no change is coloured, nor full sync offered, till then.)
        [
            .lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self),
            .lightweight(fromVersion: SchemaV2.self, toVersion: SchemaV3.self),
            .lightweight(fromVersion: SchemaV3.self, toVersion: SchemaV4.self),
            .lightweight(fromVersion: SchemaV4.self, toVersion: SchemaV5.self),
            .lightweight(fromVersion: SchemaV5.self, toVersion: SchemaV6.self),
            .lightweight(fromVersion: SchemaV6.self, toVersion: SchemaV7.self),
            .lightweight(fromVersion: SchemaV7.self, toVersion: SchemaV8.self),
            .lightweight(fromVersion: SchemaV8.self, toVersion: SchemaV9.self),
            .lightweight(fromVersion: SchemaV9.self, toVersion: SchemaV10.self),
            .lightweight(fromVersion: SchemaV10.self, toVersion: SchemaV11.self),
            .lightweight(fromVersion: SchemaV11.self, toVersion: SchemaV12.self)
        ]
    }
}

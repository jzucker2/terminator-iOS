import Foundation
import SwiftData

// The later schema versions, from SchemaV11 (Schema.swift grew past SwiftLint's length): add a
// new one here, and its stage in ``TerminatorMigrationPlan`` (Schema.swift).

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

/// 0.33.0: the server's 0.77.0. Records' last answer for each period (``CachedRecords``), so
/// Records shows offline. A new model only: the others are SchemaV12's.
public enum SchemaV13: VersionedSchema {
    public static let versionIdentifier = Schema.Version(13, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            CachedActivity.self, CachedMeasurement.self, CachedDay.self, CachedProfile.self,
            PendingOperation.self, SyncIssue.self, CachedGear.self, CachedInjury.self, CachedCheckIn.self,
            CachedHome.self, CachedRotation.self, CachedRecords.self
        ]
    }
}

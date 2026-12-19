import Foundation

/// What Apple Health gives ``HealthSync``: HealthKit's calls and nothing else, so what's decided
/// around them (what's watched, which upload runs, when anchors are kept) is tested on the Mac
/// against ``FakeHealthSource``. The app's is `HealthKitSource`.
public protocol HealthSource: Sendable {
    /// Asks to read the kinds' types. Health asks only about types it hasn't asked about before.
    func requestAuthorization(for kinds: [HealthSyncKind]) async throws

    /// Watches these types (HealthKit identifiers) for new samples, calling `onChange` for each,
    /// in place of what was watched before; none stops watching. Done at once, without a wait,
    /// so two callers can't interleave halfway through.
    func observe(_ identifiers: [String], onChange: @escaping @Sendable () async -> Void)

    /// Turns HealthKit waking the app for a type on (at most hourly) or off; false if HealthKit
    /// refused, so it's asked again next time.
    func setBackgroundDelivery(_ on: Bool, for identifier: String) async -> Bool

    /// What's new in a measurement kind since the anchor (nil: everything), and what was deleted.
    func readMeasurements(_ kind: HealthMeasurementKind, since anchor: Data?) async throws -> MeasurementRead

    /// The kinds' totals for each day from `first` through `last`, days in the phone's time zone,
    /// with running steps if asked (they come with steps).
    func dailyTotals(_ kinds: Set<DailyTotalKind>, from first: DayKey, through last: DayKey) async throws -> [DailyTotalUpload]

    /// The oldest day the kinds have anything on, nil when they have nothing: where a backfill
    /// of everything starts.
    func earliestDay(of kinds: Set<DailyTotalKind>) async throws -> DayKey?
}

/// One read of a measurement kind.
public struct MeasurementRead: Sendable, Equatable {
    public var samples: [HealthSampleUpload]
    /// Ids of samples deleted in Health since the anchor.
    public var deleted: [String]
    /// Where the next read starts, kept only once the server has taken the upload.
    public var anchor: Data?

    public init(samples: [HealthSampleUpload] = [], deleted: [String] = [], anchor: Data? = nil) {
        self.samples = samples
        self.deleted = deleted
        self.anchor = anchor
    }
}

/// What the last Health upload did, for Settings.
public struct HealthUploadSummary: Equatable, Sendable {
    public var finishedAt: Date
    public var samples: Int
    public var deleted: Int
    public var days: Int
    public var refused: Int
    public var error: String?

    public init(
        finishedAt: Date = .now, samples: Int = 0, deleted: Int = 0, days: Int = 0, refused: Int = 0, error: String? = nil
    ) {
        self.finishedAt = finishedAt
        self.samples = samples
        self.deleted = deleted
        self.days = days
        self.refused = refused
        self.error = error
    }
}

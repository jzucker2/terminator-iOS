import Foundation
import SwiftData

/// A bike or pair of shoes, as the server last sent it, plus the user's settings not sent yet.
@Model
public final class CachedGear {
    /// Strava's id (`g…` shoes, `b…` bikes).
    @Attribute(.unique) public var gearID: String
    public var kind: String
    public var name: String?
    public var brandName: String?
    public var modelName: String?
    public var gearDescription: String?
    public var primary: Bool?
    public var retired: Bool?
    public var distanceMeters: Double?
    public var deletedInStrava: Bool
    /// The user's settings as shown: the server's (below), with what's queued on top.
    public var isActive: Bool?
    public var isRunning: Bool?
    public var localDefault: Bool
    /// The server's values for them, as last sent: what's shown again when a queued change is
    /// replaced or refused (a default taken back gives the old default back).
    public var serverIsActive: Bool?
    public var serverIsRunning: Bool?
    public var serverLocalDefault: Bool
    public var activityCount: Int
    public var activityDistanceMeters: Double
    public var firstUsedAt: Date?
    public var lastUsedAt: Date?
    /// The default of its kind: worked out here as the server does (``SyncStore``), so a new
    /// default shows at once.
    public var isDefault: Bool
    public var syncStateRaw: String

    public var syncState: SyncState {
        get { SyncState(rawValue: syncStateRaw) ?? .synced }
        set { syncStateRaw = newValue.rawValue }
    }

    /// In use: the user's say, or Strava's (not retired).
    public var active: Bool { isActive ?? (retired != true) }
    /// Offered for runs: the user's say, or its kind's (shoes are).
    public var running: Bool { isRunning ?? (kind == "shoe") }

    public var displayName: String {
        GearDTO.displayName(id: gearID, name: name, brandName: brandName, modelName: modelName)
    }

    /// Its brand and model, when its name is something else.
    public var madeBy: String? {
        let made = [brandName, modelName].compactMap(\.self).joined(separator: " ")
        return made.isEmpty || made == displayName ? nil : made
    }

    init(dto: GearDTO) {
        gearID = dto.id
        kind = dto.kind
        deletedInStrava = false
        localDefault = false
        serverLocalDefault = false
        activityCount = 0
        activityDistanceMeters = 0
        isDefault = false
        syncStateRaw = SyncState.synced.rawValue
        update(from: dto)
    }

    func update(from dto: GearDTO) {
        kind = dto.kind
        name = dto.name
        brandName = dto.brandName
        modelName = dto.modelName
        gearDescription = dto.description
        primary = dto.primary
        retired = dto.retired
        distanceMeters = dto.distanceMeters
        deletedInStrava = dto.deletedInStrava
        isActive = dto.isActive
        isRunning = dto.isRunning
        localDefault = dto.localDefault
        serverIsActive = dto.isActive
        serverIsRunning = dto.isRunning
        serverLocalDefault = dto.localDefault
        activityCount = dto.activityCount
        activityDistanceMeters = dto.activityDistanceMeters
        firstUsedAt = dto.firstUsedAt
        lastUsedAt = dto.lastUsedAt
        isDefault = dto.isDefault
    }

    /// Back to the server's settings, before what's queued is shown again.
    func showServerSettings() {
        isActive = serverIsActive
        isRunning = serverIsRunning
        localDefault = serverLocalDefault
    }

    /// Shows a setting before the server has it. A new default's others of its kind stop being
    /// it: ``SyncStore`` does that, as it needs them all.
    func apply(_ change: GearChange) {
        switch change {
        case let .active(value): isActive = value
        case let .running(value): isRunning = value
        case let .localDefault(value): localDefault = value
        }
    }
}

/// An injury, as the server last sent it, or made here and not sent yet. Health information:
/// never logged, and kept out of bug reports.
@Model
public final class CachedInjury {
    /// This row's own id: one made offline has no server id yet. A pulled one's is its server id.
    @Attribute(.unique) public var localID: UUID
    public var remoteID: UUID?
    public var name: String
    public var bodyPart: String?
    public var sideRaw: String?
    /// `yyyy-MM-dd` (a ``DayKey``), as the server's dates.
    public var startedOn: String
    /// nil while it lasts.
    public var endedOn: String?
    public var note: String?
    public var createdAt: Date
    public var syncStateRaw: String

    public var syncState: SyncState {
        get { SyncState(rawValue: syncStateRaw) ?? .synced }
        set { syncStateRaw = newValue.rawValue }
    }

    public var side: InjurySide? { sideRaw.flatMap(InjurySide.init(rawValue:)) }
    public var isCurrent: Bool { endedOn == nil }

    /// What its row shows: waiting if its own change is, or one of its check-ins (given; others
    /// are ignored) is still waiting to be sent.
    public func rowState(checkIns: [CachedCheckIn]) -> SyncState {
        guard syncState == .synced else { return syncState }
        return checkIns.contains { $0.injuryLocalID == localID && $0.syncState != .synced } ? .pendingUpdate : .synced
    }
    public var startDay: DayKey? { DayKey(rawValue: startedOn) }
    public var endDay: DayKey? { endedOn.flatMap(DayKey.init(rawValue:)) }
    /// "Knee (left)".
    public var place: String? { InjuryRules.place(bodyPart: bodyPart, side: side) }

    public var fields: InjuryFields {
        InjuryFields(
            name: name, bodyPart: bodyPart, side: side, startedOn: startDay ?? DayKey(date: createdAt), endedOn: endDay,
            note: note
        )
    }

    init(localID: UUID, remoteID: UUID?, fields: InjuryFields, createdAt: Date, syncState: SyncState) {
        self.localID = localID
        self.remoteID = remoteID
        name = fields.name
        startedOn = fields.startedOn.rawValue
        self.createdAt = createdAt
        syncStateRaw = syncState.rawValue
        apply(fields)
    }

    func apply(_ fields: InjuryFields) {
        name = fields.name
        bodyPart = fields.bodyPart
        sideRaw = fields.side?.rawValue
        startedOn = fields.startedOn.rawValue
        endedOn = fields.endedOn?.rawValue
        note = fields.note
    }
}

/// A check-in on an injury, as the server last sent it, or made here and not sent yet.
@Model
public final class CachedCheckIn {
    #Index<CachedCheckIn>([\.injuryLocalID])

    @Attribute(.unique) public var localID: UUID
    public var remoteID: UUID?
    /// Its injury's ``CachedInjury/localID``.
    public var injuryLocalID: UUID
    /// `yyyy-MM-dd`.
    public var checkedOn: String
    public var pain: Int?
    public var feelingRaw: String?
    public var note: String?
    public var createdAt: Date
    public var syncStateRaw: String

    public var syncState: SyncState {
        get { SyncState(rawValue: syncStateRaw) ?? .synced }
        set { syncStateRaw = newValue.rawValue }
    }

    public var feeling: CheckInFeeling? { feelingRaw.flatMap(CheckInFeeling.init(rawValue:)) }
    public var day: DayKey? { DayKey(rawValue: checkedOn) }

    init(localID: UUID, remoteID: UUID?, injuryLocalID: UUID, fields: CheckInFields, createdAt: Date, syncState: SyncState) {
        self.localID = localID
        self.remoteID = remoteID
        self.injuryLocalID = injuryLocalID
        checkedOn = fields.checkedOn.rawValue
        pain = fields.pain
        feelingRaw = fields.feeling?.rawValue
        note = fields.note
        self.createdAt = createdAt
        syncStateRaw = syncState.rawValue
    }

    convenience init(dto: CheckInDTO, injuryLocalID: UUID) {
        self.init(
            localID: dto.id, remoteID: dto.id, injuryLocalID: injuryLocalID,
            fields: CheckInFields(checkedOn: dto.checkedOn, pain: dto.pain, feeling: dto.feeling, note: dto.note),
            createdAt: dto.createdAt, syncState: .synced
        )
    }

    func update(from dto: CheckInDTO) {
        remoteID = dto.id
        checkedOn = dto.checkedOn.rawValue
        pain = dto.pain
        feelingRaw = dto.feeling?.rawValue
        note = dto.note
        createdAt = dto.createdAt
    }
}

// Predicates the views query with: what isn't waiting to be deleted.
public extension CachedInjury {
    static var visible: Predicate<CachedInjury> {
        let deleted = SyncState.pendingDelete.rawValue
        return #Predicate { $0.syncStateRaw != deleted }
    }
}

public extension CachedCheckIn {
    static func visible(of injury: UUID) -> Predicate<CachedCheckIn> {
        let deleted = SyncState.pendingDelete.rawValue
        return #Predicate { $0.injuryLocalID == injury && $0.syncStateRaw != deleted }
    }

    static var allVisible: Predicate<CachedCheckIn> {
        let deleted = SyncState.pendingDelete.rawValue
        return #Predicate { $0.syncStateRaw != deleted }
    }
}

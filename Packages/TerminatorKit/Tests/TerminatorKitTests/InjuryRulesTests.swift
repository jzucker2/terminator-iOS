import Foundation
import Testing
@testable import TerminatorKit

@Suite("Injury rules and the gear and injury wire types")
struct InjuryRulesTests {
    let today = DayKey(rawValue: "2026-12-15")!
    func day(_ raw: String) -> DayKey { DayKey(rawValue: raw)! }

    @Test func injuriesAreTidiedAndCheckedAsTheServerDoes() throws {
        let tidy = try InjuryRules.validated(
            InjuryFields(name: " Runner's knee ", bodyPart: "  ", startedOn: day("2026-12-01"), note: " "), today: today
        )
        #expect(tidy.name == "Runner's knee" && tidy.bodyPart == nil && tidy.note == nil)
        #expect(throws: InjuryRules.Problem.self) {
            try InjuryRules.validated(InjuryFields(name: "Knee", startedOn: day("2026-12-16")), today: today)
        }
        #expect(throws: InjuryRules.Problem.self) {
            try InjuryRules.validated(
                InjuryFields(name: "Knee", startedOn: day("2026-12-10"), endedOn: day("2026-12-09")), today: today
            )
        }
        #expect(throws: InjuryRules.Problem.self) {
            try InjuryRules.validated(InjuryFields(name: String(repeating: "a", count: 101), startedOn: today), today: today)
        }
        #expect(throws: InjuryRules.Problem.self) {
            try InjuryRules.validated(
                InjuryFields(name: "Knee", startedOn: day("2026-12-10")), firstCheckIn: day("2026-12-05"), today: today
            )
        }
    }

    @Test func aCheckInsPainStartsWhereTheLastScoredOneLeftIt() {
        #expect(InjuryRules.startingPain(after: []) == 5)  // the first: the middle
        #expect(InjuryRules.startingPain(after: [7, 3]) == 7)  // newest first
        #expect(InjuryRules.startingPain(after: [nil, 2]) == 2)  // the last one without a score is skipped
        #expect(InjuryRules.startingPain(after: [nil, nil]) == 5)
        #expect(InjuryRules.startingPain(after: [12]) == 10)  // kept in range
    }

    @Test func lengthsCountAsTheServersPythonDoes() throws {
        // "é" written as e and a combining accent: one character to Swift, two code points.
        let name = String(repeating: "e\u{301}", count: 60)
        #expect(name.count == 60)
        #expect(throws: InjuryRules.Problem.self) {
            try InjuryRules.validated(InjuryFields(name: name, startedOn: today), today: today)
        }
    }

    @Test func checkInsNeedSomethingAndADayInRange() throws {
        let started = day("2026-12-01")
        #expect(try InjuryRules.validated(CheckInFields(checkedOn: today, note: " ok "), startedOn: started, today: today).note == "ok")
        #expect(throws: InjuryRules.Problem.self) {
            try InjuryRules.validated(CheckInFields(checkedOn: today, note: "  "), startedOn: started, today: today)
        }
        #expect(throws: InjuryRules.Problem.self) {
            try InjuryRules.validated(CheckInFields(checkedOn: today, pain: 11), startedOn: started, today: today)
        }
        #expect(throws: InjuryRules.Problem.self) {
            try InjuryRules.validated(CheckInFields(checkedOn: day("2026-11-30"), pain: 2), startedOn: started, today: today)
        }
    }

    @Test func aPlaceReadsAsTheServerShowsIt() {
        #expect(InjuryRules.place(bodyPart: "Knee", side: .left) == "Knee (left)")
        #expect(InjuryRules.place(bodyPart: "Back", side: nil) == "Back")
        #expect(InjuryRules.place(bodyPart: nil, side: nil) == nil)
    }

    @Test func anInjurysChangeSendsNullsToClearFields() throws {
        let fields = InjuryFields(name: "Knee", startedOn: today)
        let json = try #require(String(data: JSONCoding.makeEncoder().encode(fields), encoding: .utf8))
        #expect(json.contains(#""ended_on":null"#))
        #expect(json.contains(#""body_part":null"#))
    }

    @Test func aNewInjurySendsItsClientIDBesideItsFields() throws {
        let id = try #require(UUID(uuidString: "3F2B8C1D-6E4A-4F0B-9A7C-2D5E8F1A3B6C"))
        let request = API.addInjury(InjuryFields(name: "Knee", startedOn: today), clientID: id)
        let json = try #require(request.body.flatMap { String(data: $0, encoding: .utf8) })
        #expect(json.contains(#""client_id":"3F2B8C1D-6E4A-4F0B-9A7C-2D5E8F1A3B6C""#))
        #expect(json.contains(#""name":"Knee""#) && json.contains(#""ended_on":null"#))
        let checkIn = API.addCheckIn(id, CheckInFields(checkedOn: today, pain: 2), clientID: id)
        #expect(checkIn.body.flatMap { String(data: $0, encoding: .utf8) }?.contains(#""client_id":"3F2B8C1D"#) == true)
    }

    @Test func aGearSettingSendsOnlyItsField() throws {
        let body = try JSONCoding.makeEncoder().encode(GearUpdateBody(change: .active(nil)))
        #expect(String(data: body, encoding: .utf8) == #"{"is_active":null}"#)
        let local = try JSONCoding.makeEncoder().encode(GearUpdateBody(change: .localDefault(true)))
        #expect(String(data: local, encoding: .utf8) == #"{"local_default":true}"#)
    }

    @Test func gearDecodesAsTheServerSendsIt() throws {
        let json = """
        [{"strava_id": "g1", "kind": "shoe", "name": null, "brand_name": "Example", "model_name": "Pace", "primary": true,
          "retired": false, "distance_m": 1000.5, "deleted_in_strava": false, "is_active": null, "is_running": null,
          "local_default": false, "activity_count": 3, "activity_distance_m": 900.0, "first_used_at": "2026-01-02T08:00:00.123456Z",
          "last_used_at": null, "default": true, "active": true, "running": true, "fetched_at": "2026-01-02T08:00:00Z"}]
        """
        let gear = try #require(try JSONCoding.makeDecoder().decode([GearDTO].self, from: Data(json.utf8)).first)
        #expect(gear.displayName == "Example Pace" && gear.isDefault && gear.activityCount == 3)
        #expect(gear.distanceMeters == 1000.5 && gear.firstUsedAt != nil)
    }

    @Test func injuriesDecodeAsTheServerSendsThem() throws {
        let json = """
        {"id": "6f0c1d2e-8a4b-4c3d-9e5f-1a2b3c4d5e6f", "name": "Sprained ankle", "body_part": "Ankle", "side": "left",
         "started_on": "2026-12-01", "ended_on": null, "note": null, "created_at": "2026-12-01T10:00:00.123456Z",
         "last_check_in": {"id": "7f0c1d2e-8a4b-4c3d-9e5f-1a2b3c4d5e6f", "checked_on": "2026-12-03", "pain": 4,
          "feeling": "better", "note": "Easy jog was fine", "created_at": "2026-12-03T18:00:00Z"}}
        """
        let injury = try JSONCoding.makeDecoder().decode(InjuryDTO.self, from: Data(json.utf8))
        #expect(injury.side == .left && injury.endedOn == nil && injury.startedOn == day("2026-12-01"))
        #expect(injury.lastCheckIn?.feeling == .better && injury.checkIns == nil)
    }
}

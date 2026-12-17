import Foundation

// Gear settings, injuries and check-ins, as the server answers them (its routes/gear.py and
// routes/injuries.py, with services/injuries.py's rules).
extension FakeTerminatorServer {
    func routeProfile(method: String, parts: [String], body: Data?, state: inout State) throws -> (Int, Data?)? {
        switch (method, parts.first) {
        case (_, "gear") where parts.count >= 2:
            return try routeGear(method: method, parts: parts, body: body, state: &state)
        case (_, "injuries"):
            return try routeInjuries(method: method, parts: parts, body: body, state: &state)
        case ("POST", "users") where parts == ["users", "me", "password"]:
            return try routeChangePassword(body: body, state: &state)
        default:
            return nil
        }
    }

    private func routeGear(method: String, parts: [String], body: Data?, state: inout State) throws -> (Int, Data?)? {
        guard let index = state.gear.firstIndex(where: { $0.id == parts[1] }) else {
            return (404, try encoder.encode(["detail": "Gear not found"]))
        }
        switch (method, parts.count) {
        case ("PATCH", 2):
            let sent = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any] ?? [:]
            var item = state.gear[index]
            if sent.keys.contains("is_active") { item.isActive = sent["is_active"] as? Bool }
            if sent.keys.contains("is_running") { item.isRunning = sent["is_running"] as? Bool }
            if let local = sent["local_default"] as? Bool {
                if local {
                    for other in state.gear.indices where state.gear[other].kind == item.kind {
                        state.gear[other].localDefault = false
                    }
                }
                item.localDefault = local
            }
            state.gear[index] = item
            Self.workOutGear(&state.gear)
            return (200, try encoder.encode(state.gear[index]))
        case ("POST", 3) where parts[2] == "refresh":
            state.gearRefreshes.append(parts[1])
            return (202, try encoder.encode(["queued": 1, "already_queued": 0]))
        default:
            return nil
        }
    }

    /// `active`, `running` and `default`, as the server works them out.
    static func workOutGear(_ gear: inout [GearDTO]) {
        let snapshot = gear
        for index in gear.indices {
            let item = gear[index]
            gear[index].active = item.isActive ?? (item.retired != true)
            gear[index].running = item.isRunning ?? (item.kind == "shoe")
            let local = snapshot.first { $0.kind == item.kind && $0.localDefault }
            gear[index].isDefault = local.map { $0.id == item.id } ?? (item.primary == true)
        }
    }

    /// `POST /injuries`: with a `client_id` sent before, the one stored then (`200`).
    private func addInjury(body: Data?, state: inout State) throws -> (Int, Data?) {
        let fields = try decoder.decode(InjuryFields.self, from: body ?? Data())
        let clientID = try decoder.decode(ClientIDBody.self, from: body ?? Data()).clientID
        if let clientID, let stored = state.injuries.first(where: { $0.clientID == clientID }) {
            return (200, try encoder.encode(stored))  // sent before: that one, whatever the rest says
        }
        do {
            let tidy = try InjuryRules.validated(fields)
            let made = InjuryDTO(id: UUID(), fields: tidy, createdAt: .now, checkIns: [], clientID: clientID)
            state.injuries.append(made)
            return (201, try encoder.encode(made))
        } catch let problem as InjuryRules.Problem {
            return (422, try encoder.encode(["detail": problem.message]))
        }
    }

    /// `POST /injuries/{id}/check-ins`, as for an injury.
    private func addCheckIn(body: Data?, at index: Int, state: inout State) throws -> (Int, Data?) {
        let fields = try decoder.decode(CheckInFields.self, from: body ?? Data())
        let clientID = try decoder.decode(ClientIDBody.self, from: body ?? Data()).clientID
        if let clientID, let stored = state.injuries[index].checkIns?.first(where: { $0.clientID == clientID }) {
            return (200, try encoder.encode(stored))
        }
        do {
            let tidy = try InjuryRules.validated(fields, startedOn: state.injuries[index].startedOn)
            let made = CheckInDTO(
                id: UUID(), checkedOn: tidy.checkedOn, pain: tidy.pain, feeling: tidy.feeling, note: tidy.note, createdAt: .now,
                clientID: clientID
            )
            state.injuries[index].checkIns = ([made] + (state.injuries[index].checkIns ?? []))
                .sorted { ($0.checkedOn, $0.createdAt) > ($1.checkedOn, $1.createdAt) }
            return (201, try encoder.encode(made))
        } catch let problem as InjuryRules.Problem {
            return (422, try encoder.encode(["detail": problem.message]))
        }
    }

    private func routeInjuries(method: String, parts: [String], body: Data?, state: inout State) throws -> (Int, Data?)? {
        let index = parts.count >= 2 ? state.injuries.firstIndex { $0.id.uuidString.lowercased() == parts[1] } : nil
        if parts.count >= 2, index == nil { return (404, try encoder.encode(["detail": "Injury not found"])) }
        switch (method, parts.count) {
        case ("GET", 1):
            return (200, try encoder.encode(Self.injuryList(state)))
        case ("POST", 1):
            return try addInjury(body: body, state: &state)
        case ("GET", 2):
            return (200, try encoder.encode(state.injuries[index ?? 0]))
        case ("PATCH", 2):
            let index = index ?? 0
            let fields = try decoder.decode(InjuryFields.self, from: body ?? Data())
            let first = state.injuries[index].checkIns?.map(\.checkedOn).min()
            do {
                state.injuries[index].fields = try InjuryRules.validated(fields, firstCheckIn: first)
                return (200, try encoder.encode(state.injuries[index]))
            } catch let problem as InjuryRules.Problem {
                return (422, try encoder.encode(["detail": problem.message]))
            }
        case ("DELETE", 2):
            state.injuries.remove(at: index ?? 0)
            return (204, nil)
        case ("POST", 3) where parts[2] == "check-ins":
            return try addCheckIn(body: body, at: index ?? 0, state: &state)
        case ("DELETE", 4) where parts[2] == "check-ins":
            let index = index ?? 0
            let before = state.injuries[index].checkIns?.count ?? 0
            state.injuries[index].checkIns?.removeAll { $0.id.uuidString.lowercased() == parts[3] }
            return ((state.injuries[index].checkIns?.count ?? 0) < before ? 204 : 404, nil)
        default:
            return nil
        }
    }

    /// Current ones first (latest start first), then the rest (latest end first).
    /// `GET /injuries`: each with its latest check-in only.
    static func injuryList(_ state: State) -> [InjuryDTO] {
        state.injuries.sorted(by: listOrder).map { injury in
            var summary = injury
            summary.lastCheckIn = injury.checkIns?.first
            summary.checkIns = nil
            return summary
        }
    }

    private static func listOrder(_ lhs: InjuryDTO, _ rhs: InjuryDTO) -> Bool {
        switch (lhs.endedOn, rhs.endedOn) {
        case (nil, nil): lhs.startedOn > rhs.startedOn
        case (nil, _): true
        case (_, nil): false
        case let (left?, right?): left > right
        }
    }

    /// A sore calf now, with a check-in, and a sprained ankle that's over.
    static func sampleInjuries(now: Date) -> [InjuryDTO] {
        let day: TimeInterval = 86400
        let calf = InjuryFields(name: "Sore calf", bodyPart: "Calf", side: .left, startedOn: DayKey(date: now - day * 6))
        let checkIn = CheckInDTO(
            id: UUID(), checkedOn: DayKey(date: now - day * 2), pain: 3, feeling: .better, note: "Easy jog was fine",
            createdAt: now - day * 2
        )
        let ankle = InjuryFields(
            name: "Sprained ankle", bodyPart: "Ankle", side: .right, startedOn: DayKey(date: now - day * 120),
            endedOn: DayKey(date: now - day * 90)
        )
        return [
            InjuryDTO(id: UUID(), fields: calf, createdAt: now - day * 6, checkIns: [checkIn]),
            InjuryDTO(id: UUID(), fields: ankle, createdAt: now - day * 120, checkIns: [])
        ]
    }
}

/// A new injury's or check-in's `client_id`, if the request sent one.
private struct ClientIDBody: Decodable {
    var clientID: String?

    private enum CodingKeys: String, CodingKey {
        case clientID = "client_id"
    }
}

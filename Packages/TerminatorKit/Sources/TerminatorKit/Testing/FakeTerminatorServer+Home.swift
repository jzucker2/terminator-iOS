import Foundation

// `GET /home`, as the server answers it (its routes/home.py), with only the parts the app reads.
extension FakeTerminatorServer {
    func routeHome(url: URL, state: inout State) throws -> (Int, Data?) {
        let zone = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "tz" }?.value
        state.homeTimeZones.append(zone)
        if let zone, !zone.isEmpty, TimeZone(identifier: zone) == nil || state.unknownTimeZones.contains(zone) {
            return (422, try encoder.encode(["detail": "Unknown time zone"]))
        }
        var home = state.home
        // As the server: the zone asked for, or the account's (its 0.69.0), or its own.
        home.timeZone = zone ?? state.user.timeZone ?? state.serverTimeZone
        return (200, try encoder.encode(home))
    }

    /// The rotation `sampleHome` shows: a day for each sample preset.
    public static let sampleRotationRules = RotationRules(days: [["Leg day"], ["Upper body"], ["Full body"]])

    /// `GET`/`PUT /rotation/rules`, with the server's checks (`services/rotation.py`): workouts
    /// must be presets or already in the rotation. Home's rotation goes with the rules: none
    /// when they're cleared or not shown on Home.
    func routeRotationRules(method: String, body: Data?, state: inout State) throws -> (Int, Data?) {
        let current = state.rotationRules
        switch method {
        case "GET":
            return (200, try encoder.encode(current))
        case "PUT":
            let sent = try decoder.decode(RotationRules.self, from: body ?? Data())
            let allowed = Set((state.presets + current.days.joined()).map(NamePresets.key))
            do {
                let rules = try RotationRulesCheck.validated(sent)
                let unknown = rules.days.joined().filter { !allowed.contains(NamePresets.key($0)) }
                guard unknown.isEmpty else {
                    return (422, try encoder.encode(["detail": "Not one of your name presets: \(unknown.joined(separator: ", "))."]))
                }
                state.rotationRules = rules
                state.rotationPuts += 1
                if !rules.isSetUp || !rules.showOnHome { state.home.rotation = nil }
                return (200, try encoder.encode(rules))
            } catch let problem as RotationRulesCheck.Problem {
                return (422, try encoder.encode(["detail": problem.message]))
            }
        default:
            return (405, try encoder.encode(["detail": "Method Not Allowed"]))
        }
    }

    /// A linked Strava account heard from lately, and a rotation of the sample presets in which
    /// yesterday's leg day was done.
    static func sampleHome(now: Date) -> HomeDTO {
        let day: TimeInterval = 86400
        return HomeDTO(
            strava: StravaAccountDTO(lastSyncedAt: now - day * 0.5, lastEventAt: now - 600, webhook: true),
            rotation: RotationStatusDTO(
                yesterday: RotationDayDTO(date: DayKey(date: now - day), rotationDay: 1, workouts: ["Leg day"], done: ["Leg day"]),
                today: RotationDayDTO(date: DayKey(date: now), rotationDay: 2, workouts: ["Upper body"]),
                tomorrow: RotationDayDTO(date: DayKey(date: now + day), rotationDay: 3, workouts: ["Full body"])
            )
        )
    }
}

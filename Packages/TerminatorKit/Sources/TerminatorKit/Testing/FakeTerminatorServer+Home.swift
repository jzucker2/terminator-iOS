import Foundation

// `GET /home`, as the server answers it (its routes/home.py), with only the parts the app reads.
extension FakeTerminatorServer {
    func routeHome(url: URL, state: inout State) throws -> (Int, Data?) {
        let zone = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "tz" }?.value
        state.homeTimeZones.append(zone)
        if let zone, !zone.isEmpty, TimeZone(identifier: zone) == nil || state.unknownTimeZones.contains(zone) {
            return (422, try encoder.encode(["detail": "Unknown time zone"]))
        }
        guard let home = state.home else { return (404, try encoder.encode(["detail": "Not Found"])) }
        return (200, try encoder.encode(home))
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

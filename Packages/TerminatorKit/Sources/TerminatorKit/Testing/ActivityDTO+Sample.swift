import Foundation

/// The fake server's activities, made up.
extension ActivityDTO {
    static func sample(
        name: String, sport: String, start: Date, meters: Double, seconds: Int, generic: Bool = false
    ) -> ActivityDTO {
        ActivityDTO(
            id: UUID(), stravaID: Int64.random(in: 1_000_000...9_999_999), name: name, localName: nil,
            presetName: nil, sportType: sport, startDate: start, distanceMeters: meters,
            movingTimeSeconds: seconds, elapsedTimeSeconds: seconds + 60, elevationGainMeters: meters / 100,
            averageHeartrate: 148, gearID: nil, description: nil, commute: false, trainer: false, attribution: nil,
            genericName: generic
        )
    }
}

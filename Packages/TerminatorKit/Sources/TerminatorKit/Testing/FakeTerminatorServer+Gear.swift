import Foundation

extension FakeTerminatorServer {
    static func sampleGear(now: Date) -> [GearDTO] {
        let day: TimeInterval = 86_400
        let today = max(Calendar.current.startOfDay(for: now), now - day * 0.2)
        return [
            GearDTO(
                id: "g1001", kind: "shoe", name: "Daily trainers", isDefault: true, distanceMeters: 412_300, activityCount: 48,
                lastUsedAt: today
            ),
            GearDTO(id: "g1002", kind: "shoe", name: "Race flats", distanceMeters: 86_100, activityCount: 9, lastUsedAt: now - day * 2.3),
            GearDTO(
                id: "b2001", kind: "bike", name: nil, brandName: "Example", modelName: "Roadster", isDefault: true,
                distanceMeters: 1_250_000
            ),
            GearDTO(id: "g1003", kind: "shoe", name: "Old trainers", active: false, distanceMeters: 805_000, activityCount: 102)
        ]
    }
}

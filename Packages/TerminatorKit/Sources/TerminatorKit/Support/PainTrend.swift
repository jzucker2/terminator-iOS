import Foundation

/// An injury's pain over time, from its check-ins, for the small chart on its page.
public enum PainTrend {
    /// A day's pain: its latest check-in with a pain score.
    public struct Point: Sendable, Equatable, Identifiable {
        public let day: DayKey
        /// 0 (none) to 10 (the worst).
        public let pain: Int
        public var id: String { day.rawValue }

        public init(day: DayKey, pain: Int) {
            self.day = day
            self.pain = pain
        }
    }

    /// A check-in, as much as the chart needs of it.
    public struct CheckIn: Sendable {
        public let day: DayKey?
        public let pain: Int?
        public let createdAt: Date

        public init(day: DayKey?, pain: Int?, createdAt: Date) {
            self.day = day
            self.pain = pain
            self.createdAt = createdAt
        }
    }

    /// One point a day, from that day's latest check-in that has a pain score, oldest day first.
    /// Check-ins without one (a note, a feeling alone) are left out, as is a day that can't be read.
    public static func points(_ checkIns: [CheckIn]) -> [Point] {
        var latest: [DayKey: CheckIn] = [:]
        for checkIn in checkIns {
            guard let day = checkIn.day, checkIn.pain != nil else { continue }
            if let kept = latest[day], kept.createdAt > checkIn.createdAt { continue }
            latest[day] = checkIn
        }
        return latest.compactMap { day, checkIn in checkIn.pain.map { Point(day: day, pain: min(max($0, 0), 10)) } }
            .sorted { $0.day < $1.day }
    }

    /// A line needs two days: with fewer, the chart isn't shown (the latest pain is in the header).
    public static func showsChart(_ points: [Point]) -> Bool {
        points.count >= 2
    }
}

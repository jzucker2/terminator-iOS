import Foundation
import Testing

@testable import TerminatorKit

/// An injury's pain over time, for the chart on its page.
@Suite("Pain over time")
struct PainTrendTests {
    let morning = Date(timeIntervalSince1970: 1_800_000_000)

    func day(_ raw: String) -> DayKey? { DayKey(rawValue: raw) }

    @Test func oneDayIsItsLatestCheckInWithAPain() {
        let points = PainTrend.points([
            .init(day: day("2026-12-02"), pain: 6, createdAt: morning),
            .init(day: day("2026-12-02"), pain: 4, createdAt: morning + 3600),
            // Later that day, but with no pain score: it doesn't count.
            .init(day: day("2026-12-02"), pain: nil, createdAt: morning + 7200),
            .init(day: day("2026-12-01"), pain: 7, createdAt: morning - 86400)
        ])
        #expect(points == [
            PainTrend.Point(day: DayKey(rawValue: "2026-12-01")!, pain: 7),
            PainTrend.Point(day: DayKey(rawValue: "2026-12-02")!, pain: 4)
        ])
    }

    @Test func checkInsWithoutAPainOrADayAreLeftOut() {
        let points = PainTrend.points([
            .init(day: day("2026-12-01"), pain: nil, createdAt: morning),
            .init(day: nil, pain: 5, createdAt: morning)
        ])
        #expect(points.isEmpty)
    }

    @Test func aPainIsKeptBetweenNoneAndTheWorst() {
        let points = PainTrend.points([.init(day: day("2026-12-01"), pain: 14, createdAt: morning)])
        #expect(points.map(\.pain) == [10])
    }

    @Test func theChartNeedsTwoDays() {
        let one = [PainTrend.Point(day: DayKey(rawValue: "2026-12-01")!, pain: 3)]
        #expect(!PainTrend.showsChart([]))
        #expect(!PainTrend.showsChart(one))
        #expect(PainTrend.showsChart(one + [PainTrend.Point(day: DayKey(rawValue: "2026-12-02")!, pain: 2)]))
    }
}

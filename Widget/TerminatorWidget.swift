import AppIntents
import SwiftUI
import TerminatorKit
import WidgetKit

/// The Home Screen and Lock Screen widget: today's steps toward the goal and this week's
/// activities. It reads the snapshot the app writes after each sync (``WidgetSnapshot``) and
/// never calls the server itself: the app's login, store and Health stay the app's.
@main
struct TerminatorWidgetBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetSnapshot.widgetKind, intent: ChooseSportsIntent.self, provider: SnapshotProvider()) { entry in
            TodayWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "terminator://home"))
        }
        .configurationDisplayName("Today and this week")
        .description("Today's steps toward your goal, and this week's activities.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

/// The widget's one setting (Edit Widget): which sports it shows. None chosen, it shows every
/// sport of the week, as Home does.
struct ChooseSportsIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Sports"
    static let description = IntentDescription("Show only the sports you choose, or leave it empty for every sport.")

    @Parameter(title: "Sports", default: [])
    var sports: [SportChoice]

    init() {}
}

/// A sport to choose, as Home counts them: Running for runs of every kind, or a sport type.
struct SportChoice: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Sport"
    static let defaultQuery = SportQuery()

    /// `Running`, or a Strava sport type (`Yoga`), as the snapshot's sums name them.
    let id: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(SportType.displayName(id))") }
}

/// The sports offered: Running, the common sports, then any other in the cache.
struct SportQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [SportChoice] {
        identifiers.map(SportChoice.init)
    }

    func suggestedEntities() async throws -> [SportChoice] {
        let done = WidgetSnapshot.url().flatMap(WidgetSnapshot.read)?.sportsDone ?? []
        return WidgetSnapshot.sportChoices(sportsDone: done).map(SportChoice.init)
    }
}

struct SnapshotEntry: TimelineEntry {
    let date: Date
    /// Nil when logged out, or before the app's first sync.
    let snapshot: WidgetSnapshot?
    /// The sports chosen in Edit Widget, or none for every sport.
    var chosen: [String] = []

    /// Today's steps, nil once the snapshot is from another day.
    var steps: Int? { snapshot?.steps(at: date) }
    /// This week's count, sums and sports as chosen, nil once the snapshot's week has ended.
    var week: (week: WidgetSnapshot.Sums, sports: [WidgetSnapshot.Sums])? {
        snapshot.flatMap { $0.isThisWeek(date) ? $0.shown(chosen: chosen) : nil }
    }
    var units: UnitSystem { snapshot?.unitSystem ?? .metric }
    /// What the week's count is of: one sport's name when one is chosen.
    var weekTitle: String { chosen.count == 1 ? SportType.displayName(chosen[0]) : "This week" }
}

struct SnapshotProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: .placeholder)
    }

    func snapshot(for configuration: ChooseSportsIntent, in context: Context) async -> SnapshotEntry {
        let snapshot = WidgetSnapshot.url().flatMap(WidgetSnapshot.read)
        return SnapshotEntry(
            date: .now, snapshot: context.isPreview ? snapshot ?? .placeholder : snapshot, chosen: configuration.sports.map(\.id)
        )
    }

    /// One entry now and one when it goes out of date by itself (midnight, a new week), so a
    /// widget the app hasn't reloaded doesn't go on showing yesterday's steps as today's. The
    /// app reloads it whenever the snapshot changes.
    func timeline(for configuration: ChooseSportsIntent, in context: Context) async -> Timeline<SnapshotEntry> {
        let now = Date.now
        let chosen = configuration.sports.map(\.id)
        let snapshot = WidgetSnapshot.url().flatMap(WidgetSnapshot.read)
        var entries = [SnapshotEntry(date: now, snapshot: snapshot, chosen: chosen)]
        if let snapshot { entries.append(SnapshotEntry(date: snapshot.nextChange(after: now), snapshot: snapshot, chosen: chosen)) }
        return Timeline(entries: entries, policy: .never)
    }
}

extension WidgetSnapshot {
    /// What the widget gallery shows: made up.
    static var placeholder: WidgetSnapshot {
        let now = Date.now
        return WidgetSnapshot(
            madeAt: now, steps: 6400, stepGoal: 10000, units: .metric,
            week: HomeSummary.week(containing: now, firstWeekday: 2),
            activities: [
                HomeSummary.Amounts(sport: "Run", distanceMeters: 21000, movingTimeSeconds: 6300, elevationGainMeters: 0),
                HomeSummary.Amounts(sport: "Yoga", distanceMeters: nil, movingTimeSeconds: 3600, elevationGainMeters: nil)
            ]
        )
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        if entry.snapshot == nil {
            LoggedOutView(family: family)
        } else {
            switch family {
            case .accessoryCircular: StepsGauge(entry: entry)
            case .accessoryRectangular: RectangularView(entry: entry)
            case .systemMedium: MediumView(entry: entry)
            default: SmallView(entry: entry)
            }
        }
    }
}

/// Before a login or after a log out: say what to do rather than show nothing.
private struct LoggedOutView: View {
    let family: WidgetFamily

    var body: some View {
        if family == .accessoryCircular {
            Image(systemName: "figure.walk")
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Label("Terminator", systemImage: "figure.run").font(.caption.bold())
                Text("Open the app to log in.").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

private struct StepsText: View {
    let entry: SnapshotEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("Steps", systemImage: "figure.walk").font(.caption).foregroundStyle(.secondary)
            Text(entry.steps.map { $0.formatted() } ?? "–")
                .font(.title2.bold()).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
            if let goal = entry.snapshot?.stepGoal, goal > 0 {
                ProgressView(value: HomeSummary.stepProgress(steps: entry.steps, goal: goal) ?? 0)
                    .tint(.green)
                Text("of \(goal.formatted())").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

private struct WeekCount: View {
    let entry: SnapshotEntry

    var body: some View {
        let count = entry.week?.week.count ?? 0
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.weekTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(count == 1 ? "1 activity" : "\(count) activities").font(.subheadline.bold())
        }
    }
}

private struct SmallView: View {
    let entry: SnapshotEntry

    var body: some View {
        VStack(alignment: .leading) {
            StepsText(entry: entry)
            Spacer(minLength: 4)
            WeekCount(entry: entry)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct MediumView: View {
    let entry: SnapshotEntry

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            StepsText(entry: entry).frame(maxWidth: 120, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                WeekCount(entry: entry)
                if let week = entry.week {
                    ForEach(week.sports.prefix(3)) { sport in
                        VStack(alignment: .leading, spacing: 0) {
                            Text("\(sport.name) · \(sport.count)").font(.caption.bold()).lineLimit(1)
                            let amounts = sport.amounts(units: entry.units)
                            if !amounts.isEmpty {
                                Text(amounts).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The Lock Screen's round one: the steps as a ring toward the goal.
private struct StepsGauge: View {
    let entry: SnapshotEntry

    var body: some View {
        Gauge(value: HomeSummary.stepProgress(steps: entry.steps, goal: entry.snapshot?.stepGoal) ?? 0) {
            Image(systemName: "figure.walk")
        } currentValueLabel: {
            Text(entry.steps.map { $0.formatted(.number.notation(.compactName)) } ?? "–")
        }
        .gaugeStyle(.accessoryCircularCapacity)
    }
}

private struct RectangularView: View {
    let entry: SnapshotEntry

    /// "3 activities this week", or with one sport chosen "2 Running this week".
    static func countLine(_ count: Int, chosen: [String]) -> String {
        if chosen.count == 1 { return "\(count) \(SportType.displayName(chosen[0])) this week" }
        return count == 1 ? "1 activity this week" : "\(count) activities this week"
    }

    var body: some View {
        let count = entry.week?.week.count ?? 0
        VStack(alignment: .leading, spacing: 1) {
            Label(entry.steps.map { "\($0.formatted()) steps" } ?? "No steps yet", systemImage: "figure.walk")
                .font(.headline).lineLimit(1)
            Text(Self.countLine(count, chosen: entry.chosen)).lineLimit(1)
            if let week = entry.week, week.week.distanceMeters > 0 {
                Text(week.week.amounts(units: entry.units)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

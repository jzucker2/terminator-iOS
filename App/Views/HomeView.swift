import SwiftData
import SwiftUI
import TerminatorKit

/// The first tab: today and this week at a glance, what needs doing, and how fresh it all is.
/// Everything comes from the cache (``HomeSummary``), so it opens at once and offline: the
/// totals and lists worked out from the cached activities, and what only the server knows (the
/// rotation, the Strava account's freshness) kept from its last `GET /home` (``CachedHome``).
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \CachedActivity.startDate, order: .reverse) private var activities: [CachedActivity]
    @Query(filter: CachedDay.visible, sort: \CachedDay.date, order: .reverse) private var days: [CachedDay]
    @Query private var profiles: [CachedProfile]
    @Query private var pending: [PendingOperation]
    @Query private var issues: [SyncIssue]
    @Query private var homes: [CachedHome]
    @State private var renaming: CachedActivity?
    @State private var editing: CachedActivity?

    private var profile: CachedProfile? { profiles.first }
    private var units: UnitSystem { profile?.unitSystem ?? .metric }

    var body: some View {
        NavigationStack {
            // Read once per drawing, so a list that's open across midnight moves on at the next.
            let now = Date.now
            let week = HomeSummary.week(containing: now, firstWeekday: profile?.firstWeekday ?? 2)
            let thisWeek = activities.filter {
                $0.syncState != .pendingDelete && HomeSummary.isIn(week, start: $0.startDate)
            }
            // What's missing from the last week's activities: older ones aren't asked about, as
            // the server only sends a notification for recent ones.
            let recent = now.addingTimeInterval(-HomeSummary.needsDoingDays * 24 * 3600)
            let unfinished = activities.filter {
                $0.syncState != .pendingDelete && !$0.missing.isEmpty && ($0.startDate ?? .distantPast) >= recent
            }
            List {
                TodaySection(
                    day: days.first { Calendar.current.isDate($0.date, inSameDayAs: now) },
                    goal: profile?.dailyStepGoal, units: units
                )
                if let rotation = homes.first?.rotation {
                    RotationSection(rotation: rotation, now: now)
                }
                WeekSection(week: week, activities: thisWeek, units: units)
                InjuriesHomeSection()
                needsDoing(unfinished)
                status
            }
            .navigationTitle("Home")
            .accessibilityIdentifier("home.list")
            .refreshable { await model.refresh() }
            .safeAreaInset(edge: .bottom) { SyncStatusBanner(pendingCount: pending.count) }
            .sheet(item: $renaming) { RenameActivitySheet(activity: $0) }
            .sheet(item: $editing) { EditActivitySheet(activity: $0) }
        }
    }

    @ViewBuilder private func needsDoing(_ unfinished: [CachedActivity]) -> some View {
        Section("Needs doing") {
            ForEach(unfinished) { activity in
                Button {
                    // What fixes the first thing missing: shoes are picked in Edit, the rest in Rename.
                    if activity.missing.first == .shoes { editing = activity } else { renaming = activity }
                } label: {
                    LabeledContent {
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    } label: {
                        Label {
                            Text(activity.displayName)
                            Text(ActivityGap.summary(activity.missing))
                        } icon: {
                            Image(ServerIcon.forActivity(
                                sport: activity.sportType, presetName: activity.presetName, name: activity.displayName
                            ))
                            .resizable()
                            .scaledToFit()
                            .foregroundStyle(.tint)
                            .accessibilityHidden(true)
                        }
                    }
                }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("home.needs")
                .contextMenu {
                    Button("Rename", systemImage: "pencil") { renaming = activity }
                    Button("Edit", systemImage: "slider.horizontal.3") { editing = activity }
                }
            }
            if unfinished.isEmpty && pending.isEmpty && issues.isEmpty {
                Label("Nothing to do", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            }
            if !pending.isEmpty {
                Label(
                    pending.count == 1 ? "1 change waiting to be sent" : "\(pending.count) changes waiting to be sent",
                    systemImage: "icloud.and.arrow.up"
                )
            }
            if !issues.isEmpty {
                Button {
                    model.openSettings()
                } label: {
                    Label(
                        issues.count == 1 ? "1 change the server refused" : "\(issues.count) changes the server refused",
                        systemImage: "exclamationmark.triangle"
                    )
                }
                .accessibilityHint("Opens Settings, where they're listed")
            }
        }
    }

    @ViewBuilder private var status: some View {
        Section("Up to date") {
            LabeledContent("Last sync") {
                if let synced = profile?.lastSyncedAt {
                    Text(synced, format: .relative(presentation: .named))
                } else {
                    Text("Not yet")
                }
            }
            // When the server last heard from Strava: new activities only come from there.
            if let home = homes.first {
                LabeledContent("Strava") {
                    if !home.stravaLinked {
                        Text("Not linked")
                    } else if let heard = home.stravaLastHeardFrom {
                        Text(heard, format: .relative(presentation: .named))
                    } else {
                        Text("Not yet")
                    }
                }
                .accessibilityIdentifier("home.strava")
            }
            if let upload = model.lastHealthUpload {
                LabeledContent("Apple Health upload") {
                    if upload.error != nil {
                        Text("Failed")
                    } else {
                        Text(upload.finishedAt, format: .relative(presentation: .named))
                    }
                }
            }
        }
    }
}

/// Today's steps toward the goal, from Apple Health's daily totals.
private struct TodaySection: View {
    @Environment(AppModel.self) private var model
    let day: CachedDay?
    let goal: Int?
    let units: UnitSystem

    var body: some View {
        Section("Today") {
            Button {
                model.selectedTab = .health
            } label: {
                if let day, let steps = day.steps {
                    VStack(alignment: .leading, spacing: 6) {
                        LabeledContent("Steps") {
                            Text(goal.map { "\(steps.formatted()) of \($0.formatted())" } ?? steps.formatted())
                        }
                        if let progress = HomeSummary.stepProgress(steps: steps, goal: goal) {
                            ProgressView(value: progress)
                                .accessibilityLabel("Step goal")
                        }
                        if let meters = day.distanceMeters {
                            LabeledContent("Distance", value: DisplayFormat.distance(meters: meters, system: units))
                                .font(.subheadline)
                        }
                    }
                } else {
                    Label("Nothing from Apple Health today yet", systemImage: "heart.text.square")
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(.primary)  // text as text, while the bar keeps the tint
            .accessibilityIdentifier("home.today")
        }
    }
}

/// This week's totals, each sport's, and its activities; an activity opens on the Activities tab.
private struct WeekSection: View {
    @Environment(AppModel.self) private var model
    let week: DateInterval
    let activities: [CachedActivity]
    let units: UnitSystem
    @ScaledMetric(relativeTo: .body) private var iconSize = 22.0

    var body: some View {
        let (total, sports) = HomeSummary.totals(of: activities.map {
            HomeSummary.Amounts(
                sport: $0.sportType, distanceMeters: $0.distanceMeters, movingTimeSeconds: $0.movingTimeSeconds,
                elevationGainMeters: $0.elevationGainMeters
            )
        })
        Section {
            if activities.isEmpty {
                Label("No activities this week yet", systemImage: "figure.run")
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent(total.count == 1 ? "1 activity" : "\(total.count) activities") {
                    Text(amounts(total))
                }
                .font(.headline)
                ForEach(sports) { sport in
                    LabeledContent {
                        Text(amounts(sport))
                    } label: {
                        Label {
                            Text("\(SportType.displayName(sport.sport)) · \(sport.count)")
                        } icon: {
                            Image(ServerIcon.forSport(sport.sport))
                                .resizable()
                                .scaledToFit()
                                .frame(width: iconSize, height: iconSize)
                                .foregroundStyle(.tint)
                                .accessibilityHidden(true)
                        }
                    }
                }
                ForEach(activities) { activity in
                    Button {
                        model.selectedActivityID = activity.remoteID
                        model.selectedTab = .activities
                    } label: {
                        ActivityRow(activity: activity, units: units)
                    }
                    .foregroundStyle(.primary)
                    .todayHighlight(activity.startDate)
                }
            }
        } header: {
            Text("This week")
        } footer: {
            let range = week.start.formatted(.dateTime.month().day()) + " – "
                + week.end.addingTimeInterval(-1).formatted(.dateTime.month().day())
            // Garmin asks totals built from its devices' data to name them.
            let devices = HomeSummary.garminDevices(activities.map(\.attribution))
            Text(devices.isEmpty ? range : range + "\n" + devices.joined(separator: ", "))
        }
    }

    /// "20.0 km · 1:37:00": the distance when there is one, and the time.
    private func amounts(_ totals: HomeSummary.Totals) -> String {
        var parts: [String] = []
        if totals.distanceMeters > 0 { parts.append(DisplayFormat.distance(meters: totals.distanceMeters, system: units)) }
        if totals.movingTimeSeconds > 0 { parts.append(DisplayFormat.duration(seconds: totals.movingTimeSeconds)) }
        return parts.joined(separator: " · ")
    }
}

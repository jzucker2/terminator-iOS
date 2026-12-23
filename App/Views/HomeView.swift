import SwiftData
import SwiftUI
import TerminatorKit

/// The routine to log a workout from, by its server id.
private struct RoutineStart: Identifiable {
    let id: UUID
}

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
    @Query(sort: \SyncIssue.createdAt) private var issues: [SyncIssue]
    @Query private var homes: [CachedHome]
    @State private var renaming: CachedActivity?
    @State private var editing: CachedActivity?
    @State private var starting: RoutineStart?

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
            // The last weeks, for this week against last and the charts.
            let weeks = HomeSummary.weeks(endingWith: week)
            let span = DateInterval(start: weeks.first?.start ?? week.start, end: week.end)
            let inWeeks = activities.filter {
                $0.syncState != .pendingDelete && HomeSummary.isIn(span, start: $0.startDate)
            }
            let totals = HomeSummary.totals(of: inWeeks.map { ($0.startDate, $0.amounts) }, in: weeks)
            // What's missing from the last week's activities: older ones aren't asked about, as
            // the server only sends a notification for recent ones.
            let recent = now.addingTimeInterval(-HomeSummary.needsDoingDays * 24 * 3600)
            let unfinished = activities.filter {
                $0.syncState != .pendingDelete && !$0.missing.isEmpty && ($0.startDate ?? .distantPast) >= recent
            }
            List {
                RefusedChangesBanner(refused: issues.filter { $0.createdAt > model.refusalsSeenUntil })
                TodaySection(
                    day: days.first { Calendar.current.isDate($0.date, inSameDayAs: now) },
                    goal: profile?.dailyStepGoal, units: units
                )
                if let rotation = homes.first?.rotation {
                    RotationSection(rotation: rotation, now: now) { starting = RoutineStart(id: $0) }
                }
                WeekSection(
                    week: week, activities: thisWeek, lastWeek: totals.dropLast().last, units: units,
                    note: activityNote(starts: activities.filter { $0.syncState != .pendingDelete }.map(\.startDate), now: now)
                )
                WeekTrendSection(weeks: totals, garminDevices: HomeSummary.garminDevices(inWeeks.map(\.attribution)), units: units)
                InjuriesHomeSection()
                needsDoing(unfinished)
                status
            }
            .navigationTitle("Home")
            .accessibilityIdentifier("home.list")
            .refreshable { await model.refresh(everything: true) }
            .safeAreaInset(edge: .bottom) { SyncStatusBanner(pending: pending) }
            .sheet(item: $renaming) { RenameActivitySheet(activity: $0) }
            .sheet(item: $editing) { EditActivitySheet(activity: $0) }
            .sheet(item: $starting) { WorkoutFormSheet(workout: nil, routineID: $0.id) }
        }
    }

    @ViewBuilder private func needsDoing(_ unfinished: [CachedActivity]) -> some View {
        Section("Needs doing") {
            ForEach(unfinished) { activity in
                Button {
                    // What fixes the first thing missing: shoes are picked in Edit, a name or preset in
                    // Rename; a stretch is another activity, so the run's page opens.
                    switch ActivityGap.fix(for: activity.missing) {
                    case .edit: editing = activity
                    case .rename: renaming = activity
                    case .open:
                        model.selectedActivityID = activity.remoteID
                        model.selectedTab = .activities
                    }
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

    /// Why today has no activity, or nil when it has one.
    private func activityNote(starts: [Date?], now: Date) -> TodayNote.Activities? {
        guard !TodayNote.hasActivityToday(starts: starts, now: now) else { return nil }
        let home = homes.first
        return TodayNote.activities(
            stravaLinked: home?.stravaLinked, lastHeard: home?.stravaLastHeardFrom, webhook: home?.stravaWebhook ?? false, now: now
        )
    }

    @ViewBuilder private var status: some View {
        Section("Up to date") {
            if let failure = TodayNote.syncFailure(model.lastReport) {
                // A failure shows here, not only in Settings; tapping syncs again.
                Button {
                    Task { await model.refresh() }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        LabeledContent("Last sync") {
                            Text(model.isSyncing ? "Syncing…" : "Failed \(failure.at.formatted(.relative(presentation: .named)))")
                        }
                        Text(failure.reason).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(.primary)
                .disabled(model.isSyncing)  // one retry at a time
                .accessibilityHint("Syncs again")
                .accessibilityIdentifier("home.syncFailed")
            } else {
                LabeledContent("Last sync") {
                    if let synced = profile?.lastSyncedAt {
                        Text(synced, format: .relative(presentation: .named))
                    } else {
                        Text("Not yet")
                    }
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

/// Today's steps toward the goal, from Apple Health's daily totals; or, with none, why.
private struct TodaySection: View {
    @Environment(AppModel.self) private var model
    let day: CachedDay?
    let goal: Int?
    let units: UnitSystem
    @State private var message: String?

    var body: some View {
        Section("Today") {
            Button {
                act()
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
                    noteLabel(note)
                }
            }
            .foregroundStyle(.primary)  // text as text, while the bar keeps the tint
            .accessibilityIdentifier("home.today")
            if let message { Text(message).foregroundStyle(.red) }
        }
    }

    private var note: TodayNote.Health {
        TodayNote.health(
            isAvailable: model.health != nil, isConnected: model.isHealthConnected,
            syncEnabled: model.isHealthSyncEnabled,
            lastUpload: model.lastHealthUpload.map {
                TodayNote.HealthUpload(error: $0.error, sentAnything: $0.samples + $0.deleted + $0.days > 0)
            }
        )
    }

    /// What a tap does: connect or retry when that's what's wrong, else open the Health tab.
    private func act() {
        guard day?.steps == nil else {
            model.selectedTab = .health
            return
        }
        switch note {
        case .notConnected:
            Task {
                message = nil
                do { try await model.connectHealth() } catch { message = error.localizedDescription }
            }
        case .uploadFailed:
            Task { await model.uploadHealth() }
        default:
            model.selectedTab = .health
        }
    }

    @ViewBuilder private func noteLabel(_ note: TodayNote.Health) -> some View {
        switch note {
        case .unavailable:
            Label("Apple Health isn't available on this device", systemImage: "heart.slash")
                .foregroundStyle(.secondary)
        case .notConnected:
            Label {
                Text("Apple Health isn't connected")
                Text("Tap to connect")
            } icon: {
                Image(systemName: "heart.text.square")
            }
        case .syncOff:
            Label("Apple Health sync is off", systemImage: "heart.slash")
                .foregroundStyle(.secondary)
        case .uploadFailed(let reason):
            Label {
                Text("Couldn't send Apple Health data: \(reason)")
                Text(model.isUploadingHealth ? "Trying again…" : "Tap to try again")
            } icon: {
                Image(systemName: "exclamationmark.triangle")
            }
        case .uploadSentNothing:
            Label {
                Text("Nothing in Apple Health today yet")
                Text("If that's wrong, check the app's access in Settings › Health")
            } icon: {
                Image(systemName: "heart.text.square")
            }
            .foregroundStyle(.secondary)
        case .nothingYet:
            Label("Nothing from Apple Health today yet", systemImage: "heart.text.square")
                .foregroundStyle(.secondary)
        }
    }
}

/// This week's totals, each sport's, and its activities; an activity opens on the Activities tab.
private struct WeekSection: View {
    @Environment(AppModel.self) private var model
    let week: DateInterval
    let activities: [CachedActivity]
    /// Last week's totals, to compare this week's with.
    let lastWeek: HomeSummary.Week?
    let units: UnitSystem
    /// Why today has no activity (nil: it has one).
    let note: TodayNote.Activities?
    @ScaledMetric(relativeTo: .body) private var iconSize = 22.0
    /// Whether the week's whole list shows; Home opens with only the newest few.
    @State private var showsAll = false
    /// How many of the week's activities show before "Show all".
    static let collapsedCount = 5

    var body: some View {
        let (total, sports) = HomeSummary.totals(of: activities.map(\.amounts))
        Section {
            if activities.isEmpty {
                Label("No activities this week yet", systemImage: "figure.run")
                    .foregroundStyle(.secondary)
                lastWeekRow
                noteRow
            } else {
                LabeledContent(Self.activities(total.count)) {
                    Text(amounts(total))
                }
                .font(.headline)
                lastWeekRow
                ForEach(sports) { sport in
                    LabeledContent {
                        Text(amounts(sport))
                    } label: {
                        Label {
                            Text("\(SportType.displayName(sport.sport)) · \(sport.count)")
                            Text(HomeSummary.versus(sport, before: lastWeek?.sport(sport.sport), units: units))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("home.versus")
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
                noteRow
                // The newest few, so a busy week doesn't push the rest of Home far down.
                ForEach(showsAll ? activities : Array(activities.prefix(Self.collapsedCount))) { activity in
                    Button {
                        model.selectedActivityID = activity.remoteID
                        model.selectedTab = .activities
                    } label: {
                        ActivityRow(activity: activity, units: units)
                    }
                    .foregroundStyle(.primary)
                    .todayHighlight(activity.startDate)
                    .accessibilityIdentifier("home.week.activity")
                }
                if activities.count > Self.collapsedCount {
                    Button(showsAll ? "Show fewer" : "Show all \(activities.count) activities") {
                        withAnimation { showsAll.toggle() }
                    }
                    .accessibilityIdentifier("home.weekMore")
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

    /// The whole of last week, to set this one against.
    @ViewBuilder private var lastWeekRow: some View {
        if let lastWeek {
            let total = lastWeek.total
            Text(total.isEmpty ? "Nothing last week" : "Last week: " + ([Self.activities(total.count)] + [amounts(total)])
                .filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("home.lastWeek")
        }
    }

    static func activities(_ count: Int) -> String {
        count == 1 ? "1 activity" : "\(count) activities"
    }

    /// Why today has nothing, quietly: a rest day isn't a problem.
    @ViewBuilder private var noteRow: some View {
        if let note {
            Text(Self.words(note))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("home.activityNote")
        }
    }

    static func words(_ note: TodayNote.Activities) -> String {
        switch note {
        case .stravaNotLinked:
            "Strava isn't linked: link it on the server's website"
        case .stravaQuiet(let since):
            since.map { "Nothing from Strava since \(DisplayFormat.start($0)): check Strava on the server" }
                ?? "Nothing from Strava yet: check Strava on the server"
        case .noWebhook(let lastHeard):
            "No activity today yet. The server checks Strava for new ones every so often "
                + "(last \(lastHeard.formatted(.relative(presentation: .named))))"
        case .nothingYet:
            "No activity today yet"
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

/// At the top of Home: changes the server refused since the user last looked, saying what and
/// why (0.30.0), until dismissed. Most come from a notification's button, sent while the app
/// wasn't open; the list stays in Settings › Sync until its problems are dismissed there.
private struct RefusedChangesBanner: View {
    @Environment(AppModel.self) private var model
    let refused: [SyncIssue]
    private static let shown = 3

    var body: some View {
        if !refused.isEmpty {
            Section {
                ForEach(refused.suffix(Self.shown).reversed()) { issue in
                    Label(issue.message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                if refused.count > Self.shown {
                    Text("And \(refused.count - Self.shown) more in Settings.")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("Show in Settings") { model.openSettings() }
                        .buttonStyle(.borderless)
                    Spacer()
                    Button("Dismiss") { model.markRefusalsSeen() }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("home.refused.dismiss")
                }
            } header: {
                Text(refused.count == 1 ? "A change was refused" : "\(refused.count) changes were refused")
            }
            .accessibilityIdentifier("home.refused")
        }
    }
}

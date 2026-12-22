import SwiftData
import SwiftUI
import TerminatorKit

struct ActivitiesView: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \CachedActivity.startDate, order: .reverse) private var activities: [CachedActivity]
    @Query private var profiles: [CachedProfile]
    @Query private var pending: [PendingOperation]
    @State private var search = ""
    @State private var renaming: CachedActivity?
    @State private var editing: CachedActivity?
    /// The cached gear, for the context menu's gear.
    @Query private var gear: [CachedGear]
    /// The name presets, for the context menu's "Name it".
    @Query private var presetRows: [CachedNamePresets]
    /// What a quick action in the context menu has to say (a refusal, or how a send went).
    @State private var quickMessage: String?
    /// What the list is narrowed to (sports, gear, dates), and what the totals add up.
    private var filter: ActivityFilter { model.activityFilter }

    private var units: UnitSystem { profiles.first?.unitSystem ?? .metric }

    private var filtered: [CachedActivity] {
        guard !search.isEmpty || !filter.isEmpty else { return activities }
        let now = Date.now
        return activities.filter {
            filter.matches(sportType: $0.sportType, gearID: $0.gearID, startDate: $0.startDate, now: now)
                && (search.isEmpty
                    || $0.displayName.localizedCaseInsensitiveContains(search)
                    || ($0.sportType ?? "").localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        @Bindable var model = model
        let empty = EmptyActivities(cached: activities.count, matching: filtered.count, older: model.olderActivities)
        // A list beside the selected activity on iPad; a stack on iPhone.
        NavigationSplitView {
            List(selection: $model.selectedActivityID) {
                ForEach(filtered) { activity in
                    NavigationLink(value: activity.remoteID) {
                        ActivityRow(activity: activity, units: units)
                    }
                    .tag(activity.remoteID)
                    .todayHighlight(activity.startDate)
                    .swipeActions {
                        Button("Rename", systemImage: "pencil") { renaming = activity }
                            .tint(.accentColor)
                        Button("Edit", systemImage: "slider.horizontal.3") { editing = activity }
                    }
                    .contextMenu {
                        ActivityQuickMenu(
                            activity: activity, gear: gear, presets: presetRows.first?.presets,
                            onRename: { renaming = activity }, onEdit: { editing = activity },
                            onMessage: { quickMessage = $0 }
                        )
                    }
                }
                if empty == .lookingFurther {
                    Text("Nothing saved on this phone matches.")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("activities.lookingFurther")
                }
                // Also when nothing matches: a match may be older than what's cached.
                if !activities.isEmpty {
                    OlderActivitiesRow()
                }
            }
            .task { await model.checkOlderActivities() }
            .accessibilityIdentifier("activities.list")
            .overlay {
                if empty == .noActivities {
                    ContentUnavailableView(
                        "No activities yet", systemImage: "figure.run",
                        description: Text("Link Strava on the server's Integrations page, then pull to refresh.")
                    )
                } else if empty == .nothingMatches, !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else if empty == .nothingMatches {
                    ContentUnavailableView(
                        "Nothing matches", systemImage: "line.3.horizontal.decrease.circle",
                        description: Text("No activities match the filter. Show everything from its menu.")
                    )
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("Totals", systemImage: "chart.bar") { model.showsTotals = true }
                        .accessibilityIdentifier("activities.totals")
                    Button("Records", systemImage: "trophy") { model.showsRecords = true }
                        .accessibilityIdentifier("activities.records")
                    ActivityFilterMenu(filter: $model.activityFilter, activities: activities, gear: gear)
                }
            }
            .searchable(text: $search, prompt: "Name or sport")
            .refreshable { await model.refresh(everything: true) }
            .navigationTitle("Activities")
            .safeAreaInset(edge: .bottom) { SyncStatusBanner(pending: pending) }
        } detail: {
            if let id = model.selectedActivityID, let activity = activities.first(where: { $0.remoteID == id }) {
                ActivityDetailView(
                    activity: activity, units: units, onRename: { renaming = activity }, onEdit: { editing = activity }
                )
            } else if model.openingActivityID != nil, model.openingActivityID == model.selectedActivityID {
                // One older than the cache, being read from the server (an "Open in the app" link).
                ProgressView("Opening the activity…")
                    .accessibilityIdentifier("activities.opening")
            } else {
                ContentUnavailableView("Pick an activity", systemImage: "figure.run")
            }
        }
        .sheet(item: $renaming) { activity in
            RenameActivitySheet(activity: activity)
        }
        .sheet(item: $editing) { activity in
            EditActivitySheet(activity: activity)
        }
        .sheet(isPresented: $model.showsTotals) {
            ActivityTotalsView(filter: filter, units: units)
        }
        .alert(
            "Activity", isPresented: Binding(get: { quickMessage != nil }, set: { if !$0 { quickMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(quickMessage ?? "")
        }
    }
}

/// Why the list has nothing to show, or nil when it has something.
enum EmptyActivities: Equatable {
    case noActivities
    /// None cached match, and the server has older ones (or may): the list reads on to find one.
    case lookingFurther
    /// None match, and there are no older ones.
    case nothingMatches

    init?(cached: Int, matching: Int, older: OlderActivitiesState) {
        guard matching == 0 else { return nil }
        if cached == 0 {
            self = .noActivities
        } else {
            self = older == .none ? .nothingMatches : .lookingFurther
        }
    }
}

/// The list's last row while the server has older activities than the cache: on screen, it
/// reads the next page into the cache (the server's 0.73.0), and the list goes on.
private struct OlderActivitiesRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.olderActivities {
        case .none:
            EmptyView()
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Try again") { Task { await model.loadOlderActivities() } }
                    .disabled(model.isOffline)
                    .accessibilityIdentifier("activities.older.retry")
            }
        case .unknown, .more, .loading:
            HStack(spacing: 8) {
                ProgressView()
                Text("Older activities")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("activities.older")
            // Each time the state changes while the row's on screen (a page in, and still more),
            // so it goes on until the row scrolls away. Run apart from the view's task, which
            // this very change cancels.
            .task(id: model.olderActivities) {
                guard model.olderActivities == .unknown || model.olderActivities == .more else { return }
                Task { await model.loadOlderActivities() }
            }
        }
    }
}

struct ActivityRow: View {
    let activity: CachedActivity
    let units: UnitSystem
    @ScaledMetric(relativeTo: .title3) private var iconSize = 26.0

    var body: some View {
        HStack(spacing: 12) {
            // The server's icons, as its web app shows them: a preset's, or else the sport's.
            Image(ServerIcon.forActivity(
                sport: activity.sportType, presetName: activity.presetName, name: activity.displayName
            ))
                .resizable()
                .scaledToFit()
                .frame(width: iconSize, height: iconSize)
                .foregroundStyle(.tint)
                .frame(width: 32)
                .accessibilityLabel(SportType.displayName(activity.sportType))  // the row doesn't name it
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(activity.displayName)
                        .font(.headline)
                        .lineLimit(1)
                    NotSentIcon(state: activity.syncState)
                }
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let summary = activity.conditionsSummary {
                    ConditionsSummaryLine(summary: summary, units: units)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        var parts: [String] = []
        if let date = activity.startDate {
            parts.append(DisplayFormat.start(date))
        }
        // Distance for runs only, for now: for a workout or yoga it's noise.
        if SportType.isRun(activity.sportType), let meters = activity.distanceMeters, meters > 0 {
            parts.append(DisplayFormat.distance(meters: meters, system: units))
        }
        if let seconds = activity.movingTimeSeconds {
            parts.append(DisplayFormat.duration(seconds: seconds))
        }
        return parts.joined(separator: " · ")
    }
}

struct ActivityDetailView: View {
    @Environment(AppModel.self) private var model
    let activity: CachedActivity
    let units: UnitSystem
    let onRename: () -> Void
    let onEdit: () -> Void
    @Query private var gear: [CachedGear]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    // A preset's icon, or else the sport's, as in the lists.
                    Label {
                        Text(SportType.displayName(activity.sportType))
                            .foregroundStyle(.secondary)
                    } icon: {
                        ServerIconImage(
                            ServerIcon.forActivity(
                                sport: activity.sportType, presetName: activity.presetName, name: activity.displayName
                            ),
                            size: 20, relativeTo: .subheadline
                        )
                    }
                    .font(.subheadline)
                    .accessibilityIdentifier("activity.sport")
                    Text(activity.displayName)
                        .font(.largeTitle.bold())
                    if let date = activity.startDate {
                        Text(date.formatted(date: .complete, time: .shortened))
                            .foregroundStyle(.secondary)
                    }
                }

                // As many columns as fit: two on a phone, more on an iPad.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    ForEach(stats, id: \.title) { stat in
                        StatTile(title: stat.title, value: stat.value)
                    }
                }

                if let used = gear.first(where: { $0.gearID == activity.gearID }) {
                    Label {
                        Text(used.displayName)
                    } icon: {
                        ServerIconImage(ServerIcon.forGear(kind: used.kind), size: 20, relativeTo: .subheadline)
                    }
                    .font(.subheadline.weight(.medium))
                    .accessibilityIdentifier("activity.gear")
                }
                if !tags.isEmpty {
                    Text(tags.joined(separator: " · "))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("activity.tags")
                }
                if let text = activity.activityDescription, !text.isEmpty {
                    Text(text)
                }
                if !activity.missing.isEmpty {
                    Label(ActivityGap.summary(activity.missing), systemImage: "exclamationmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("activity.missing")
                }

                if let polyline = activity.summaryPolyline, !polyline.isEmpty {
                    ActivityRouteSection(polyline: polyline, attribution: activity.attribution)
                }
                if let details = activity.details, !details.isEmpty {
                    ActivityDetailsSections(details: details, units: units)
                }
                if let conditions = activity.conditions, !conditions.isEmpty {
                    ActivityConditionsSection(conditions: conditions, units: units)
                }

                FullDetailsButton(activity: activity)
                if SampleKind.forSport(activity.sportType) != nil {
                    NotifyAgainButton(activityID: activity.remoteID)
                }

                if activity.syncState == .pendingUpdate {
                    Label("Changed here; not sent to the server yet.", systemImage: "icloud.and.arrow.up")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let attribution = activity.attribution {
                    // Garmin asks for this wherever its data is shown.
                    Text(attribution)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ViewOnStravaLink(stravaID: activity.stravaID)
                OpenOnServerLink(page: .activity(activity.remoteID))
            }
            .padding()
            .frame(maxWidth: 800, alignment: .leading)
        }
        .navigationTitle(activity.displayName)
        .navigationBarTitleDisplayMode(.inline)
        // Fetched by the server (on its own, or from another phone) since the cache stored it.
        .task(id: activity.detailsFetchedAt) {
            if activity.needsDetails { await model.loadDetails(activity.remoteID) }
        }
        // Not in a pull, and looked up after the activity syncs: read each time it opens, indoor
        // ones too, so the page shows what the server has (none for one that was always indoor,
        // and what it kept for one marked indoor since, as the web app shows it).
        .task(id: activity.remoteID) {
            await model.loadConditions(activity.remoteID)
        }
        .toolbar {
            Button("Rename", systemImage: "pencil", action: onRename)
            Button("Edit", systemImage: "slider.horizontal.3", action: onEdit)
                .accessibilityIdentifier("activity.edit")
        }
    }

    private var tags: [String] {
        var tags: [String] = []
        if activity.commute == true { tags.append("Commute") }
        if activity.trainer == true { tags.append("Indoor") }
        return tags
    }

    private var stats: [(title: String, value: String)] {
        var rows: [(String, String)] = []
        if let meters = activity.distanceMeters, meters > 0 {
            rows.append(("Distance", DisplayFormat.distance(meters: meters, system: units)))
        }
        if let seconds = activity.movingTimeSeconds {
            rows.append(("Moving time", DisplayFormat.duration(seconds: seconds)))
            if let meters = activity.distanceMeters, let pace = DisplayFormat.pace(meters: meters, seconds: seconds, system: units) {
                rows.append(("Pace", pace))
            }
        }
        if let seconds = activity.elapsedTimeSeconds {
            rows.append(("Elapsed", DisplayFormat.duration(seconds: seconds)))
        }
        if let gain = activity.elevationGainMeters, gain > 0 {
            rows.append(("Elevation gain", DisplayFormat.elevation(meters: gain, system: units)))
        }
        if let heartrate = activity.averageHeartrate {
            rows.append(("Avg heart rate", "\(Int(heartrate.rounded())) bpm"))
        }
        // The server sends 0 calories as none, as Strava does for an activity without them.
        if let calories = activity.caloriesKcal, calories > 0 {
            rows.append(("Calories", "\(Int(calories.rounded())) kcal"))
        }
        if let celsius = activity.averageTempC {
            rows.append(("Temperature", DisplayFormat.temperature(celsius: celsius, system: units)))
        }
        if let exertion = activity.perceivedExertion {
            rows.append(("Perceived exertion", "\(Int(exertion.rounded())) / 10"))
        }
        return rows
    }
}

struct StatTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.weight(.semibold).monospacedDigit())
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.background.secondary, in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

struct RenameActivitySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let activity: CachedActivity
    @Query private var presetRows: [CachedNamePresets]
    @State private var name = ""
    @State private var onStrava = true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                    .accessibilityIdentifier("rename.name")
                let presets = presetRows.first?.presets.forSport(activity.sportType) ?? []
                if !presets.isEmpty {
                    Section("Your presets") {
                        ForEach(presets, id: \.self) { preset in
                            Button {
                                Task { await save(preset, preset: true) }
                            } label: {
                                Label {
                                    Text(preset)
                                } icon: {
                                    if let icon = ServerIcon.forPreset(preset) {
                                        Image(icon).resizable().scaledToFit().accessibilityHidden(true)
                                    }
                                }
                            }
                            .accessibilityIdentifier("rename.preset")
                        }
                    }
                }
                Section {
                    Toggle("Rename on Strava too", isOn: $onStrava)
                } footer: {
                    Text("Renaming on Strava needs write permission for Strava on the server. "
                        + "Offline, the new name is sent when you're back online.")
                }
                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .navigationTitle("Rename")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        // A name typed that's a preset is sent as one, as the server would read it.
                        let preset = presetRows.first?.presets.find(name)
                        Task { await save(preset ?? name, preset: preset != nil) }
                    }
                    .disabled(!ActivityName.isValid(name))  // blank, only spaces, or too long
                    .accessibilityIdentifier("rename.save")
                }
            }
            .onAppear { name = activity.displayName }
        }
        .presentationDetents([.medium, .large])
    }

    private func save(_ name: String, preset: Bool) async {
        do {
            // The store tidies it (ActivityName), as the server would.
            try await model.rename(activity: activity.remoteID, to: name, onStrava: onStrava, preset: preset)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

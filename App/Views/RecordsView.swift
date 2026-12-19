import SwiftData
import SwiftUI
import TerminatorKit

/// Your fastest best efforts at each distance (`GET /activities/records`, the server's 0.77.0),
/// all time or in a year: a sheet over every tab, opened from Activities or Profile. Read from
/// the server each time it opens or the period changes, and shown from the cache
/// (``CachedRecords``), so it shows offline what the server said last.
struct RecordsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query private var kept: [CachedRecords]
    @Query private var profiles: [CachedProfile]
    @Query(Self.oldestActivity) private var oldest: [CachedActivity]
    @State private var period = RecordsPeriod.allTime
    /// Why the last read failed, shown under what's kept (or in its place, with nothing kept).
    @State private var error: String?
    /// Counts the reads started: only the latest one's outcome is shown.
    @State private var reads = 0

    private static var oldestActivity: FetchDescriptor<CachedActivity> {
        var descriptor = FetchDescriptor<CachedActivity>(
            predicate: #Predicate { $0.startDate != nil }, sortBy: [SortDescriptor(\.startDate)]
        )
        descriptor.fetchLimit = 1
        return descriptor
    }

    private var units: UnitSystem { profiles.first?.unitSystem ?? .metric }
    private var shown: CachedRecords? { kept.first { $0.period == period.key } }

    /// All time, then the server's years with best efforts (each answer has them, whatever its
    /// period), and the one picked even if it's gone from them. From a 0.77.0 server, which sends
    /// none, each year back to the oldest the phone knows of a run in: its oldest cached activity,
    /// or the oldest effort in all time's records (older than the cache keeps).
    private var periods: [RecordsPeriod] {
        // Any kept answer from 0.78.0 on has them: all time's first, then the one shown, then any,
        // so one kept from a 0.77.0 server (none) doesn't hide a newer answer's.
        let answers = ([kept.first { $0.period == RecordsPeriod.allTime.key }, shown] + kept).compactMap { $0?.records }
        if let years = answers.lazy.compactMap(\.years).first {
            let offered = RecordsPeriod.offered(years: years)
            return offered.contains(period) ? offered : offered + [period]
        }
        let calendar = Calendar.current
        let thisYear = calendar.component(.year, from: .now)
        let allTime = kept.first { $0.period == RecordsPeriod.allTime.key }?.records
        let dates = (allTime?.distances.flatMap(\.efforts).map(\.startDate) ?? []) + oldest.compactMap(\.startDate)
        let oldestYear = dates.map { calendar.component(.year, from: $0) }.min() ?? thisYear
        return RecordsPeriod.offered(newest: thisYear, oldest: oldestYear)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Period", selection: $period) {
                        ForEach(periods, id: \.self) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("records.period")
                } footer: {
                    Text("Your fastest stretch of each distance inside any run, as Strava measures them.")
                }
                content
            }
            .navigationTitle("Records")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: RunsWithoutDetails.self) { link in RunsWithoutDetailsView(period: link.period, units: units) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { OpenOnServerLink(page: .records) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .refreshable { await load(period) }
            .task(id: period) { await load(period) }
            // A failed read was about the period before: the new one's read says its own.
            .onChange(of: period) { error = nil }
        }
    }

    @ViewBuilder private var content: some View {
        if let shown, let records = shown.records {
            if let error {
                Section {
                    Label {
                        let when = shown.fetchedAt.formatted(.relative(presentation: .named))
                        Text("Couldn't reach the server, so this is what it said \(when). \(error)")
                    } icon: {
                        Image(systemName: "wifi.slash")
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("records.stale")
                }
            }
            if records.distances.isEmpty {
                ContentUnavailableView(
                    period == .allTime ? "No best efforts yet" : "No best efforts in \(period.title)", systemImage: "trophy",
                    description: Text("Strava measures them in runs' full details. Fetch a run's on its page.")
                )
            }
            ForEach(records.distances) { distance in
                Section {
                    ForEach(Array(distance.efforts.enumerated()), id: \.offset) { place, effort in
                        RecordRow(place: place + 1, distance: distance, effort: effort, units: units)
                    }
                } header: {
                    Text(distance.name)
                }
            }
            if records.runsWithoutDetails > 0 {
                Section {
                    NavigationLink(value: RunsWithoutDetails(period: period)) {
                        Text(Self.missingSummary(records.runsWithoutDetails, period: period))
                    }
                    .accessibilityIdentifier("records.withoutDetails")
                }
            }
            if !records.garminDevices.isEmpty {
                // Garmin asks for its devices to be named beside what's built from their data.
                Section {
                    Text(records.garminDevices.joined(separator: ", "))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } else if let error {
            ContentUnavailableView("Can't show your records", systemImage: "wifi.slash", description: Text(error))
        } else {
            ProgressView().frame(maxWidth: .infinity)
        }
    }

    private func load(_ period: RecordsPeriod) async {
        reads += 1
        let read = reads
        do {
            try await model.loadRecords(period)
            guard read == reads else { return }  // a newer read is on its way
            error = nil
        } catch is CancellationError {
            return
        } catch {
            guard read == reads else { return }
            self.error = error.localizedDescription
        }
    }

    /// "12 runs in 2026 have no full details yet, so their best efforts may be missing."
    static func missingSummary(_ count: Int, period: RecordsPeriod) -> String {
        let runs = count == 1 ? "1 run" : "\(count.formatted()) runs"
        let year = if case let .year(year) = period { " in \(year)" } else { "" }
        let verb = count == 1 ? "has" : "have"
        let their = count == 1 ? "its" : "their"
        return "\(runs)\(year) \(verb) no full details yet, so \(their) best efforts may be missing."
    }
}

/// One of a distance's fastest: its place, time and pace, and the run it was in.
private struct RecordRow: View {
    @Environment(AppModel.self) private var model
    let place: Int
    let distance: ActivityRecordsDTO.Distance
    let effort: ActivityRecordsDTO.Effort
    let units: UnitSystem

    var body: some View {
        Button {
            Task { await model.openFromRecords(effort.activityID) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\(place)")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 18, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(effort.activityName ?? "Untitled")
                    Text(effort.startDate.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let attribution = effort.attribution {
                        Text(attribution).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(DisplayFormat.duration(seconds: effort.elapsedTimeSeconds))
                        .font(.body.monospacedDigit())
                    if let pace = DisplayFormat.pace(meters: distance.distanceMeters, seconds: effort.elapsedTimeSeconds, system: units) {
                        Text(pace).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("records.effort")
    }
}

/// Records' link to its list of runs without full details, in the period whose count it showed.
private struct RunsWithoutDetails: Hashable {
    let period: RecordsPeriod
}

/// The runs in a period whose best efforts Records may be missing (`details=false`), newest first,
/// a page at a time as the list scrolls. Each opens its run, whose page can fetch its full details. Online
/// only: it's a list to act on, and it changes as they're fetched.
struct RunsWithoutDetailsView: View {
    @Environment(AppModel.self) private var model
    let period: RecordsPeriod
    let units: UnitSystem
    @State private var runs: [ActivityDTO] = []
    @State private var total = 0
    @State private var next: String?
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        List {
            if !runs.isEmpty {
                Section {
                    ForEach(runs, id: \.id) { run in
                        Button {
                            Task { await model.openFromRecords(run.id) }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(run.displayName)
                                Text(Self.summary(run, units: units)).font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("records.runWithoutDetails")
                        .task { if run.id == runs.last?.id { await loadMore() } }
                    }
                } header: {
                    Text(total == 1 ? "1 run" : "\(total.formatted()) runs")
                } footer: {
                    Text("Open one to get its full details from Strava. The web app's Settings can fetch them for every run.")
                }
            } else if loaded, error == nil {
                // Only from an answer: a failed read says so below, and claims nothing about them.
                ContentUnavailableView("Every run has its full details", systemImage: "checkmark.circle")
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.secondary)
            } else if !loaded {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Without full details")
        .navigationBarTitleDisplayMode(.inline)
        .task { if !loaded { await load(cursor: nil) } }
        .refreshable { await load(cursor: nil) }
    }

    private func loadMore() async {
        guard let next else { return }
        await load(cursor: next)
    }

    private func load(cursor: String?) async {
        do {
            let page = try await model.runsWithoutDetails(period, cursor: cursor)
            runs = cursor == nil ? page.items : runs + page.items.filter { item in !runs.contains { $0.id == item.id } }
            total = page.total
            next = page.nextCursor
            error = nil
        } catch is CancellationError {
            return
        } catch {
            self.error = "Couldn't read them: \(error.localizedDescription)"
        }
        loaded = true
    }

    /// "Mar 1, 2026 · 5.00 km".
    static func summary(_ run: ActivityDTO, units: UnitSystem) -> String {
        [
            run.startDate?.formatted(date: .abbreviated, time: .omitted),
            run.distanceMeters.map { DisplayFormat.distance(meters: $0, system: units) }
        ].compactMap(\.self).joined(separator: " · ")
    }
}

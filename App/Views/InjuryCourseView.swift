import SwiftData
import SwiftUI
import TerminatorKit

/// An injury's course (`GET /injuries/{id}/course`), as on the server's injury page: each day with
/// check-ins or activities, newest first, its check-ins beside what you did. Narrowed to sports
/// and name presets from the toolbar. Read from the server as it shows: online only.
struct InjuryCourseView: View {
    @Environment(AppModel.self) private var model
    /// Observed: a sync that gives it its server id starts a read. One that removes it while
    /// this shows leaves it deleted, so it's checked before reading it (as the injury's page does).
    let injury: CachedInjury
    @Query private var presetRows: [CachedNamePresets]
    @State private var days: [CourseDayDTO]?
    @State private var error: String?
    @State private var filter = CourseFilter()
    /// Every sport the course has shown, so a sport filtered out can be picked again.
    @State private var sportsSeen: Set<String> = []
    /// Counts the reads started (by the filter, the injury reaching the server, or a pull to
    /// refresh): only the latest one's answer is shown, whichever comes back last.
    @State private var reads = 0

    /// What a read depends on: a new one starts when either changes.
    private struct Request: Equatable {
        var remoteID: UUID?
        var filter: CourseFilter
    }

    private func request(_ injury: CachedInjury) -> Request {
        Request(remoteID: injury.remoteID, filter: filter)
    }

    var body: some View {
        if injury.isDeleted || injury.modelContext == nil {
            ContentUnavailableView("This injury is gone", systemImage: "bandage")
        } else {
            course(injury)
        }
    }

    private func course(_ injury: CachedInjury) -> some View {
        List {
            if let days {
                if days.isEmpty {
                    ContentUnavailableView(
                        "Nothing yet", systemImage: "calendar",
                        description: Text(filter.isEmpty
                            ? "No check-ins, and no activities while it's lasted."
                            : "Nothing that matches. Show everything to see the rest.")
                    )
                }
                ForEach(days) { day in
                    Section { dayContent(day) } header: { Text(heading(day.date, start: injury.startDay)) }
                }
            } else if let error {
                ContentUnavailableView("Can't show its course", systemImage: "wifi.slash", description: Text(error))
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .accessibilityIdentifier("course.list")
        .navigationTitle("Course")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { filterMenu }
        .refreshable { await load(request(injury)) }
        .task(id: request(injury)) { await load(request(injury)) }
    }

    @ViewBuilder private func dayContent(_ day: CourseDayDTO) -> some View {
        ForEach(day.checkIns) { checkIn in
            VStack(alignment: .leading, spacing: 2) {
                Label(Self.summary(checkIn), systemImage: "bandage")
                if let note = checkIn.note { Text(note).font(.subheadline).foregroundStyle(.secondary) }
            }
            .accessibilityElement(children: .combine)
        }
        ForEach(day.activities) { activity in
            // Opens it on Activities: one older than the cache is read from the server first.
            Button { Task { await model.openActivity(activity.id) } } label: { activityLabel(activity) }
                .tint(.primary)
                .accessibilityIdentifier("course.activity")
        }
    }

    private func activityLabel(_ activity: CourseActivityDTO) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(activity.name ?? "Untitled activity")
                Text([SportType.displayName(activity.sportType), activity.startDate?.formatted(date: .omitted, time: .shortened)]
                    .compactMap(\.self).joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let attribution = activity.attribution {
                    Text(attribution).font(.caption).foregroundStyle(.secondary)
                }
            }
        } icon: {
            ServerIconImage(ServerIcon.forActivity(sport: activity.sportType, presetName: nil, name: activity.name), size: 20)
        }
        .accessibilityElement(children: .combine)
    }

    /// Sports it has shown, and the name presets, each a switch; and a way back to everything.
    private var filterMenu: some View {
        Menu {
            if !sportsSeen.isEmpty {
                Section("Sports") {
                    ForEach(sportsSeen.sorted(by: { Self.sportName($0) < Self.sportName($1) }), id: \.self) { sport in
                        Toggle(Self.sportName(sport), isOn: binding(sport, in: \.sportTypes))
                    }
                }
            }
            let presets = Self.presets(presetRows.first?.presets)
            if !presets.isEmpty {
                Section("Name presets") {
                    ForEach(presets, id: \.self) { preset in
                        Toggle(preset, isOn: binding(preset, in: \.presets))
                    }
                }
            }
            if !filter.isEmpty {
                Button("Show everything", systemImage: "line.3.horizontal.decrease.circle") { filter = CourseFilter() }
            }
        } label: {
            Label("Filter", systemImage: filter.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityIdentifier("course.filter")
    }

    private func binding(_ value: String, in path: WritableKeyPath<CourseFilter, Set<String>>) -> Binding<Bool> {
        Binding(
            get: { filter[keyPath: path].contains(value) },
            set: { on in
                if on { filter[keyPath: path].insert(value) } else { filter[keyPath: path].remove(value) }
            }
        )
    }

    private func load(_ request: Request) async {
        reads += 1
        let read = reads
        do {
            let answer = try await model.injuryCourse(request.remoteID, filter: request.filter)
            guard read == reads else { return }  // a newer read is on its way
            days = answer
            error = nil
            // "unknown" is the server's word for no sport: an activity without one is sent as it.
            sportsSeen.formUnion(answer.flatMap(\.activities).map { Self.filterSport($0.sportType) })
        } catch is CancellationError {
            return
        } catch {
            guard read == reads else { return }
            self.error = error.localizedDescription
            days = nil
        }
    }

    /// "Today · day 6": the day, and which day of the injury it was.
    private func heading(_ day: DayKey, start: DayKey?) -> String {
        let into = start.flatMap { InjuryDates.dayOfInjury(day, startedOn: $0) }
        return [InjuryDates.day(day), into.map { "day \($0)" }].compactMap(\.self).joined(separator: " · ")
    }

    /// What the filter sends for an activity's sport: the server's "unknown" for none (or blank).
    static func filterSport(_ sport: String?) -> String {
        guard let sport, !sport.isEmpty else { return "unknown" }
        return sport
    }

    /// A sport as the filter names it: the server's "unknown" is an activity without one.
    static func sportName(_ sport: String) -> String {
        sport == "unknown" ? "No sport" : SportType.displayName(sport)
    }

    /// "Pain 3/10 · Better", or "Checked in" for one with only a note.
    static func summary(_ checkIn: CheckInDTO) -> String {
        let parts = [checkIn.pain.map { "Pain \($0)/10" }, checkIn.feeling?.rawValue.capitalized].compactMap(\.self)
        return parts.isEmpty ? "Checked in" : parts.joined(separator: " · ")
    }

    /// Every preset once, by sport type, then in the user's order (the server's `ordered`).
    static func presets(_ presets: NamePresets?) -> [String] {
        guard let presets else { return [] }
        var seen = Set<String>()
        return presets.sports.flatMap { presets.forSport($0) }.filter { seen.insert(NamePresets.key($0)).inserted }
    }
}

import Charts
import SwiftData
import SwiftUI
import TerminatorKit

/// Words for injuries and check-ins.
enum InjuryWords {
    /// "Since Dec 10 · day 7", or "Dec 1 – Dec 20 · 20 days" once it's over (``InjuryDates``).
    static func dates(_ injury: CachedInjury) -> String {
        guard let start = injury.startDay else { return injury.startedOn }
        return InjuryDates.span(start: start, end: injury.endDay)
    }

    /// A check-in's day ("Yesterday", "Wed, Dec 30, 2026"), with which day of the injury it was.
    static func day(_ checkIn: CachedCheckIn, injuryStart: DayKey?) -> String {
        guard let day = checkIn.day else { return checkIn.checkedOn }
        let into = injuryStart.flatMap { InjuryDates.dayOfInjury(day, startedOn: $0) }
        return [InjuryDates.day(day), into.map { "day \($0)" }].compactMap(\.self).joined(separator: " · ")
    }

    /// The check-ins as the pain chart reads them (``PainTrend``).
    static func painPoints(_ checkIns: [CachedCheckIn]) -> [PainTrend.Point] {
        PainTrend.points(checkIns.map { PainTrend.CheckIn(day: $0.day, pain: $0.pain, createdAt: $0.createdAt) })
    }

    /// "Pain 3/10 · Better · Today".
    static func checkIn(_ checkIn: CachedCheckIn, withDay: Bool = true) -> String {
        var parts: [String] = []
        if let pain = checkIn.pain { parts.append("Pain \(pain)/10") }
        if let feeling = checkIn.feeling { parts.append(feeling.rawValue.capitalized) }
        if withDay, let day = checkIn.day { parts.append(InjuryDates.day(day)) }
        return parts.joined(separator: " · ")
    }
}

struct InjuryRow: View {
    let injury: CachedInjury
    /// Its check-ins (any order), for the latest and whether one is waiting to be sent. No
    /// default, so no list can leave them out and miss a check-in waiting to be sent.
    let checkIns: [CachedCheckIn]
    /// The "Current" or "Over" badge. Home leaves it out: it lists only current injuries, and
    /// needs the room for its "Check in".
    var showsStatus = true

    private var latest: CachedCheckIn? { checkIns.max(by: CheckInOrder.isOlder) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(injury.name)
                NotSentIcon(state: injury.rowState(checkIns: checkIns))
                if showsStatus {
                    Spacer(minLength: 4)
                    InjuryBadge(isCurrent: injury.isCurrent)
                }
            }
            Text([injury.place, InjuryWords.dates(injury)].compactMap(\.self).joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
            if let latest {
                Text("Last check-in: " + InjuryWords.checkIn(latest))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// "Current" or "Over", as a small capsule: the same on an injury's page and in every list of them.
struct InjuryBadge: View {
    let isCurrent: Bool

    var body: some View {
        Text(isCurrent ? "Current" : "Over")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(isCurrent ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            .background(isCurrent ? AnyShapeStyle(.orange.opacity(0.15)) : AnyShapeStyle(.quaternary), in: .capsule)
            .accessibilityIdentifier("injury.status")
    }
}

/// An injury: a header card (name, place, dates, whether it's current, the latest pain), the
/// check-in buttons, its pain over time, and its check-ins, newest first.
struct InjuryDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let injury: CachedInjury
    @Query private var checkIns: [CachedCheckIn]
    @State private var checkingIn = false
    @State private var editing = false
    @State private var confirmingDelete = false
    @State private var message: String?

    init(injury: CachedInjury) {
        self.injury = injury
        _checkIns = Query(
            filter: CachedCheckIn.visible(of: injury.localID),
            sort: [SortDescriptor(\.checkedOn, order: .reverse), SortDescriptor(\.createdAt, order: .reverse)]
        )
    }

    var body: some View {
        if injury.isDeleted || injury.modelContext == nil {
            ContentUnavailableView("This injury is gone", systemImage: "bandage")
        } else {
            details
        }
    }

    private var details: some View {
        List {
            Section { header }
            actions
            painChart
            if injury.isCurrent { PauseWorkoutsSection() }
            Section {
                NavigationLink {
                    InjuryCourseView(injury: injury)
                } label: {
                    Label("Its course", systemImage: "calendar.day.timeline.leading")
                }
                .accessibilityIdentifier("injury.course")
            } footer: {
                Text("Its check-ins beside what you did each day. Needs the network.")
            }
            Section("Check-ins") {
                ForEach(checkIns) { checkIn in
                    CheckInRow(checkIn: checkIn, injuryStart: injury.startDay)
                }
                .onDelete { offsets in
                    let ids = offsets.map { checkIns[$0].localID }
                    Task { for id in ids { try? await model.deleteCheckIn(id) } }
                }
                if checkIns.isEmpty {
                    Text("No check-ins yet. Check in to keep track of how it's going.").foregroundStyle(.secondary)
                }
            }
            if let id = injury.remoteID {
                Section { OpenOnServerLink(page: .injury(id)) }
            }
        }
        .accessibilityIdentifier("injury.list")
        .navigationTitle(injury.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Edit", systemImage: "pencil") { editing = true }
                .accessibilityIdentifier("injury.edit")
            Button("Delete", systemImage: "trash", role: .destructive) { confirmingDelete = true }
        }
        .sheet(isPresented: $checkingIn) { CheckInSheet(injury: injury, previous: checkIns) }
        .sheet(isPresented: $editing) { InjuryFormSheet(injury: injury) }
        .alert("Delete this injury?", isPresented: $confirmingDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { delete() }
        } message: {
            Text("Its check-ins go with it.")
        }
    }

    /// Name, place, dates and status, the latest pain, and the note.
    @ViewBuilder private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(injury.name).font(.title2.bold())
                Spacer(minLength: 8)
                InjuryBadge(isCurrent: injury.isCurrent)
            }
            if let place = injury.place { Text(place).foregroundStyle(.secondary) }
            Text(InjuryWords.dates(injury)).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        if let latest = checkIns.first(where: { $0.pain != nil }), let pain = latest.pain {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(pain)").font(.largeTitle.bold()).monospacedDigit()
                VStack(alignment: .leading, spacing: 0) {
                    Text("out of 10 pain").font(.subheadline)
                    Text([latest.feeling?.rawValue.capitalized, latest.day.map { InjuryDates.day($0) }].compactMap(\.self)
                        .joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("injury.latestPain")
        }
        if let note = injury.note { Text(note) }
        if injury.syncState != .synced {
            Label("Changed here; not sent to the server yet.", systemImage: "icloud.and.arrow.up")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    /// Check in, and while it's current, end it today: buttons under the header, not rows.
    private var actions: some View {
        Section {
            HStack(spacing: 12) {
                Button { checkingIn = true } label: {
                    Text("Check in").lineLimit(1).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("injury.checkIn")
                if injury.isCurrent {
                    Button { endToday() } label: {
                        Text("It's over today").lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("injury.overToday")
                }
            }
            .controlSize(.large)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            if let message { Text(message).foregroundStyle(.red) }
        }
    }

    /// Pain by day, once two days have one (``PainTrend``).
    @ViewBuilder private var painChart: some View {
        let points = InjuryWords.painPoints(checkIns)
        if PainTrend.showsChart(points) {
            Section("Pain") {
                Chart(points) { point in
                    let day = point.day.date() ?? .now
                    LineMark(x: .value("Day", day, unit: .day), y: .value("Pain", point.pain))
                    PointMark(x: .value("Day", day, unit: .day), y: .value("Pain", point.pain))
                }
                .chartYScale(domain: 0...10)
                .chartYAxis { AxisMarks(values: [0, 5, 10]) }
                .frame(height: 140)
                .accessibilityLabel("Pain over time")
                .accessibilityIdentifier("injury.painChart")
            }
        }
    }

    private func endToday() {
        var fields = injury.fields
        fields.endedOn = DayKey(date: .now)
        Task {
            do { try await model.updateInjury(injury.localID, fields) } catch { message = error.localizedDescription }
        }
    }

    private func delete() {
        let id = injury.localID
        dismiss()
        Task { try? await model.deleteInjury(id) }
    }
}

struct CheckInRow: View {
    let checkIn: CachedCheckIn
    let injuryStart: DayKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(InjuryWords.day(checkIn, injuryStart: injuryStart))
                Spacer()
                NotSentIcon(state: checkIn.syncState)
            }
            let summary = InjuryWords.checkIn(checkIn, withDay: false)
            if !summary.isEmpty { Text(summary).font(.subheadline).foregroundStyle(.secondary) }
            if let note = checkIn.note { Text(note).font(.subheadline) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Injuries that are over, latest end first.
struct PastInjuriesView: View {
    @Query(filter: CachedInjury.visible) private var injuries: [CachedInjury]
    @Query(filter: CachedCheckIn.allVisible) private var checkIns: [CachedCheckIn]

    var body: some View {
        let past = injuries.filter { !$0.isCurrent }.sorted { ($0.endedOn ?? "") > ($1.endedOn ?? "") }
        List(past) { injury in
            NavigationLink {
                InjuryDetailView(injury: injury)
            } label: {
                InjuryRow(injury: injury, checkIns: checkIns.filter { $0.injuryLocalID == injury.localID })
            }
        }
        .overlay {
            if past.isEmpty {
                ContentUnavailableView(
                    "No past injuries", systemImage: "bandage",
                    description: Text("An injury you mark as over moves here.")
                )
            }
        }
        .navigationTitle("Past injuries")
    }
}

/// Adds an injury, or changes one.
struct InjuryFormSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let injury: CachedInjury?

    @State private var name = ""
    @State private var bodyPart = ""
    @State private var side: InjurySide?
    @State private var startedOn = Date.now
    @State private var isOver = false
    @State private var endedOn = Date.now
    @State private var note = ""
    @State private var loaded = false
    @State private var error: String?
    @State private var isSaving = false
    /// Made once, so a second tap on Save can't add it twice.
    @State private var newID = UUID()

    /// Suggestions only: any text will do, as on the server.
    private static let places = [
        "Foot", "Heel", "Achilles", "Ankle", "Shin", "Calf", "Knee", "Hamstring", "Quad", "Hip", "Groin", "Lower back",
        "Back", "Neck", "Shoulder", "Elbow", "Wrist"
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What it is (Sprained ankle)", text: $name)
                        .accessibilityIdentifier("injury.name")
                    HStack {
                        TextField("Where (optional)", text: $bodyPart)
                        Menu {
                            ForEach(Self.places, id: \.self) { place in Button(place) { bodyPart = place } }
                        } label: {
                            Image(systemName: "list.bullet").accessibilityLabel("Common places")
                        }
                    }
                    Picker("Side", selection: $side) {
                        Text("None").tag(InjurySide?.none)
                        ForEach(InjurySide.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
                    }
                }
                Section {
                    DatePicker("Started", selection: $startedOn, in: ...Date.now, displayedComponents: .date)
                    Toggle("It's over", isOn: $isOver)
                    if isOver {
                        DatePicker("Over on", selection: $endedOn, in: startedOn...max(startedOn, .now), displayedComponents: .date)
                    }
                }
                Section {
                    TextField("Note", text: $note, axis: .vertical).lineLimit(2...6)
                } footer: {
                    Text("Only you can see your injuries: they're never sent anywhere else.")
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(injury == nil ? "Add an injury" : "Edit injury")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                        .accessibilityIdentifier("injury.save")
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !loaded, let injury else { return }
        loaded = true
        name = injury.name
        bodyPart = injury.bodyPart ?? ""
        side = injury.side
        startedOn = injury.startDay?.date() ?? .now
        isOver = !injury.isCurrent
        endedOn = injury.endDay?.date() ?? .now
        note = injury.note ?? ""
    }

    private func save() async {
        guard !isSaving else { return }
        isSaving = true  // until it closes, or there's something to put right
        let fields = InjuryFields(
            name: name, bodyPart: bodyPart, side: side, startedOn: DayKey(date: startedOn),
            endedOn: isOver ? DayKey(date: max(endedOn, startedOn)) : nil, note: note
        )
        do {
            if let injury {
                try await model.updateInjury(injury.localID, fields)
            } else {
                try await model.addInjury(fields, localID: newID)
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
            isSaving = false
        }
    }
}

/// How an injury is on a day: a pain score, how it feels, a note (any of them).
struct CheckInSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let injury: CachedInjury

    @State private var day = Date.now
    @State private var scoresPain = true
    @State private var pain: Double
    @State private var feeling: CheckInFeeling?
    @State private var note = ""
    @State private var error: String?
    @State private var isSaving = false
    /// Made once, so a second tap on Save can't add it twice.
    @State private var newID = UUID()

    /// Its earlier check-ins (any order): the pain starts where the last one scored left it.
    init(injury: CachedInjury, previous: [CachedCheckIn]) {
        self.injury = injury
        let newestFirst = previous.sorted { CheckInOrder.isOlder($1, $0) }
        _pain = State(initialValue: Double(InjuryRules.startingPain(after: newestFirst.map(\.pain))))
    }

    private var hasSomething: Bool {
        scoresPain || feeling != nil || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Pain score", isOn: $scoresPain)
                    if scoresPain {
                        VStack(alignment: .leading) {
                            Text("\(Int(pain)) of 10").font(.headline.monospacedDigit())
                            Slider(value: $pain, in: 0...10, step: 1) {
                                Text("Pain")
                            } minimumValueLabel: {
                                Text("0")
                            } maximumValueLabel: {
                                Text("10")
                            }
                            .accessibilityIdentifier("checkIn.pain")
                        }
                    }
                } footer: {
                    Text("0 is no pain, 10 the worst.")
                }
                Section("Since the last check-in") {
                    Picker("Feels", selection: $feeling) {
                        Text("—").tag(CheckInFeeling?.none)
                        ForEach(CheckInFeeling.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    TextField("Note", text: $note, axis: .vertical).lineLimit(2...6)
                    // Never a backwards range, which would crash: a start the phone thinks is after
                    // today (a server ahead of the phone's clock) still allows today.
                    let now = Date.now
                    let start = min(injury.startDay?.date() ?? .distantPast, now)
                    DatePicker("Day", selection: $day, in: start...now, displayedComponents: .date)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Check in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(!hasSomething || isSaving)
                        .accessibilityIdentifier("checkIn.save")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() async {
        guard !isSaving else { return }
        isSaving = true  // until it closes, or there's something to put right
        let fields = CheckInFields(
            checkedOn: DayKey(date: day), pain: scoresPain ? Int(pain) : nil, feeling: feeling, note: note
        )
        do {
            try await model.checkIn(injury.localID, fields, localID: newID)
            dismiss()
        } catch {
            self.error = error.localizedDescription
            isSaving = false
        }
    }
}

import SwiftData
import SwiftUI
import TerminatorKit

/// Logs a workout, for an activity or on its own, from a routine, a past one or neither, or changes one.
struct WorkoutFormSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let workout: CachedWorkout?
    var activity: CachedActivity?
    /// The routine to start from: either of its ids. Without one, an activity's is the one tied to
    /// its name preset in the rotation.
    var routineID: UUID?
    /// The past workout to start from.
    var again: CachedWorkout?
    @Query private var profiles: [CachedProfile]
    @Query private var rotations: [CachedRotation]
    @Query(filter: CachedRoutine.visible) private var routines: [CachedRoutine]

    @State private var name = ""
    @State private var day = Date.now
    @State private var latestDay = Date.now
    @State private var note = ""
    @State private var activityID: UUID?
    /// Those it can be attached to: its day's, and the one it had when the form opened.
    @State private var choices: [WorkoutActivityChoice] = []
    @State private var entries: [WorkoutEntryDraft] = []
    /// What it opened with: only what's changed from it is sent.
    @State private var original: WorkoutFields?
    /// The units it opened with: what's typed is in them, also if Settings changes meanwhile.
    @State private var units = UnitSystem.metric
    @State private var loaded = false
    @State private var isSaving = false
    /// A new one's id, for as long as the form is open: saved twice, it's still one.
    @State private var newID = UUID()
    /// The routine it was filled in from, which can be deleted elsewhere while this is open.
    @State private var startedFrom: (id: UUID, name: String)?
    /// The past one it was filled in from, and its exercises that can't be logged any more.
    @State private var startedAgain: StartedAgain?
    /// The exercises of the past one last picked, when every one has been deleted since.
    @State private var nothingLeft: [String] = []
    /// Those offered to start from.
    @State private var past: [PastWorkout] = []
    @State private var lastSets: [UUID: LastSets] = [:]
    /// Goes up when workouts have been read from the server since the form opened.
    @State private var timesRead = 0
    /// The one to start from, till it's been read.
    @State private var wantedRoutine: UUID?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (optional)", text: $name).accessibilityIdentifier("workout.name")
                    DatePicker("Day", selection: $day, in: ...latestDay, displayedComponents: .date)
                    activityRow
                    TextField("Note", text: $note, axis: .vertical).lineLimit(1...8)
                }
                if workout == nil { startSection }
                WorkoutEntriesEditor(entries: $entries, units: units, lastSets: lastSets)
                if let error { Text(error).foregroundStyle(.red).accessibilityIdentifier("workout.error") }
            }
            .navigationTitle(workout == nil ? "Log a workout" : "Edit workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(isSaving)
                        .accessibilityIdentifier("workout.save")
                }
            }
            .onAppear(perform: load)
            .onChange(of: day) { readChoices() }
            .task(id: LastSetsAsked(exercises: Set(entries.map(\.entry.exerciseID)), day: DayKey(date: day), timesRead: timesRead)) {
                await readLastSets()
            }
            // Its workout may be older than what's been read: then Save says so.
            .task(id: activityID) { if let activityID { await model.loadWorkout(ofActivity: activityID) } }
            .interactiveDismissDisabled(!entries.isEmpty)  // a swipe would lose what's typed
            .task { await readRoutines() }
            .task { await readPast() }
        }
    }

    @ViewBuilder private var activityRow: some View {
        if choices.isEmpty {
            LabeledContent("Activity", value: "None that day without a workout")
                .accessibilityIdentifier("workout.activityChoice")
        } else {
            Picker("Activity", selection: $activityID) {
                Text("None").tag(UUID?.none)
                ForEach(choices) { choice in
                    let time = choice.start.map { ", " + $0.formatted(date: .omitted, time: .shortened) } ?? ""
                    Text((choice.name ?? "Its activity") + time).tag(UUID?.some(choice.id))
                }
            }
            .accessibilityIdentifier("workout.activityChoice")
        }
    }

    private func readChoices() {
        let kept = [activityID, original?.activityID, activity?.remoteID].compactMap(\.self)
        choices = (try? WorkoutActivityChoice.offered(
            on: DayKey(date: day), timeZone: model.workoutTimeZone(profiles.first), keeping: kept, in: context
        )) ?? []
    }

    @ViewBuilder private var startSection: some View {
        if let startedAgain, !entries.isEmpty {
            Section {
                LabeledContent("From", value: "\(startedAgain.fields.title), \(WorkoutWords.day(startedAgain.fields.doneOn))")
                    .accessibilityIdentifier("workout.startedAgain")
                Button("Start empty instead", role: .destructive, action: startEmpty)
            } footer: {
                let gone = startedAgain.leftOut
                Text(
                    "Filled in with what you did then: change what went differently."
                        + (gone.isEmpty ? "" : " Left out, as deleted since: \(gone.formatted(.list(type: .and))).")
                )
            }
        } else if let startedFrom, !entries.isEmpty {
            Section {
                LabeledContent("Routine", value: startedFrom.name)
                    .accessibilityIdentifier("workout.startedFrom")
                Button("Start empty instead", role: .destructive, action: startEmpty)
            } footer: {
                Text("Filled in with the sets to aim for: change what went differently.")
            }
        } else if wantedRoutine != nil {
            Section { ProgressView("Getting the routine…") }
        } else if entries.isEmpty, !routines.isEmpty || !past.isEmpty || !nothingLeft.isEmpty {
            Section {
                if !routines.isEmpty {
                    Menu {
                        ForEach(CachedRoutine.inOrder(routines).filter { !$0.fields.entries.isEmpty }) { routine in
                            Button(routine.fields.name) { start(from: routine) }
                        }
                    } label: {
                        wholeRow("Start from a routine")
                    }
                    .accessibilityIdentifier("workout.routine")
                }
                if !past.isEmpty {
                    Menu {
                        ForEach(past) { workout in
                            Button("\(workout.fields.title), \(WorkoutWords.day(workout.fields.doneOn))") { start(again: workout.fields) }
                        }
                    } label: {
                        wholeRow("Start from last time")
                    }
                    .accessibilityIdentifier("workout.past")
                }
            } footer: {
                if !nothingLeft.isEmpty {
                    Text("Nothing to fill in from that workout: deleted since, \(nothingLeft.formatted(.list(type: .and))).")
                }
            }
        }
    }

    /// A menu in a form opens only from its label, which is as wide as its words by itself.
    private func wholeRow(_ title: String) -> some View {
        Text(title).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
    }

    private func start(again fields: WorkoutFields) {
        guard let (done, leftOut) = try? WorkoutLastTime.again(fields, in: context) else { return }
        nothingLeft = done.isEmpty ? leftOut : []
        if done.isEmpty { return }
        if name.isEmpty { name = fields.name ?? "" }
        entries = done.map { WorkoutEntryDraft($0, units: units) }
        startedAgain = StartedAgain(fields: fields, leftOut: leftOut)
        startedFrom = nil  // filled in from a routine before, and emptied
    }

    /// Quietly: without them, or an older one, there's only less to offer.
    private func readPast() async {
        await showPast()
        guard await !model.hasReadWorkouts(), (try? await model.readWorkoutsIfMissing()) != nil else { return }
        timesRead += 1
        await showPast()
    }

    private func showPast() async {
        guard workout == nil, let found = try? await WorkoutLastTime.startable(in: context.container) else { return }
        past = found
    }

    /// Asked for others meanwhile, this is cancelled, and those come instead.
    private func readLastSets() async {
        let asked = Set(entries.map(\.entry.exerciseID))
        let found = try? await WorkoutLastTime.sets(
            of: asked, by: DayKey(date: day), except: workout?.localID, in: context.container
        )
        if let found, !Task.isCancelled { lastSets = found }
    }

    private func start(from routine: CachedRoutine) {
        let fields = routine.fields
        if name.isEmpty { name = fields.name }
        entries = fields.entries.map { WorkoutEntryDraft($0, units: units) }
        startedFrom = (routine.localID, fields.name)
        startedAgain = nil
        nothingLeft = []
        wantedRoutine = nil
    }

    private func startEmpty() {
        if name == startedFrom?.name || name == startedAgain?.fields.name { name = "" }
        entries = []
        startedFrom = nil
        startedAgain = nil
    }

    /// So the ones offered are up to date, and the one to start from is here. What's been filled in
    /// already stays.
    private func readRoutines() async {
        guard workout == nil else { return }
        await model.loadRoutines(again: wantedRoutine != nil)
        guard let wanted = wantedRoutine else { return }
        wantedRoutine = nil
        guard entries.isEmpty else { return }
        // Not from `routines`, which may not show what's just been read yet.
        let cached = try? context.fetch(FetchDescriptor<CachedRoutine>(predicate: CachedRoutine.visible))
        if let routine = cached?.first(where: { $0.isKnown(as: wanted) }) {
            start(from: routine)
        } else {
            error = "Its routine isn't on this phone, and couldn't be read. Add the exercises here, or try again online."
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        units = profiles.first?.unitSystem ?? .metric
        let timeZone = model.workoutTimeZone(profiles.first)
        let today = WorkoutRules.day(timeZone: timeZone)
        var shown = WorkoutFields(doneOn: today, activityID: activity?.remoteID)
        if let workout {
            shown = workout.fields
            original = shown
        } else if let date = activity?.startDate {
            shown.doneOn = min(WorkoutRules.day(of: date, timeZone: timeZone), today)
        }
        name = shown.name ?? ""
        note = shown.note ?? ""
        day = shown.doneOn.date() ?? .now
        latestDay = max(day, today.date() ?? .now)
        activityID = shown.activityID
        readChoices()
        entries = shown.entries.map { WorkoutEntryDraft($0, units: units) }
        guard workout == nil else { return }
        if let again { return start(again: again.fields) }
        let itsOwn = activity.flatMap { rotations.first?.rules.routine(for: $0.presetName ?? $0.displayName) }
        guard let wanted = routineID ?? itsOwn else { return }
        if let routine = routines.first(where: { $0.isKnown(as: wanted) }) { start(from: routine) } else { wantedRoutine = wanted }
    }

    private func save() async {
        guard !isSaving else { return }
        isSaving = true  // until it closes, or there's something to put right
        do {
            var fields = WorkoutFields(
                name: name.isEmpty ? nil : name, doneOn: DayKey(date: day), note: note.isEmpty ? nil : note,
                activityID: activityID
            )
            for entry in entries { fields.entries.append(try entry.typed(units: units)) }
            if fields.entries.isEmpty, original?.entries.isEmpty != true {
                throw WorkoutRules.Problem(message: "Add at least one exercise.")
            }
            if let workout, let original {
                try await model.updateWorkout(workout.localID, from: original, to: fields)
            } else {
                try await model.addWorkout(fields, localID: newID, fromRoutine: startedFrom?.id)
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
            isSaving = false
        }
    }
}

/// The past workout a form was filled in from.
private struct StartedAgain {
    var fields: WorkoutFields
    /// Its exercises that have been deleted since.
    var leftOut: [String]
}

/// What the last sets shown depend on.
private struct LastSetsAsked: Equatable {
    var exercises: Set<UUID>
    var day: DayKey
    var timesRead: Int
}

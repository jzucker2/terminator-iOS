import SwiftData
import SwiftUI
import TerminatorKit

/// Sets up the workout rotation as the server's web page does: a day for each workout (the
/// user's name presets, and anything already in the rotation), the ones paused for now, and
/// whether Home shows it. Saved here at once and sent through the outbox, so offline too.
struct RotationEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The rules as shown now (the server's, or a change still queued).
    let current: RotationRules
    /// Opened to pause workouts (from an injury's page): scrolled to the pause switches.
    var showsPaused = false
    @Query private var presetRows: [CachedNamePresets]

    /// Each workout's day (1 on), by ``NamePresets/key(_:)``; none: not in the rotation.
    @State private var dayOf: [String: Int] = [:]
    @State private var paused: Set<String> = []
    /// The routines picked here, by the same key; nil: none. The others follow `current`.
    @State private var routineEdits: [String: UUID?] = [:]
    @Query(filter: CachedRoutine.visible) private var routines: [CachedRoutine]
    @State private var showOnHome = true
    @State private var loaded = false
    @State private var error: String?
    @State private var confirmingClear = false

    private var routineOf: [String: UUID] { RotationRulesCheck.picked(current: current, edits: routineEdits) }

    private var choices: [RotationRulesCheck.Choice] {
        RotationRulesCheck.choices(presets: presetRows.first?.presets, rules: current)
    }

    /// The rules as they'd be saved, or why the server would refuse them.
    private var draft: Result<RotationRules, RotationRulesCheck.Problem> {
        do throws(RotationRulesCheck.Problem) {
            return .success(try RotationRulesCheck.rules(
                choices: choices, current: current, dayOf: { dayOf[$0] }, isPaused: { paused.contains($0) }, showOnHome: showOnHome,
                routines: RotationRulesCheck.routines(choices: choices, current: current, picked: routineOf)
            ))
        } catch {
            return .failure(error)
        }
    }

    private var canSave: Bool {
        guard case let .success(rules) = draft else { return false }
        return rules != current
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    daysSection
                    // Under the days, where it's caused.
                    if case let .failure(problem) = draft {
                        Section {
                            Text(problem.message).foregroundStyle(.red)
                                .accessibilityIdentifier("rotation.problem")
                        }
                    }
                    pausedSection
                    routinesSection
                    Section {
                        Toggle("Show on Home", isOn: $showOnHome)
                            .accessibilityIdentifier("rotation.showOnHome")
                    } footer: {
                        Text("Home shows what you did yesterday, what's on today and what's next tomorrow.")
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                    if current.isSetUp {
                        Section {
                            Button("Clear rotation", role: .destructive) { confirmingClear = true }
                                .accessibilityIdentifier("rotation.clear")
                        }
                    }
                }
                .navigationTitle("Workout rotation")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            if case let .success(rules) = draft { Task { await save(rules) } }
                        }
                        .disabled(!canSave)
                        .accessibilityIdentifier("rotation.save")
                    }
                }
                .confirmationDialog("Clear the rotation?", isPresented: $confirmingClear, titleVisibility: .visible) {
                    Button("Clear rotation", role: .destructive) { Task { await save(.none) } }
                } message: {
                    Text("Every workout loses its day. Your presets, their routines and your activities stay as they are.")
                }
                .onAppear(perform: load)
                .task { await model.loadRoutines() }
                // After the first pass has drawn the switches that `load` turned on.
                .task {
                    if showsPaused, let first = choices.first(where: { dayOf[$0.id] != nil }) {
                        proxy.scrollTo("pause.\(first.id)", anchor: .top)
                    }
                }
            }
        }
    }

    private var daysSection: some View {
        Section {
            ForEach(choices) { choice in
                Picker(selection: day(of: choice)) {
                    Text("None").tag(Int?.none)
                    ForEach(1...RotationRulesCheck.maxDays, id: \.self) { Text("Day \($0)").tag(Optional($0)) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(choice.name)
                        if let sport = choice.sport {
                            Text(SportType.displayName(sport)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("rotation.day.\(choice.name)")
            }
            if presetRows.isEmpty {
                Text("Your name presets show here after a sync.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Days")
        } footer: {
            Text(
                "Give each workout a day; after the last day comes the first. What's next follows what you did, "
                    + "not the calendar, so a missed day shifts the rotation. Two to \(RotationRulesCheck.maxDays) days, "
                    + "numbered in order."
            )
        }
    }

    @ViewBuilder private var pausedSection: some View {
        let inRotation = choices.filter { dayOf[$0.id] != nil }
        if !inRotation.isEmpty {
            Section {
                ForEach(inRotation) { choice in
                    Toggle(choice.name, isOn: isPaused(choice))
                        .accessibilityIdentifier("rotation.pause.\(choice.name)")
                        .id("pause.\(choice.id)")
                }
            } header: {
                Text("Paused")
            } footer: {
                Text(
                    "A paused workout keeps its day but isn't planned, for an injury or a break. "
                        + "A day with every workout paused is skipped."
                )
            }
        }
    }

    /// Only name presets can have one, in a day or not.
    @ViewBuilder private var routinesSection: some View {
        let presets = choices.filter { $0.sport != nil }
        if !presets.isEmpty, !routines.isEmpty || !routineOf.isEmpty {
            let offered = CachedRoutine.inOrder(routines)
            Section {
                ForEach(presets) { choice in
                    let picked = routineOf[choice.id]
                    Picker(choice.name, selection: routine(of: choice)) {
                        Text("None").tag(UUID?.none)
                        ForEach(offered) { routine in
                            // By the id it's tied by already, if it is.
                            Text(routine.fields.name)
                                .tag(Optional(picked.flatMap { routine.isKnown(as: $0) ? $0 : nil } ?? routine.linkID))
                        }
                        if let picked, !offered.contains(where: { $0.isKnown(as: picked) }) {
                            Text("Not on this phone").tag(Optional(picked))
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("rotation.routine.\(choice.name)")
                }
            } header: {
                Text("Routines")
            } footer: {
                Text(
                    "Home offers to start a workout from today's, and it's filled in when you log exercises for an activity "
                        + "with that name."
                )
            }
        }
    }

    private func routine(of choice: RotationRulesCheck.Choice) -> Binding<UUID?> {
        Binding { routineOf[choice.id] } set: { routineEdits.updateValue($0, forKey: choice.id) }
    }

    private func day(of choice: RotationRulesCheck.Choice) -> Binding<Int?> {
        Binding { dayOf[choice.id] } set: { dayOf[choice.id] = $0 }
    }

    private func isPaused(_ choice: RotationRulesCheck.Choice) -> Binding<Bool> {
        Binding { paused.contains(choice.id) } set: { on in
            if on { paused.insert(choice.id) } else { paused.remove(choice.id) }
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        for (index, day) in current.days.enumerated() {
            for name in day { dayOf[NamePresets.key(name)] = index + 1 }
        }
        paused = Set(current.paused.map(NamePresets.key))
        showOnHome = current.showOnHome
    }

    private func save(_ rules: RotationRules) async {
        do {
            try await model.setRotation(rules)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

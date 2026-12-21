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
    @State private var showOnHome = true
    @State private var loaded = false
    @State private var error: String?
    @State private var confirmingClear = false

    private var choices: [RotationRulesCheck.Choice] {
        RotationRulesCheck.choices(presets: presetRows.first?.presets, rules: current)
    }

    /// The rules as they'd be saved, or why the server would refuse them.
    private var draft: Result<RotationRules, RotationRulesCheck.Problem> {
        do throws(RotationRulesCheck.Problem) {
            return .success(try RotationRulesCheck.rules(
                choices: choices, current: current, dayOf: { dayOf[$0] }, isPaused: { paused.contains($0) }, showOnHome: showOnHome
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
                    Text("Every workout loses its day. Your presets and activities stay as they are.")
                }
                .onAppear(perform: load)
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

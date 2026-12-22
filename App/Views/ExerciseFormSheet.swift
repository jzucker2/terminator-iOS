import SwiftUI
import TerminatorKit

/// Adds an exercise or a pose, or changes one: the library's then becomes the user's version.
struct ExerciseFormSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let exercise: CachedExercise?

    @State private var kind = ExerciseWords.exercise
    @State private var fields = ExerciseFields(name: "")
    /// What it opened with: only what's changed from it is sent.
    @State private var original = ExerciseFields(name: "")
    // Typed a line each.
    @State private var altNames = ""
    @State private var cues = ""
    @State private var modifications = ""
    @State private var avoidIf = ""
    @State private var hold = ""
    @State private var loaded = false
    @State private var isSaving = false
    /// A new one's id, for as long as the form is open: saved twice, it's still one.
    @State private var newID = UUID()
    @State private var error: String?

    private var isPose: Bool { kind == ExerciseWords.pose }

    var body: some View {
        NavigationStack {
            Form {
                nameSection
                Section {
                    choice("Category", \.category, ExerciseWords.categories(of: kind))
                    choice("Level", \.level, ExerciseWords.levels)
                    choice("Equipment", \.equipment, ExerciseWords.equipment)
                    choice("Movement", \.mechanic, ExerciseWords.mechanics)
                    choice("Force", \.force, ExerciseWords.forces)
                    muscles("Works most", \.muscles)
                    muscles("Also works", \.secondaryMuscles)
                    TextField("Usually held, in seconds", text: $hold).keyboardType(.numberPad)
                }
                Section("How it's done") {
                    TextField("Your notes: how to do it, the seat's height…", text: text(\.description), axis: .vertical)
                        .lineLimit(3...12)
                        .accessibilityIdentifier("exercise.description")
                    if isPose {
                        TextField("Breath", text: text(\.breath))
                        TextField("Gaze: where to look", text: text(\.gaze))
                    }
                }
                Section {
                    lines("Cues", $cues)
                    lines("Easier ways", $modifications)
                    lines("When to avoid it", $avoidIf)
                    lines("Other names", $altNames)
                } footer: {
                    Text("One on each line. Only you see what you add or change.")
                }
                if let credit = exercise?.attribution {
                    Section { Text(ExerciseCredit.linked(credit)).font(.footnote).foregroundStyle(.secondary) }
                }
                if let error { Text(error).foregroundStyle(.red).accessibilityIdentifier("exercise.error") }
            }
            .navigationTitle(exercise == nil ? "Add an exercise" : "Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(ActivityName.tidy(fields.name).isEmpty || isSaving)
                        .accessibilityIdentifier("exercise.save")
                }
            }
            .onAppear(perform: load)
            .onChange(of: kind) {
                guard exercise == nil else { return }  // only loaded: a category this version doesn't know stays
                if let category = fields.category, !ExerciseWords.categories(of: kind).contains(category) { fields.category = nil }
            }
        }
    }

    private var nameSection: some View {
        Section {
            if exercise == nil {  // it can't be changed later
                Picker("Kind", selection: $kind) {
                    ForEach(ExerciseWords.kinds, id: \.self) { Text(ExerciseWords.kindLabel($0)).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            TextField("Name", text: $fields.name).accessibilityIdentifier("exercise.name")
            if isPose { TextField("Sanskrit name", text: text(\.sanskrit)) }
        }
    }

    private func text(_ path: WritableKeyPath<ExerciseFields, String?>) -> Binding<String> {
        Binding(get: { fields[keyPath: path] ?? "" }, set: { fields[keyPath: path] = $0.isEmpty ? nil : $0 })
    }

    private func choice(_ title: String, _ path: WritableKeyPath<ExerciseFields, String?>, _ values: [String]) -> some View {
        // One this version doesn't know is offered too, so the picker shows it rather than nothing.
        let all = values + [fields[keyPath: path]].compactMap(\.self).filter { !values.contains($0) }
        return Picker(title, selection: Binding(get: { fields[keyPath: path] }, set: { fields[keyPath: path] = $0 })) {
            Text("None").tag(String?.none)
            ForEach(all, id: \.self) { Text(ExerciseWords.label($0)).tag(Optional($0)) }
        }
    }

    private func muscles(_ title: String, _ path: WritableKeyPath<ExerciseFields, [String]>) -> some View {
        NavigationLink {
            List(ExerciseWords.muscles, id: \.self) { muscle in
                Toggle(ExerciseWords.label(muscle), isOn: Binding(
                    get: { fields[keyPath: path].contains(muscle) },
                    set: { on in
                        fields[keyPath: path].removeAll { $0 == muscle }
                        if on { fields[keyPath: path].append(muscle) }
                    }
                ))
            }
            .navigationTitle(title)
        } label: {
            let chosen = fields[keyPath: path].map(ExerciseWords.label).joined(separator: ", ")
            LabeledContent(title, value: chosen.isEmpty ? "None" : chosen)
        }
    }

    private func lines(_ title: String, _ typed: Binding<String>) -> some View {
        TextField(title, text: typed, axis: .vertical).lineLimit(1...10)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let exercise else { return }
        kind = exercise.kind
        fields = exercise.fields
        original = fields
        altNames = fields.altNames.joined(separator: "\n")
        cues = fields.cues.joined(separator: "\n")
        modifications = fields.modifications.joined(separator: "\n")
        avoidIf = fields.avoidIf.joined(separator: "\n")
        hold = fields.holdSeconds.map(String.init) ?? ""
    }

    private func save() async {
        guard !isSaving else { return }
        isSaving = true  // until it closes, or there's something to put right
        do {
            var edited = fields
            edited.altNames = ExerciseRules.lines(from: altNames)
            edited.cues = ExerciseRules.lines(from: cues)
            edited.modifications = ExerciseRules.lines(from: modifications)
            edited.avoidIf = ExerciseRules.lines(from: avoidIf)
            edited.holdSeconds = try ExerciseRules.hold(from: hold)
            if let exercise {
                try await model.updateExercise(exercise.localID, from: original, to: edited)
            } else {
                if !isPose { (edited.sanskrit, edited.breath, edited.gaze) = (nil, nil, nil) }  // typed before the kind changed
                try await model.addExercise(kind: kind, edited, localID: newID)
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
            isSaving = false
        }
    }
}

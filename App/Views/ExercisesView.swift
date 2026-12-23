import SwiftData
import SwiftUI
import TerminatorKit

/// The library of exercises and yoga poses with the user's own in it: searched and filtered on
/// the phone, so offline too once it has been read.
struct ExercisesView: View {
    @Environment(AppModel.self) private var model
    @Query(filter: CachedExercise.visible) private var exercises: [CachedExercise]
    @State private var filter = ExerciseFilter()
    @State private var search = ""
    @State private var adding = false
    @State private var isReading = false
    @State private var hasRead = false
    @State private var problem: String?

    var body: some View {
        let found = filter.results(in: exercises, search: search)
        List {
            if let problem, !exercises.isEmpty {
                Text("Showing what's saved on this phone. \(problem)").font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                ForEach(found) { exercise in
                    NavigationLink {
                        ExerciseDetailView(exercise: exercise)
                    } label: {
                        ExerciseRow(exercise: exercise)
                    }
                    .accessibilityIdentifier("exercises.row")
                }
            } header: {
                if !exercises.isEmpty { Text(found.count == 1 ? "1 found" : "\(found.count.formatted()) found") }
            } footer: {
                // The poses' licence asks for the credit wherever they show.
                if let credit = found.lazy.compactMap(\.attribution).first { Text(ExerciseCredit.linked(credit)) }
            }
        }
        .accessibilityIdentifier("exercises.list")
        .overlay { emptyState(found: found.count) }
        .navigationTitle("Exercises")
        .searchable(text: $search, prompt: "Name, or a pose's Sanskrit name")
        .toolbar {
            ExerciseFilterMenu(filter: $filter)
            Button("Add", systemImage: "plus") { adding = true }
                .accessibilityIdentifier("exercises.add")
        }
        .task { if !hasRead { await read(again: false) } }  // not again on coming back from one's page
        .refreshable { await read() }
        .sheet(isPresented: $adding) { ExerciseFormSheet(exercise: nil) }
    }

    @ViewBuilder private func emptyState(found: Int) -> some View {
        if exercises.isEmpty {
            if isReading {
                ProgressView("Getting the library…")
            } else if let problem {
                ContentUnavailableView {
                    Label("No exercises yet", systemImage: "dumbbell")
                } description: {
                    Text("The library is saved on this phone the first time you open it, which needs the server. \(problem)")
                } actions: {
                    Button("Try again") { Task { await read() } }
                }
            }
        } else if found == 0 {
            ContentUnavailableView {
                Label("Nothing matches", systemImage: "magnifyingglass")
            } description: {
                Text("Try another name, or fewer filters.")
            } actions: {
                if !filter.isEmpty { Button("Clear filters") { filter = ExerciseFilter() } }
            }
        }
    }

    /// `again`: also when the library is here already, which each sync keeps up to date.
    private func read(again: Bool = true) async {
        isReading = true
        defer { isReading = false }
        do {
            if again { try await model.refreshExercises() } else { try await model.readExerciseLibraryIfMissing() }
            hasRead = true
            problem = nil
        } catch is CancellationError {
            // Left the screen, or logged out.
        } catch {
            problem = error.localizedDescription
        }
    }
}

struct ExerciseRow: View {
    let exercise: CachedExercise

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(exercise.name)
                    NotSentIcon(state: exercise.syncState)
                    Spacer(minLength: 4)
                    ExerciseBadge(source: exercise.source)
                }
                let details = [exercise.category, exercise.equipment, exercise.level].compactMap(\.self).map(ExerciseWords.label)
                if !details.isEmpty {
                    Text(details.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
            }
        } icon: {
            ServerIconImage(ExerciseWords.icon(of: exercise.kind))
        }
        .accessibilityElement(children: .combine)
    }
}

/// "Yours" or "Changed", as the web app says it; nothing for the library's as it came.
struct ExerciseBadge: View {
    let source: String

    var body: some View {
        if source == ExerciseWords.own || source == ExerciseWords.customized {
            Text(source == ExerciseWords.own ? "Yours" : "Changed")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .foregroundStyle(.tint)
                .background(.tint.opacity(0.15), in: .capsule)
        }
    }
}

/// Kind, muscle, equipment, category and level, and only the user's own.
struct ExerciseFilterMenu: View {
    @Binding var filter: ExerciseFilter

    private var categories: [String] {
        filter.kind.map(ExerciseWords.categories) ?? ExerciseWords.kinds.flatMap(ExerciseWords.categories)
    }

    var body: some View {
        Menu {
            picker("Kind", $filter.kind, ExerciseWords.kinds, label: ExerciseWords.kindLabel)
            picker("Muscle", $filter.muscle, ExerciseWords.muscles)
            picker("Equipment", $filter.equipment, ExerciseWords.equipment)
            picker("Category", $filter.category, categories)
            picker("Level", $filter.level, ExerciseWords.levels)
            Toggle("Only yours", isOn: $filter.onlyMine)
            if !filter.isEmpty {
                Button("Show everything", systemImage: "line.3.horizontal.decrease.circle") { filter = ExerciseFilter() }
            }
        } label: {
            Label("Filter", systemImage: filter.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityIdentifier("exercises.filter")
    }

    private func picker(
        _ title: String, _ selection: Binding<String?>, _ values: [String], label: @escaping (String) -> String = ExerciseWords.label
    ) -> some View {
        Picker(title, selection: selection) {
            Text("Any").tag(String?.none)
            ForEach(values, id: \.self) { Text(label($0)).tag(Optional($0)) }
        }
        .pickerStyle(.menu)
    }
}

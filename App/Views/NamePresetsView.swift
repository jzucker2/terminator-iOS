import SwiftData
import SwiftUI
import TerminatorKit

/// Settings › Name presets: the quick names the Rename sheet offers, by sport type. Each change
/// shows at once from the cache and waits in the outbox, like the other preferences, so offline
/// too; going back to the defaults needs the network, since only the server knows them.
struct NamePresetsView: View {
    @Environment(AppModel.self) private var model
    @Query private var rows: [CachedNamePresets]
    @Query(filter: #Predicate<PendingOperation> { $0.entityKey.starts(with: "namePresets:") })
    private var queued: [PendingOperation]
    @State private var saving = false
    @State private var error: String?
    @State private var addingSport = false
    @State private var confirmingReset = false

    private var presets: NamePresets? { rows.first?.presets }

    var body: some View {
        List {
            if let presets {
                Section {
                    ForEach(presets.sports, id: \.self) { sport in
                        // A link with its screen, as elsewhere: Settings is pushed by
                        // `navigationDestination(isPresented:)`, and a `value:` link in a screen
                        // pushed that way doesn't push.
                        NavigationLink {
                            SportPresetsView(sport: sport)
                        } label: {
                            LabeledContent {
                                Text("\(presets.forSport(sport).count)")
                            } label: {
                                Label {
                                    Text(SportType.displayName(sport))
                                } icon: {
                                    ServerIconImage(ServerIcon.forSport(sport), size: 20)
                                }
                            }
                        }
                        .accessibilityIdentifier("presets.sport.\(sport)")
                    }
                    .onDelete { offsets in
                        let sports = offsets.map { presets.sports[$0] }
                        change { for sport in sports { try await model.removeNamePresets(sport: sport) } }
                    }
                    Button("Add a sport…") { addingSport = true }
                        .disabled(presets.sports.count >= NamePresets.maxSports)
                        .accessibilityIdentifier("presets.addSport")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(presets.sports.isEmpty
                            ? "No presets: renaming takes a name typed in."
                            : "Renaming an activity offers its sport's names. Swipe to remove a sport's.")
                        if !queued.isEmpty { PresetsNotSentYet() }
                    }
                }
                Section {
                    Button("Reset to the defaults", role: .destructive) { confirmingReset = true }
                        .disabled(presets.defaults || model.isOffline || !queued.isEmpty)
                        .accessibilityIdentifier("presets.reset")
                } footer: {
                    if presets.defaults {
                        Text("These are the defaults.")
                    } else if model.isOffline {
                        Text("Going back to the defaults needs the network: only the server knows them.")
                    } else if !queued.isEmpty {
                        Text("Going back to the defaults waits until your changes are sent.")
                    }
                }
            } else {
                Text("Your name presets show after a sync.").foregroundStyle(.secondary)
            }
            if let error {
                Section { Text(error).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Name presets")
        .toolbar { if presets?.sports.isEmpty == false { EditButton() } }
        .disabled(saving)
        .sheet(isPresented: $addingSport) {
            SportPickerSheet(taken: Set(presets?.sports ?? [])) { sport, name in
                try await model.setNamePresets(sport: sport, names: [name])
            }
        }
        .alert("Reset name presets?", isPresented: $confirmingReset) {
            Button("Cancel", role: .cancel) {}
            Button("Reset", role: .destructive) { change { try await model.resetNamePresets() } }
                .accessibilityIdentifier("presets.reset.confirm")
        } message: {
            Text("Every sport's names go back to the server's defaults.")
        }
    }

    private func change(_ send: @escaping () async throws -> Void) {
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do { try await send() } catch { self.error = error.localizedDescription }
        }
    }
}

/// One sport type's names: add, rename, delete and reorder them. The whole list is sent with
/// each change, as the server takes it.
struct SportPresetsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let sport: String
    @State private var saving = false
    @State private var error: String?
    /// The name being renamed (nil: adding one) while the name alert shows.
    @State private var editing: String?
    @State private var showingNameAlert = false
    @State private var draft = ""
    @State private var confirmingRemove = false
    /// Said after a rename that left a routine tied to nothing.
    @State private var routineNote: String?
    @Query private var rotations: [CachedRotation]
    @Query private var rows: [CachedNamePresets]
    @Query(filter: #Predicate<PendingOperation> { $0.entityKey.starts(with: "namePresets:") })
    private var queued: [PendingOperation]

    private var names: [String] { rows.first?.presets.forSport(sport) ?? [] }
    /// Whether this sport's change waits to be sent.
    private var waits: Bool { queued.contains { $0.entityKey == "namePresets:" + sport } }

    var body: some View {
        List {
            Section {
                ForEach(names, id: \.self) { name in
                    Button(name) { startEditing(name) }
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("presets.name.\(name)")
                }
                .onMove { from, to in
                    var moved = names
                    moved.move(fromOffsets: from, toOffset: to)
                    send(moved)
                }
                .onDelete { offsets in
                    var kept = names
                    kept.remove(atOffsets: offsets)
                    send(kept)
                }
                Button("Add a name…") { startEditing(nil) }
                    .disabled(names.count >= NamePresets.maxNamesPerSport)
                    .accessibilityIdentifier("presets.addName")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(names.count >= NamePresets.maxNamesPerSport
                        ? "That's the most a sport can have (\(NamePresets.maxNamesPerSport))."
                        : "Tap a name to rename it. A sport can have up to \(NamePresets.maxNamesPerSport).")
                    if waits { PresetsNotSentYet() }
                }
            }
            if !names.isEmpty {
                Section {
                    Button("Remove \(SportType.displayName(sport))'s names", role: .destructive) { confirmingRemove = true }
                        .accessibilityIdentifier("presets.removeSport")
                }
            }
            if let routineNote {
                Section { Label(routineNote, systemImage: "list.bullet.clipboard").font(.footnote) }
                    .accessibilityIdentifier("presets.routineNote")
            }
            if let error {
                Section { Text(error).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(SportType.displayName(sport))
        .toolbar { if !names.isEmpty { EditButton() } }
        .disabled(saving)
        .alert(editing == nil ? "Add a name" : "Rename", isPresented: $showingNameAlert) {
            TextField("Name", text: $draft)
            Button("Cancel", role: .cancel) {}
            Button(editing == nil ? "Add" : "Save") { finishEditing() }
        }
        .alert("Remove \(SportType.displayName(sport))'s names?", isPresented: $confirmingRemove) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                send(onDone: { dismiss() }, { try await model.removeNamePresets(sport: sport) })
            }
        } message: {
            Text("Renaming its activities then takes a name typed in.")
        }
    }

    private func startEditing(_ name: String?) {
        editing = name
        draft = name ?? ""
        showingNameAlert = true
    }

    /// Adds or renames, checking what the server would refuse or drop first.
    private func finishEditing() {
        let name = ActivityName.tidy(draft)
        guard !name.isEmpty, name != editing else { return }
        guard name.count <= NamePresets.maxNameLength else {
            error = "Names can be at most \(NamePresets.maxNameLength) characters."
            return
        }
        routineNote = nil
        guard !names.contains(name) else {
            error = "“\(name)” is already one of them."
            return
        }
        var changed = names
        if let editing, let index = changed.firstIndex(of: editing) {
            changed[index] = name
            var all = rows.first?.presets.presets ?? [:]
            all[sport] = changed
            if rotations.first?.rules.losesRoutine(of: editing, presets: all.values.flatMap(\.self)) == true {
                routineNote = "“\(editing)” had a routine. Pick it again for “\(name)” in your workout rotation, on Profile."
            }
        } else {
            changed.append(name)
        }
        send(changed)
    }

    private func send(_ names: [String]) {
        send { try await model.setNamePresets(sport: sport, names: names) }
    }

    private func send(onDone: @escaping () -> Void = {}, _ change: @escaping () async throws -> Void) {
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                try await change()
                onDone()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Says a change to the presets waits in the outbox, as the other preferences' label does.
private struct PresetsNotSentYet: View {
    var body: some View {
        Label("Changed here; not sent to the server yet.", systemImage: "icloud.and.arrow.up")
            .font(.footnote)
            .accessibilityIdentifier("presets.notSentYet")
    }
}

/// Picks a sport type to add names for (the common ones first, then the rest, without those
/// that have names already) and asks for its first name: a sport is in the presets once it has
/// one. Sent from here, so the sheet stays open with the reason if it's refused.
private struct SportPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let taken: Set<String>
    let add: (_ sport: String, _ name: String) async throws -> Void
    @State private var sport: String?
    @State private var askingName = false
    @State private var draft = ""
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let error {
                    Section { Text(error).foregroundStyle(.secondary) }
                }
                section("Common", SportType.common)
                section("All", SportType.all.filter { !SportType.common.contains($0) })
            }
            .navigationTitle("Add a sport")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .disabled(saving)
            .alert("A name for \(SportType.displayName(sport))", isPresented: $askingName) {
                TextField("Name", text: $draft)
                Button("Cancel", role: .cancel) {}
                Button("Add") { save() }
            } message: {
                Text("Renaming one of its activities will offer it.")
            }
        }
    }

    private func section(_ title: String, _ sports: [String]) -> some View {
        Section(title) {
            ForEach(sports.filter { !taken.contains($0) }, id: \.self) { sport in
                Button {
                    self.sport = sport
                    draft = ""
                    askingName = true
                } label: {
                    Label {
                        Text(SportType.displayName(sport)).foregroundStyle(.primary)
                    } icon: {
                        ServerIconImage(ServerIcon.forSport(sport), size: 20)
                    }
                }
                .accessibilityIdentifier("presets.pick.\(sport)")
            }
        }
    }

    private func save() {
        let name = ActivityName.tidy(draft)
        guard let sport, !name.isEmpty else { return }
        guard name.count <= NamePresets.maxNameLength else {
            error = "Names can be at most \(NamePresets.maxNameLength) characters."
            return
        }
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                try await add(sport, name)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

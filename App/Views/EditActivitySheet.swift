import SwiftUI
import TerminatorKit

/// Changes an activity's sport type, gear, description, commute and trainer on Strava. Saved
/// at once here and sent through the outbox; only what was changed is sent.
struct EditActivitySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let activity: CachedActivity

    @State private var sport = ""
    @State private var gearID: String?
    @State private var text = ""
    @State private var commute = false
    @State private var trainer = false
    @State private var loaded = false
    /// `nil` while loading; the gear list needs the server.
    @State private var gear: [GearDTO]?
    @State private var gearError = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Picker("Sport", selection: $sport) {
                    if sport.isEmpty {
                        Text("Not set").tag("")
                    }
                    Section {
                        ForEach(sportChoices.common, id: \.self) { Text(SportType.displayName($0)).tag($0) }
                    }
                    Section {
                        ForEach(sportChoices.rest, id: \.self) { Text(SportType.displayName($0)).tag($0) }
                    }
                }
                .pickerStyle(.navigationLink)
                .accessibilityIdentifier("edit.sport")

                gearSection

                Section {
                    TextField("Description", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityIdentifier("edit.description")
                } footer: {
                    if activity.activityDescription == nil {
                        Text("The server hasn't fetched this activity's description from Strava. "
                            + "Saving one replaces whatever Strava has.")
                    }
                }

                Section {
                    Toggle("Commute", isOn: $commute)
                        .accessibilityIdentifier("edit.commute")
                    Toggle("Indoor (on a trainer)", isOn: $trainer)
                        .accessibilityIdentifier("edit.trainer")
                } footer: {
                    Text("Changes are made on Strava, which needs write permission for Strava on the server. "
                        + "Offline, they're sent when you're back online.")
                }

                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .navigationTitle("Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task { await save() }
                    }
                    .disabled(edit.isEmpty)
                    .accessibilityIdentifier("edit.save")
                }
            }
            .onAppear(perform: load)
            .task { await loadGear() }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private var gearSection: some View {
        Section {
            if let gear {
                Picker("Gear", selection: $gearID) {
                    Text("None").tag(String?.none)
                    ForEach(gearChoices(gear), id: \.id) { item in
                        Text(item.name).tag(Optional(item.id))
                    }
                }
                .accessibilityIdentifier("edit.gear")
            } else if gearError {
                Text("Connect to the server to choose gear.")
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        } footer: {
            if activity.gearID != nil, gearID == nil {
                Text("Removing gear works only while \"Allow removing gear\" is on in the server's Settings.")
            }
        }
    }

    /// The common sports first, then the rest; the activity's own one even if it's not known here.
    private var sportChoices: (common: [String], rest: [String]) {
        var rest = SportType.all.filter { !SportType.common.contains($0) }
        if let current = activity.sportType, !SportType.all.contains(current) {
            rest.insert(current, at: 0)
        }
        return (SportType.common, rest)
    }

    /// Active gear, plus the activity's own even if it's retired (or not in the list at all).
    private func gearChoices(_ gear: [GearDTO]) -> [(id: String, name: String)] {
        var choices = gear.filter { $0.active || $0.id == activity.gearID }.map { (id: $0.id, name: $0.displayName) }
        if let current = activity.gearID, !choices.contains(where: { $0.id == current }) {
            choices.insert((id: current, name: current), at: 0)
        }
        return choices
    }

    /// What changed from the activity as it was shown.
    private var edit: ActivityEdit {
        var edit = ActivityEdit()
        guard loaded else { return edit }
        if !sport.isEmpty, sport != activity.sportType { edit.sportType = sport }
        if gearID != activity.gearID {
            if let gearID {
                edit.gearID = gearID
            } else {
                edit.removeGear = true
            }
        }
        if text != (activity.activityDescription ?? "") { edit.description = text }
        if commute != (activity.commute ?? false) { edit.commute = commute }
        if trainer != (activity.trainer ?? false) { edit.trainer = trainer }
        return edit
    }

    private func load() {
        guard !loaded else { return }
        sport = activity.sportType ?? ""
        gearID = activity.gearID
        text = activity.activityDescription ?? ""
        commute = activity.commute ?? false
        trainer = activity.trainer ?? false
        loaded = true
    }

    private func loadGear() async {
        do {
            gear = try await model.gear()
        } catch {
            gearError = true
        }
    }

    private func save() async {
        do {
            try await model.edit(activity: activity.remoteID, edit)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

import SwiftData
import SwiftUI
import TerminatorKit

/// An activity's context menu in the list: what's done most, without opening it. Rename and Edit
/// open their sheets; a name preset and gear are one tap each, queued in the outbox like the
/// sheets' changes (so offline too); sending its notifications again needs the network.
struct ActivityQuickMenu: View {
    @Environment(AppModel.self) private var model
    let activity: CachedActivity
    /// The cached gear, so gear can be picked offline too.
    let gear: [CachedGear]
    /// The cached name presets (nil before the first pull), offered offline too.
    let presets: NamePresets?
    let onRename: () -> Void
    let onEdit: () -> Void
    /// What a quick action has to say: a refusal, or how sending the notifications went.
    let onMessage: (String) -> Void

    var body: some View {
        Button("Rename", systemImage: "pencil", action: onRename)
        Button("Edit", systemImage: "slider.horizontal.3", action: onEdit)
        let presets = presets?.forSport(activity.sportType) ?? []
        if !presets.isEmpty {
            Menu("Name it", systemImage: "text.badge.checkmark") {
                ForEach(presets, id: \.self) { preset in
                    Button {
                        rename(to: preset)
                    } label: {
                        if NamePresets.key(preset) == NamePresets.key(activity.displayName) {
                            Label(preset, systemImage: "checkmark")
                        } else {
                            Text(preset)
                        }
                    }
                }
            }
        }
        let choices = Self.gearChoices(gear, for: activity)
        if !choices.isEmpty {
            let bike = SportType.gearKind(activity.sportType) == "bike"
            Menu(bike ? "Bikes" : "Shoes", systemImage: bike ? "bicycle" : "shoeprints.fill") {
                ForEach(choices, id: \.gearID) { item in
                    Button {
                        setGear(item.gearID)
                    } label: {
                        if item.gearID == activity.gearID {
                            Label(item.displayName, systemImage: "checkmark")
                        } else {
                            Text(item.displayName)
                        }
                    }
                }
            }
        }
        if SampleKind.forSport(activity.sportType) != nil {
            Button("Send its notifications again", systemImage: "bell.badge") { notifyAgain() }
                .disabled(model.notifyAgain[activity.remoteID]?.sending == true)
        }
        Link(destination: StravaLink.activity(activity.stravaID)) {
            Label("View on Strava", systemImage: "arrow.up.right.square")
        }
    }

    /// The gear of the kind the sport is done in (`SportType.gearKind`), so a workout or yoga gets
    /// no gear item; in use, or the activity's own even if it's retired; in the edit sheet's order.
    /// The edit sheet still offers everything.
    static func gearChoices(_ gear: [CachedGear], for activity: CachedActivity) -> [CachedGear] {
        guard let kind = SportType.gearKind(activity.sportType) else { return [] }
        let usable = gear.filter { $0.kind == kind && ($0.active || $0.gearID == activity.gearID) }
        return EditGearOrder.sorted(usable, sportType: activity.sportType)
    }

    private func rename(to preset: String) {
        guard NamePresets.key(preset) != NamePresets.key(activity.displayName) else { return }
        let id = activity.remoteID
        Task {
            // On Strava too, as the Rename sheet does unless it's turned off there.
            do { try await model.rename(activity: id, to: preset, onStrava: true, preset: true) } catch {
                onMessage(error.localizedDescription)
            }
        }
    }

    private func setGear(_ gearID: String) {
        guard gearID != activity.gearID else { return }
        let id = activity.remoteID
        var edit = ActivityEdit()
        edit.gearID = gearID
        Task {
            do { try await model.edit(activity: id, edit) } catch { onMessage(error.localizedDescription) }
        }
    }

    private func notifyAgain() {
        let id = activity.remoteID
        Task {
            await model.sendNotificationsAgain(id)
            if let message = model.notifyAgain[id]?.message { onMessage(message) }
        }
    }
}

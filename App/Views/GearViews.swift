import SwiftData
import SwiftUI
import TerminatorKit

struct GearRow: View {
    let gear: CachedGear
    let units: UnitSystem
    @ScaledMetric private var iconSize = 26.0

    var body: some View {
        HStack(spacing: 12) {
            Image(ServerIcon.forGear(kind: gear.kind))
                .resizable()
                .scaledToFit()
                .frame(width: iconSize, height: iconSize)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(gear.displayName)
                    NotSentIcon(state: gear.syncState)
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                // A line of its own, so it doesn't wrap mid-phrase beside a Default tag.
                if let last = gear.lastUsedAt {
                    Text(DisplayFormat.lastUsed(last))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let kind = gear.defaultKind {
                // Whose default, as the web app tags it: Strava's replaced by the user's own is
                // shown plainly, since it isn't the default here.
                Text(kind.tag)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(kind == .stravaReplaced ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.tint.opacity(0.15)), in: .capsule)
                    .accessibilityIdentifier("gear.defaultTag")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        var parts = [GearWords.kind(gear.kind)]
        if let meters = gear.distanceMeters {
            parts.append(DisplayFormat.distance(meters: meters, system: units))
        }
        return parts.joined(separator: " · ")
    }
}

enum GearWords {
    static func kind(_ kind: String) -> String {
        switch kind {
        case "shoe": "Shoes"
        case "bike": "Bike"
        default: "Gear"
        }
    }

    /// Under Gear's Shoes: why an old pair turns up on new runs (the server's push notification
    /// docs). The server counts Strava's default and the user's own alike as no shoes
    /// (`push.default_gear`), so only Strava can stop it.
    static let shoesFooter = "Strava puts its default shoes on every new run by itself, so a run with them, or with "
        + "your own default, still asks which you wore. If an old pair keeps turning up, change the default "
        + "on Strava, or retire the pair there."

    /// Under a pair's settings.
    static func settingsFooter(kind: String) -> String {
        var text = "Kept on your server, for it and this app: Strava's own default doesn't change. Gear not in use "
            + "isn't offered when editing an activity. Shoes for runs that are in use are a new run's notification buttons."
        if kind == "shoe" {
            text += " A run with the default shoes, Strava's or yours, still asks which you wore."
        }
        return text
    }

    /// "your default shoes".
    static func defaultName(_ kind: String) -> String {
        switch kind {
        case "shoe": "default shoes"
        case "bike": "default bike"
        default: "default gear"
        }
    }
}

/// One bike or pair of shoes: what it's done, and the user's settings for it (kept on the
/// server; changed here at once, and sent through the outbox).
struct GearDetailView: View {
    @Environment(AppModel.self) private var model
    @Query private var profiles: [CachedProfile]
    let gear: CachedGear
    @State private var message: String?
    @State private var refreshing = false

    private var units: UnitSystem { profiles.first?.unitSystem ?? .metric }

    var body: some View {
        if gear.isDeleted || gear.modelContext == nil {
            ContentUnavailableView("This gear is gone", systemImage: "shoe")
        } else {
            details
        }
    }

    private var details: some View {
        List {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(gear.displayName).font(.title2.bold())
                        if let made = gear.madeBy { Text(made).foregroundStyle(.secondary) }
                    }
                } icon: {
                    ServerIconImage(ServerIcon.forGear(kind: gear.kind), size: 32, relativeTo: .title2)
                }
                if let text = gear.gearDescription, !text.isEmpty { Text(text) }
                if gear.deletedInStrava {
                    Text("Strava no longer has it: these are its last details.").foregroundStyle(.secondary)
                }
            }
            Section("Usage") {
                if let meters = gear.distanceMeters {
                    LabeledContent("Distance on Strava", value: DisplayFormat.distance(meters: meters, system: units))
                }
                LabeledContent("Activities here", value: gear.activityCount.formatted())
                if gear.activityDistanceMeters > 0 {
                    LabeledContent("Their distance", value: DisplayFormat.distance(meters: gear.activityDistanceMeters, system: units))
                }
                if let first = gear.firstUsedAt { LabeledContent("First used", value: first.formatted(date: .abbreviated, time: .omitted)) }
                if let last = gear.lastUsedAt {
                    LabeledContent("Last used", value: DisplayFormat.day(last, format: .dateTime.year().month(.abbreviated).day()))
                }
            }
            settings
            Section {
                Button {
                    Task { await refresh() }
                } label: {
                    HStack {
                        Text("Refresh from Strava")
                        if refreshing { Spacer(); ProgressView() }
                    }
                }
                .disabled(refreshing)
                if let message { Text(message).foregroundStyle(.secondary) }
                OpenOnServerLink(page: .gear(gear.gearID))
            }
        }
        .navigationTitle(gear.displayName)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var settings: some View {
        Section {
            if gear.isDefault {
                Label(
                    gear.localDefault ? "Your \(GearWords.defaultName(gear.kind))" : "Strava's \(GearWords.defaultName(gear.kind))",
                    systemImage: "checkmark.circle.fill"
                )
                .accessibilityIdentifier("gear.isDefault")
                if gear.localDefault {
                    Button("Use Strava's default instead") { change(.localDefault(false)) }
                }
            } else {
                if gear.defaultKind == .stravaReplaced {
                    Label("Strava's \(GearWords.defaultName(gear.kind)), replaced here by yours", systemImage: "circle.dashed")
                        .foregroundStyle(.secondary)
                }
                Button("Make it your \(GearWords.defaultName(gear.kind))") { change(.localDefault(true)) }
                    .accessibilityIdentifier("gear.makeDefault")
            }
            Toggle("In use", isOn: Binding(get: { gear.active }, set: { change(.active($0)) }))
                .accessibilityIdentifier("gear.active")
            Toggle("For runs", isOn: Binding(get: { gear.running }, set: { change(.running($0)) }))
                .accessibilityIdentifier("gear.running")
            if gear.syncState != .synced {
                Label("Changed here; not sent to the server yet.", systemImage: "icloud.and.arrow.up")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Settings")
        } footer: {
            Text(GearWords.settingsFooter(kind: gear.kind))
        }
    }

    private func change(_ change: GearChange) {
        Task {
            do { try await model.changeGear(gear.gearID, change) } catch { message = error.localizedDescription }
        }
    }

    private func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            try await model.refreshGear(gear.gearID)
            message = "Asked Strava for it again: the new details arrive with a sync."
        } catch {
            message = error.localizedDescription
        }
    }
}

/// All the user's gear, opened from Profile: shoes, then bikes, then the rest, each kind's
/// default first; then what's not in use, closed until opened, so a long history doesn't take
/// the screen.
struct GearListView: View {
    @Environment(AppModel.self) private var model
    @Query private var gear: [CachedGear]
    @Query private var pending: [PendingOperation]
    /// Whether "Not in use" is open, kept between launches: someone who opens it to look back
    /// at old shoes likely wants it open the next time too.
    @AppStorage("gear.notInUseOpen") private var notInUseOpen = false
    let units: UnitSystem

    var body: some View {
        let inUse = GearOrder.sorted(gear.filter(\.active))
        List {
            section("Shoes", inUse.filter { $0.kind == "shoe" }, footer: GearWords.shoesFooter)
            section("Bikes", inUse.filter { $0.kind == "bike" })
            section("Other", inUse.filter { $0.kind != "shoe" && $0.kind != "bike" })
            notInUse(GearOrder.sorted(gear.filter { !$0.active }))
        }
        .accessibilityIdentifier("gear.list")
        .overlay {
            if gear.isEmpty {
                ContentUnavailableView(
                    "No gear yet", systemImage: "shoe",
                    description: Text("Your shoes and bikes from Strava appear here after a sync.")
                )
            }
        }
        .navigationTitle("Gear")
        .refreshable { await model.refresh(everything: true) }
        .safeAreaInset(edge: .bottom) { SyncStatusBanner(pending: pending) }
    }

    @ViewBuilder private func section(_ title: String, _ items: [CachedGear], footer: String? = nil) -> some View {
        if !items.isEmpty {
            Section {
                rows(items)
            } header: {
                Text(title)
            } footer: {
                if let footer { Text(footer).accessibilityIdentifier("gear.shoesFooter") }
            }
        }
    }

    /// Retired gear, in a row that opens to show it, with how many there are.
    @ViewBuilder private func notInUse(_ items: [CachedGear]) -> some View {
        if !items.isEmpty {
            Section {
                DisclosureGroup(isExpanded: $notInUseOpen) {
                    rows(items)
                } label: {
                    LabeledContent("Not in use", value: items.count.formatted())
                        .accessibilityIdentifier("gear.notInUse")
                }
            }
        }
    }

    private func rows(_ items: [CachedGear]) -> some View {
        ForEach(items) { item in
            NavigationLink {
                GearDetailView(gear: item)
            } label: {
                GearRow(gear: item, units: units)
            }
            .accessibilityIdentifier("gear.row")
        }
    }
}

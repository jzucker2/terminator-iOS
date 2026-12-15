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
            }
            Spacer()
            if gear.isDefault {
                Text("Default")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.tint.opacity(0.15), in: .capsule)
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
                    Image(ServerIcon.forGear(kind: gear.kind)).resizable().scaledToFit().foregroundStyle(.tint)
                        .accessibilityHidden(true)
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
            }
        }
        .navigationTitle(gear.displayName)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var settings: some View {
        Section {
            if gear.isDefault {
                Label("Your \(GearWords.defaultName(gear.kind))", systemImage: "checkmark.circle.fill")
                    .accessibilityIdentifier("gear.isDefault")
                if gear.localDefault {
                    Button("Use Strava's default instead") { change(.localDefault(false)) }
                }
            } else {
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
            Text("Kept on your server, for it and this app: Strava's own default doesn't change. Gear not in use "
                + "isn't offered when editing an activity. Shoes for runs that are in use are a new run's notification buttons.")
        }
    }

    private func change(_ change: GearChange) {
        Task {
            do { try await model.changeGear(gear.gearID, change) } catch { message = error.localizedDescription }
        }
    }

    private func refresh() async {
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
/// default first; then what's not in use.
struct GearListView: View {
    @Environment(AppModel.self) private var model
    @Query private var gear: [CachedGear]
    @Query private var pending: [PendingOperation]
    let units: UnitSystem

    var body: some View {
        let inUse = GearOrder.sorted(gear.filter(\.active))
        List {
            section("Shoes", inUse.filter { $0.kind == "shoe" })
            section("Bikes", inUse.filter { $0.kind == "bike" })
            section("Other", inUse.filter { $0.kind != "shoe" && $0.kind != "bike" })
            section("Not in use", GearOrder.sorted(gear.filter { !$0.active }))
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
        .refreshable { await model.refresh() }
        .safeAreaInset(edge: .bottom) { SyncStatusBanner(pendingCount: pending.count) }
    }

    @ViewBuilder private func section(_ title: String, _ items: [CachedGear]) -> some View {
        if !items.isEmpty {
            Section(title) {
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
    }
}

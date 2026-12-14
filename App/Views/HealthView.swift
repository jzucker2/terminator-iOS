import SwiftData
import SwiftUI
import TerminatorKit

struct HealthView: View {
    @Environment(AppModel.self) private var model
    @Query(filter: CachedMeasurement.visible, sort: \CachedMeasurement.measuredAt, order: .reverse)
    private var measurements: [CachedMeasurement]
    @Query(filter: CachedDay.visible, sort: \CachedDay.date, order: .reverse)
    private var days: [CachedDay]
    @Query private var profiles: [CachedProfile]
    @Query private var pending: [PendingOperation]
    @State private var adding = false
    @State private var error: String?

    private var profile: CachedProfile? { profiles.first }
    private var units: UnitSystem { profile?.unitSystem ?? .metric }

    private var kindsWithData: [HealthMeasurementKind] {
        HealthMeasurementKind.allCases.filter { kind in measurements.contains { $0.kind == kind.rawValue } }
    }

    var body: some View {
        NavigationStack {
            List {
                if let health = model.health, !health.isConnected {
                    Section {
                        Button("Connect Apple Health", systemImage: "heart.circle") {
                            Task {
                                do { try await model.connectHealth() } catch { self.error = error.localizedDescription }
                            }
                        }
                    } footer: {
                        Text("Sends your weight, body measurements and daily steps to your server, "
                            + "in the background as Health gets them.")
                    }
                }

                if let error {
                    Text(error).foregroundStyle(.red)
                }

                if !days.isEmpty {
                    Section("Daily totals") {
                        ForEach(days.prefix(14)) { day in
                            DayRow(day: day, units: units, goal: profile?.dailyStepGoal)
                        }
                        .onDelete { offsets in
                            let keys = offsets.compactMap { DayKey(rawValue: Array(days.prefix(14))[$0].dayKey) }
                            Task { for key in keys { try? await model.deleteDay(key) } }
                        }
                    }
                }

                ForEach(kindsWithData) { kind in
                    Section(kind.label) {
                        let rows = measurements.filter { $0.kind == kind.rawValue }
                        ForEach(rows.prefix(10)) { measurement in
                            MeasurementRow(measurement: measurement, kind: kind, units: units)
                        }
                        .onDelete { offsets in
                            let ids = offsets.map { Array(rows.prefix(10))[$0].localID }
                            Task { for id in ids { try? await model.deleteMeasurement(localID: id) } }
                        }
                    }
                }
            }
            .accessibilityIdentifier("health.list")
            .overlay {
                if measurements.isEmpty && days.isEmpty {
                    ContentUnavailableView(
                        "No health data yet", systemImage: "heart.text.square",
                        description: Text("Connect Apple Health, or add a measurement by hand.")
                    )
                }
            }
            .refreshable {
                if model.health?.isConnected == true {
                    await model.uploadHealth()
                } else {
                    await model.refresh()
                }
            }
            .navigationTitle("Health")
            .toolbar {
                Button("Add measurement", systemImage: "plus") { adding = true }
                    .accessibilityIdentifier("health.add")
            }
            .sheet(isPresented: $adding) {
                AddMeasurementSheet(units: units)
            }
            .safeAreaInset(edge: .bottom) { SyncStatusBanner(pendingCount: pending.count) }
        }
    }
}

struct DayRow: View {
    let day: CachedDay
    let units: UnitSystem
    let goal: Int?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(day.date.formatted(.dateTime.weekday(.wide).month().day()))
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let steps = day.steps {
                HStack(spacing: 4) {
                    if let goal, goal > 0, steps >= goal {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                            .accessibilityLabel("Met your step goal")
                    }
                    Text("\(steps.formatted()) steps")
                        .monospacedDigit()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var details: String {
        var parts: [String] = []
        if let meters = day.distanceMeters {
            parts.append(DisplayFormat.distance(meters: meters, system: units))
        }
        if let running = day.runningSteps, running > 0 {
            parts.append("\(running.formatted()) running")
        }
        if let kcal = day.activeEnergyKcal {
            parts.append("\(Int(kcal)) kcal")
        }
        return parts.joined(separator: " · ")
    }
}

struct MeasurementRow: View {
    let measurement: CachedMeasurement
    let kind: HealthMeasurementKind
    let units: UnitSystem

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.formatted(storedValue: measurement.value, system: units))
                    .font(.body.monospacedDigit())
                Text(source)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if measurement.syncState != .synced {
                Image(systemName: "icloud.and.arrow.up")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Not sent yet")
            }
            Text(measurement.measuredAt.formatted(date: .abbreviated, time: .omitted))
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var source: String {
        if measurement.source == "manual" { return "Added by hand" }
        if let name = measurement.sourceName { return "\(name), via Apple Health" }
        return "Apple Health"
    }
}

struct AddMeasurementSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let units: UnitSystem
    @State private var kind: HealthMeasurementKind = .weight
    @State private var value: Double?
    @State private var date = Date.now
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Picker("Kind", selection: $kind) {
                    ForEach(HealthMeasurementKind.allCases) { Text($0.label).tag($0) }
                }
                .accessibilityIdentifier("add.kind")
                HStack {
                    TextField("Value", value: $value, format: .number)
                        .keyboardType(.decimalPad)
                        .accessibilityIdentifier("add.value")
                    let unit = kind.entryUnit(for: units)
                    if unit != "count" {
                        Text(unit).foregroundStyle(.secondary)
                    }
                }
                DatePicker("Measured", selection: $date, in: ...Date.now)
                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .navigationTitle("Add measurement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(value == nil)
                        .accessibilityIdentifier("add.save")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() async {
        guard let value else { return }
        do {
            try await model.addMeasurement(kind: kind, value: value, unit: kind.entryUnit(for: units), at: date)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

import SwiftUI
import TerminatorKit

/// Settings › Apple Health › Choose kinds: a switch for each kind Health sends (0.30.0). A kind
/// off isn't read, watched or asked permission for, and carries on where it stopped when it's
/// back on.
struct HealthKindsView: View {
    @Environment(AppModel.self) private var model
    @Binding var message: String?

    var body: some View {
        let choices = model.healthChoices
        Form {
            ForEach(HealthSyncGroup.allCases) { group in
                Section {
                    ForEach(group.kinds) { kind in
                        Toggle(kind.label, isOn: Binding(
                            get: { choices.isSwitchedOn(kind) },
                            set: { on in
                                Task {
                                    do { try await model.setHealthSync(kind, on: on) } catch { message = error.localizedDescription }
                                }
                            }
                        ))
                        .disabled(!choices.isSwitchedOn(group) || (kind == HealthSyncKind.runningSteps && !choices.mayChooseRunningSteps))
                        .accessibilityIdentifier("settings.health.kind.\(kind.rawValue)")
                    }
                } header: {
                    Text(group.title)
                } footer: {
                    if !choices.isSwitchedOn(group) {
                        Text("\(group.title) are switched off.")
                    } else if group == .dailyTotals {
                        Text("Running steps are the steps inside your runs, so they're sent only with steps.")
                    }
                }
            }
        }
        .navigationTitle("Kinds")
    }
}

/// Settings › Apple Health: sending older daily totals than the week every upload sends, as far
/// back as the user picks (0.30.0), with how far it is, and a way to stop and carry on.
struct HealthBackfillRows: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.isBackfillingHealth, let progress = model.healthBackfill {
            ProgressView(value: Double(progress.daysDone), total: Double(max(progress.totalDays, 1))) {
                Text("Sending older Health data")
            } currentValueLabel: {
                Text("\(progress.daysDone) of \(progress.totalDays) days")
            }
            .accessibilityIdentifier("settings.health.backfill.progress")
            Button("Stop sending older data", role: .destructive) { model.stopHealthBackfill() }
                .accessibilityIdentifier("settings.health.backfill.stop")
        } else {
            if let progress = model.healthBackfill, !progress.isDone {
                Button("Continue sending older data (\(progress.daysDone) of \(progress.totalDays) days)") {
                    Task { await model.continueHealthBackfill() }
                }
                .accessibilityIdentifier("settings.health.backfill.continue")
            }
            Menu("Send older daily totals") {
                ForEach(HealthBackfillRange.allCases) { range in
                    Button(range.label) { Task { await model.startHealthBackfill(range) } }
                        .accessibilityIdentifier("settings.health.backfill.\(range.rawValue)")
                }
            }
            .accessibilityIdentifier("settings.health.backfill")
            if let progress = model.healthBackfill, progress.isDone, progress.totalDays == 0 {
                Text("Apple Health has no daily totals to send.")
                    .foregroundStyle(.secondary)
            } else if let progress = model.healthBackfill, progress.isDone, let finished = progress.finishedAt {
                let since = progress.first.date().map { $0.formatted(date: .abbreviated, time: .omitted) } ?? progress.first.rawValue
                Text("Sent \(progress.sent) daily totals back to \(since), \(finished.formatted(.relative(presentation: .named))).")
                    .foregroundStyle(.secondary)
            }
        }
        if let error = model.healthBackfillError {
            Text(error).foregroundStyle(.red)
        }
    }
}

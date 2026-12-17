import SwiftData
import SwiftUI
import TerminatorKit

/// Home's current injuries, each opening a check-in, as the server's home page has them.
struct InjuriesHomeSection: View {
    @Query(filter: CachedInjury.visible) private var injuries: [CachedInjury]
    @Query(filter: CachedCheckIn.allVisible) private var checkIns: [CachedCheckIn]
    @State private var checkingIn: CachedInjury?

    var body: some View {
        let current = injuries.filter(\.isCurrent).sorted { $0.startedOn > $1.startedOn }
        if !current.isEmpty {
            Section("Injuries") {
                ForEach(current) { injury in
                    Button {
                        checkingIn = injury
                    } label: {
                        // Not LabeledContent: it moves "Check in" onto a line of its own when the
                        // injury's lines are long. Here they wrap, and "Check in" stays at the right.
                        HStack(spacing: 12) {
                            InjuryRow(
                                injury: injury, checkIns: checkIns.filter { $0.injuryLocalID == injury.localID }, showsStatus: false
                            )
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text("Check in").foregroundStyle(.tint).fixedSize()
                        }
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("home.injury")
                }
            }
            .sheet(item: $checkingIn) { injury in
                CheckInSheet(injury: injury, previous: checkIns.filter { $0.injuryLocalID == injury.localID })
            }
        }
    }
}

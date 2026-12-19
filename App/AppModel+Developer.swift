import Foundation
import TerminatorKit

extension AppModel {
    /// Why "Break saved data" refused, or nil once it's asked for.
    enum BreakRefusal: Error, Equatable {
        /// Changes wait to be sent: a broken store would lose them.
        case changesWaiting(Int)
    }

    /// Settings › Developer's "Break saved data", for testing Start Over on a phone: at the next
    /// launch the saved data is replaced with data no version matches, and Start Over's alert
    /// shows. Refused while changes wait to be sent, since starting over would lose them.
    func askToBreakSavedData(defaults: UserDefaults = .standard) async throws(BreakRefusal) {
        let waiting = (try? await engine?.store.pendingCount()) ?? 0
        guard waiting == 0 else { throw .changesWaiting(waiting) }
        TerminatorStore.askToBreak(defaults: defaults)
    }
}

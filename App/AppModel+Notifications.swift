import Foundation
import TerminatorKit

/// What a notification's tap or button does.
extension AppModel {
    /// A notification's button: rename from the text typed into it, put on the shoes picked,
    /// rename to the preset picked, or (the notification itself) open the activity. One about no
    /// activity opens what it's about (``openFromNotification(_:)``).
    func handleNotification(_ payload: PushPayload, action: String, text: String?) async {
        await start()  // may be launching right now: wait for it
        guard let activityID = payload.activityID else {
            await openFromNotification(payload)
            return
        }
        let tapped = PushAction(identifier: action, text: text, payload: payload)
        if payload.sample, tapped != .open {
            // A sample's buttons change nothing: the server tries the request as a dry run, and
            // the app says what it answered.
            if let summary = await SampleTry.run(tapped, activityID: activityID, payload: payload, api: api) {
                await SampleResultNotice.show(summary)
            }
            return
        }
        switch tapped {
        case let .rename(name):
            // Nothing typed, or only spaces: nothing to do (the store would refuse it anyway).
            guard FeatureFlag.notificationActions.isEnabled(), ActivityName.isValid(name) else { return }
            try? await rename(activity: activityID, to: name, onStrava: payload.renameOnStrava)
        case let .shoes(gearID):
            guard FeatureFlag.notificationActions.isEnabled() else { return }
            try? await edit(activity: activityID, ActivityEdit(gearID: gearID))
        case let .preset(name):
            guard FeatureFlag.notificationActions.isEnabled() else { return }
            try? await rename(activity: activityID, to: name, onStrava: payload.renameOnStrava, preset: true)
        case .open:
            await openActivity(activityID)  // read from the server first if a pull hasn't brought it
            return
        }
        await sendNow(about: activityID)
    }

    /// Sends a notification button's change now, within the time iOS gives a notification action.
    /// If that fails it stays queued. Refused, the app may not be open to show it, so a
    /// notification says so at once, and Home's banner on the next launch (``refusalsSeenUntil``).
    private func sendNow(about activityID: UUID) async {
        let sent = Date.now
        _ = await engine?.sync(pull: false)
        if let refused = await engine?.store.refusals(of: activityID, since: sent), !refused.isEmpty {
            await RefusedChangeNotice.show(refused, activityID: activityID)
        }
    }

    /// A tap on a notification about no activity (the server's 0.68.0's): a check-in reminder
    /// opens its injury's page, or Profile's list of current injuries when it names several; a
    /// sync finishing opens Activities, where the new ones are. Others (the test) open the app.
    func openFromNotification(_ payload: PushPayload) async {
        // Totals and Records are sheets over every tab: closed only when the tap opens a screen they'd hide.
        if let first = payload.injuryIDs.first {
            showsTotals = false
            showsRecords = false
            selectedTab = .profile
            showsSettings = false
            profileStackID = UUID()  // from Profile's root, whatever was open there
            openedGearID = nil  // a link's gear page, else both would open
            openedInjuryID = payload.injuryIDs.count == 1 ? first : nil
        } else if payload.event == "sync.done" {
            showsTotals = false
            showsRecords = false
            selectedTab = .activities
            selectedActivityID = nil
            // Pulls what the sync brought: tapped while the app was open, nothing else would.
            await refresh()
        }
    }
}

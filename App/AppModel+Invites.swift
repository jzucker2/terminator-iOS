import Foundation
import TerminatorKit

/// The invite Settings › Invite someone makes (`POST /admin/invites`), kept here rather than in
/// the screen: an answer that comes after the admin has left the screen still shows when they
/// come back, since the server shows a code only once.
struct InviteState {
    /// The last invite made, shown until the next one.
    var made: CreatedInvite?
    /// The id of the invite being made (`client_id`): kept until it's made, so trying again
    /// after an error gets that invite if the server made it, and new for the next.
    var clientID = UUID()
    var making = false
    var error: String?
    /// The login it's for (``AppModel/sessionNumber``): another login, maybe another admin's or
    /// server's, starts afresh.
    var session = 0
}

extension AppModel {
    /// This login's invite, as Settings › Invite someone shows it.
    var invite: InviteState {
        invites.session == sessionNumber ? invites : InviteState(session: sessionNumber)
    }

    /// Makes an invite, unless one is being made: a second tap meanwhile does nothing.
    func makeInvite() async {
        if invites.session != sessionNumber { invites = InviteState(session: sessionNumber) }
        // Checked and set before the first wait, so two taps can't both start one.
        guard !invites.making else { return }
        invites.making = true
        let session = sessionNumber
        let result: Result<CreatedInvite, any Error>
        do {
            result = .success(try await api.createInvite(clientID: invites.clientID))
        } catch {
            result = .failure(error)
        }
        guard session == sessionNumber else { return }  // logged out meanwhile: it was that login's
        invites.making = false
        switch result {
        case let .success(invite):
            invites.made = invite
            invites.clientID = UUID()
            invites.error = nil
        case let .failure(APIError.http(status: 409, detail)):
            // Tried again too late (after 10 minutes) for the server to show that invite's code:
            // the next try makes a new one.
            invites.clientID = UUID()
            invites.error = detail ?? "That invite was made, but its code can't be shown again. Make another."
        case let .failure(error):
            invites.error = error.localizedDescription
        }
    }
}

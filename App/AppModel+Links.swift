import Foundation
import TerminatorKit

/// The web app's "Open in the app" links (the server's 0.75.0), and an injury's course opening
/// one of its activities: each opens the screen that matches the web app's page.
extension AppModel {
    static let webAppKey = "server.webApp"
    static let linkTitle = "Opening a link"
    static let activityTitle = "Opening an activity"

    /// A `terminator://` link: the server's QR code, opened by the Camera app, the web app's
    /// "Open in the app" (``openAppLink(_:)``), or an invite to sign up (``openInvite(_:)``).
    func open(_ url: URL) async {
        await start()  // the link may be what launched the app
        switch url.host()?.lowercased() {
        case "open":
            await openAppLink(url)
            return
        case "signup":
            openInvite(url)
            return
        case "home":
            // The widget's tap: Home, whatever was open (logged out, the login screen shows).
            // Closing the sheets first, as `show` does, or Totals or Records would cover it.
            showsTotals = false
            showsRecords = false
            selectedTab = .home
            return
        default:
            break
        }
        let pairing: PairingLink
        do {
            pairing = try PairingLink(url: url)
        } catch {
            say(error.localizedDescription)
            return
        }
        guard phase == .loggedOut else {
            say("You're already logged in. To use this QR code, log out first, then scan it again.")
            return
        }
        do {
            try await logIn(pairing: pairing)
        } catch {
            say(error.localizedDescription)
        }
    }

    /// On the login screen when it's showing; otherwise as a notice, wherever the user is,
    /// under `title`.
    func say(_ message: String, title: String = "Logging in with a QR code") {
        if phase == .loggedOut {
            loginMessage = message
        } else {
            noticeTitle = title
            notice = message
        }
    }

    /// A `terminator://open` link: opens its page's screen, if it's for the server the app is
    /// logged in to. One for another server, a newer version, or a page without a screen opens
    /// nothing and says why.
    func openAppLink(_ url: URL) async {
        let link: AppLink
        do {
            link = try AppLink(url: url)
        } catch {
            say(error.localizedDescription, title: Self.linkTitle)
            return
        }
        guard phase == .loggedIn, let serverURL else {
            say("Log in to open that link, then open it again.", title: Self.linkTitle)
            return
        }
        guard link.isFor(server: serverURL) else {
            // The address as the browser reached it: another address of this server (at home,
            // or its public domain) can't be told from another server's.
            say(
                "That link is for the server at \(link.server.host() ?? "another address"), "
                    + "but the app is logged in to \(serverURL.host() ?? "another"). "
                    + "Open the web app at the app's address to use its links.",
                title: Self.linkTitle
            )
            return
        }
        await show(link.page)
    }

    /// The app's screen for a page of the web app.
    func show(_ page: ServerPage) async {
        // A sheet covers every tab: left open, Totals or Records would hide the screen opened behind it.
        showsTotals = false
        showsRecords = false
        switch page {
        case let .activity(id):
            await openActivity(id)
        case let .injury(id):
            openOnProfile()
            openedInjuryID = id
        case let .gear(id):
            openOnProfile()
            openedGearID = id
        case .measurements:
            selectedTab = .health
        case .rotation:
            selectedTab = .home  // where the rotation shows, with its link to the web app's page
        case .totals:
            selectedTab = .activities
            showsTotals = true
        case .records:
            showsRecords = true
        }
    }

    /// Opens an activity on Activities, by the server's id. One older than the cache is read from
    /// the server (`GET /activities/{id}`) and stored, so it opens as a cached one does (and stays
    /// offline afterwards); one the server no longer has says so.
    func openActivity(_ id: UUID) async {
        // Logged out (a notification left from before): nothing to open, and nothing to ask.
        guard phase == .loggedIn else { return }
        // Taken before any wait: a log out that starts during one moves it on, and what this
        // hears after (an answer, an error from the ended login) is then dropped.
        let session = sessionNumber
        selectedTab = .activities
        showsTotals = false
        showsRecords = false
        selectedActivityID = id
        guard let store = engine?.store else { return }
        let cached = (try? await store.cachedActivities(among: [id])) ?? []
        guard session == sessionNumber, !cached.contains(id) else { return }
        openingActivityID = id
        defer { if session == sessionNumber, openingActivityID == id { openingActivityID = nil } }
        do {
            let activity = try await api.send(API.activity(id))
            guard session == sessionNumber else { return }  // logged out meanwhile
            try await store.storeActivity(activity)
        } catch {
            guard session == sessionNumber else { return }
            if selectedActivityID == id { selectedActivityID = nil }
            if case APIError.http(status: 404, _) = error {
                say("That activity isn't on the server any more.", title: Self.activityTitle)
            } else {
                say("Couldn't open that activity: \(error.localizedDescription)", title: Self.activityTitle)
            }
        }
    }

    /// The Profile tab from its root, whatever was open there, ready for a page to be pushed.
    private func openOnProfile() {
        selectedTab = .profile
        showsSettings = false
        profileStackID = UUID()
        openedInjuryID = nil
        openedGearID = nil
    }
}

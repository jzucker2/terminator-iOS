import Foundation
import Observation
import OSLog
import SwiftData
import TerminatorKit
import UIKit
import UserNotifications

enum AppTab: Hashable {
    case home, activities, health, profile
}

/// The app's state and the actions the views call. Lives on the main actor; the work behind
/// each action (network, cache writes) runs on ``SyncEngine``, ``SyncStore`` and ``APIClient``,
/// off the main thread.
@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case launching, loggedOut, loggedIn
    }

    static let defaultServer = ServerPreset.local.url.absoluteString

    private(set) var phase: Phase = .launching
    /// Refreshes under way: they can overlap (pull to refresh, a retry), and syncing lasts
    /// until the last ends, not the first.
    private var syncsRunning = 0
    var isSyncing: Bool { syncsRunning > 0 }
    /// The newest sync's result: overlapping refreshes can finish out of order, and an older
    /// one mustn't replace a newer (``SyncReport/newest(_:_:)``).
    private(set) var lastReport: SyncReport?
    var isUploadingHealth = false
    var lastHealthUpload: HealthUploadSummary?
    /// Whether Health was connected, and its sync is on, kept here so views see them change:
    /// both live in `UserDefaults`, which SwiftUI doesn't watch. Set at launch, on connecting
    /// and whenever the feature switches change (``applyFeatureSwitches()``).
    var isHealthConnected = false
    var isHealthSyncEnabled = true
    /// What Apple Health sends, the user's switches (``HealthSyncChoices``), kept on the phone.
    var healthChoices = HealthSyncChoices.saved()
    /// Each group's and kind's last switch asked for (by its id), so a slow permission request
    /// can't undo a later one.
    @ObservationIgnored var healthSwitchIntents: [String: Bool] = [:]
    /// The backfill of older Health data: where the last one got to, kept on the phone.
    var healthBackfill = HealthBackfillProgress.saved()
    var isBackfillingHealth = false
    var healthBackfillError: String?
    @ObservationIgnored var healthBackfillWork: Task<Void, Never>?
    /// Goes up with each log out and reset of local data: a backfill's answers from before are dropped.
    @ObservationIgnored var healthBackfillGeneration = 0
    /// Each kind's `keep_within`, for a `keep` goal: remembered from the server's last answer.
    var keepLimits = MeasurementKeepLimits.saved()
    /// Whether ``keepLimits`` were read since this launch or login.
    @ObservationIgnored var keepLimitsLoaded = false
    /// Set when the server ended the login, or a QR code's login failed, for the login screen to explain.
    var loginMessage: String?
    /// Something to tell the user wherever they are (a QR code opened while logged in), under ``noticeTitle``.
    var notice: String?
    var noticeTitle = "Logging in with a QR code"
    /// Sign-up to show on the login screen: opened from there, or by an invite link (with its
    /// server and code filled in).
    var signupStart: SignupStart?
    var invites = InviteState()  // Settings › Invite someone's (``invite``), for one login
    /// A login is under way (a password, a scanned or typed code, or a link from the Camera
    /// app). The login screen waits while it is, and a second one is refused: two at once would
    /// leave whichever finished last, and an extra device on the server. It covers only the
    /// request: once logged in, the first pull and push setup run without it, so logging out
    /// during them leaves a login screen that works.
    private(set) var isLoggingIn = false
    var selectedTab: AppTab = .home
    var selectedActivityID: UUID?
    /// An injury's page open on the Profile tab, by its server id: set by a check-in reminder's
    /// tap (``openFromNotification(_:)``).
    var openedInjuryID: UUID?
    /// A piece of gear's page open on the Profile tab, by Strava's id for it: set by an "Open in
    /// the app" link (``openAppLink(_:)``).
    var openedGearID: String?
    /// Totals is open, over Activities.
    var showsTotals = false
    /// Records is open (from Activities or Profile): a sheet over every tab, like Totals.
    var showsRecords = false
    /// An activity an "Open in the app" link or an injury's course asked for that isn't cached
    /// yet, while it's read from the server.
    var openingActivityID: UUID?
    /// Whether the server has its web app (`web_app` in `GET /client-config`, its 0.75.0): "Open
    /// on the server" shows only when it has. Remembered from its last answer; until the first,
    /// the links show.
    var serverHasWebApp = UserDefaults.standard.object(forKey: AppModel.webAppKey) as? Bool ?? true
    /// Settings is open, on top of the Profile tab.
    var showsSettings = false
    /// When Home's banner of refused changes was last dismissed: it shows those refused since.
    var refusalsSeenUntil = UserDefaults.standard.object(forKey: AppModel.refusalsSeenKey) as? Date ?? .distantPast
    /// Changed to start the Profile tab's navigation again from its root (opening Settings over
    /// a page pushed there).
    var profileStackID = UUID()

    /// The cache. Replaced when the saved data starts over, or opens once the phone is unlocked.
    private(set) var container: ModelContainer {
        didSet { containerGeneration += 1 }
    }
    /// Goes up each time ``container`` is replaced, for the views to be made again on the new one.
    /// (Not the container's identity: a new one can reuse a freed one's address.)
    private(set) var containerGeneration = 0
    /// Why the saved data couldn't be opened, if it couldn't: the app then runs from memory.
    private(set) var storeProblem: TerminatorStore.StoreProblem?
    /// The saved data matches no version, so nothing is kept between launches: the app says so
    /// and offers to start over (shown while true).
    var storeCouldNotOpen: Bool
    /// The saved data couldn't be read, as when it's locked until the phone's first unlock:
    /// ``start()`` waits for the phone's protected data and opens it again.
    private(set) var waitsForUnlock: Bool
    /// What it runs against: kept to open the store again after the unlock (``storeURL``).
    @ObservationIgnored let configuration: AppConfiguration
    private let protectedData: ProtectedData
    @ObservationIgnored private let changesCursors: ChangesCursors  // forgotten on log out
    @ObservationIgnored let widgetSnapshotURL: URL?  // the widget's snapshot (updateWidget), or nil
    /// A start over is under way (``startOverWithNewSavedData()``).
    private var isStartingOver = false
    let api: APIClient
    let network = NetworkMonitor()
    let health: HealthSync?
    let usesPush: Bool
    /// Goes up each time a session ends, so an answer that arrives after can tell it's stale.
    private(set) var sessionNumber = 0
    /// The user's name presets, read with each refresh for the Rename sheet. Kept only in
    /// memory: offline before the first answer, the sheet offers none.
    var namePresets: NamePresets?
    /// Goes up with each change to the presets from Settings, so a read that started before one
    /// (a refresh's) doesn't put back what was there.
    var namePresetsChanges = 0
    /// Each activity's "send its notifications again", by its id: kept here, not on its page,
    /// so leaving the activity while one is on its way doesn't lose it or let it be sent again.
    var notifyAgain: [UUID: ActivityRequestState] = [:]
    /// Each activity's "get its full details", while it's asked and what came of it.
    var fullDetails: [UUID: ActivityRequestState] = [:]
    /// "Get everything from Strava again": the job and how far it's got, kept here so Settings
    /// closing and opening again finds it.
    var stravaSync: StravaSyncState?
    /// How often Settings asks how that job is getting on (a full sync takes minutes or more);
    /// tests make it short.
    var stravaSyncPollInterval: Duration = .seconds(5)
    /// Follows that job while the app is open, whichever screen is (`followStravaSync`).
    @ObservationIgnored var stravaSyncFollower: Task<Void, Never>?
    /// Whether there are activities older than the cache, and a page of them being read, for
    /// the list's last row (`AppModel+History`).
    var olderActivities = OlderActivitiesState.unknown
    /// A chart's "All" reading its whole history, by chart (`days`, a kind), and what came of it.
    var historyReads: [String: HistoryRead] = [:]
    /// Goes up each time the cache is wiped, so a history read cut off by it says nothing after.
    @ObservationIgnored var historyEpoch = 0
    /// Activities whose laps and splits are being read from the server, so a page opened again
    /// meanwhile doesn't ask twice.
    @ObservationIgnored var loadingDetails: Set<UUID> = []
    /// Activities asked for again while being read (newer details on the server, or the page
    /// opened again): read once more when that read ends, so the newer ones aren't missed.
    @ObservationIgnored var detailsAskedAgain: Set<UUID> = []
    /// The last change to the name presets (``savingSettings(_:)``): the next one waits for it.
    @ObservationIgnored var lastSettingsSave: Task<Void, Never>?
    private(set) var engine: SyncEngine?
    /// The server of the current login.
    private(set) var serverURL: URL?
    @ObservationIgnored private var startTask: Task<Void, Never>?

    init(configuration: AppConfiguration = .current()) {
        self.configuration = configuration
        protectedData = configuration.protectedData
        changesCursors = configuration.changesCursors
        widgetSnapshotURL = configuration.widgetSnapshotURL
        let opened = configuration.openStore()
        container = opened.container
        storeProblem = opened.problem
        storeCouldNotOpen = opened.problem == .matchesNoVersion
        // Whatever made the file unreadable, start() waits for the phone's protected data (at once
        // if it's available) and opens it again: deciding here whether it's locked would race an
        // unlock during the open.
        let locked = opened.problem == .unreadable
        waitsForUnlock = locked
        api = APIClient(transport: configuration.transport, credentials: configuration.credentials)
        health = configuration.healthSource.map { [api] in HealthSync(source: $0, api: api) }
        usesPush = configuration.usesPush
        readHealthState()
        Self.logStore(opened.problem, waitingForUnlock: locked)
    }

    /// Whether to show the app as offline: no network, or the server didn't answer last time.
    var isOffline: Bool {
        !network.isConnected || lastReport?.outcome == .offline
    }

    // MARK: Launch

    /// Sets up the engine and reads the saved login. Safe to call from anywhere (a notification
    /// action or background refresh can arrive during launch): every caller waits for the one
    /// start to finish.
    func start() async {
        if let startTask {
            return await startTask.value
        }
        let task = Task { await performStart() }
        startTask = task
        await task.value
    }

    private func performStart() async {
        if waitsForUnlock {
            // Nothing runs from memory meanwhile, so nothing done in it is lost.
            await protectedData.becameAvailable()
            let opened = configuration.openStore()  // with a break asked for that the lock stopped
            container = opened.container
            storeProblem = opened.problem
            storeCouldNotOpen = opened.problem == .matchesNoVersion
            waitsForUnlock = false
            Log.app.notice("Opening the saved data again, the phone's data now available")
            Self.logStore(opened.problem, waitingForUnlock: false)
        }
        // Read at init too, but before the first unlock UserDefaults can't be read, and init
        // would have taken Health as not connected and its switch as the default, and the
        // server as having its web app.
        readHealthState()
        serverHasWebApp = UserDefaults.standard.object(forKey: Self.webAppKey) as? Bool ?? true
        let store = await SyncStore.make(container: container)
        engine = SyncEngine(api: api, store: store, cursors: changesCursors)
        network.start { [weak self] in
            Task { await self?.refresh() }
        }
        Task { [weak self, api] in
            for await _ in api.sessionExpired {
                await self?.endSession(message: "Your login ended. Log in again.")
            }
        }
        if let login = await api.currentCredentials {
            serverURL = login.serverURL
            phase = .loggedIn
            Log.app.info("Launched logged in to \(login.serverURL.host() ?? "?", privacy: .public)")
            await startHealthObservers()
            Task { await refresh() }
            if usesPush { await PushRegistrar.registerIfAuthorized() }
        } else {
            phase = .loggedOut
        }
    }

    // MARK: Logging in and out

    /// Logs in to `server`: a preset's address or one typed in (`https://` is assumed).
    func logIn(server: String, email: String, password: String) async throws {
        guard let url = ServerPreset.normalizedURL(server) else {
            throw APIError.transport("Enter the server's address, like \(Self.defaultServer).")
        }
        try await logIn(to: url) {
            try await api.logIn(server: url, email: email, password: password, device: deviceInfo())
        }
    }

    /// Runs one login's request, if no other is running and nobody is logged in, then starts
    /// the session.
    func logIn(to url: URL, request: () async throws -> Void) async throws {
        try beginLogIn()
        do {
            try await request()
        } catch {
            isLoggingIn = false
            throw error
        }
        await didLogIn(to: url)
    }

    /// Claims the one login that may run, or says why not.
    private func beginLogIn() throws {
        guard !isLoggingIn else { throw APIError.transport("Already logging in. Wait for it to finish.") }
        guard phase == .loggedOut else { throw APIError.transport("You're already logged in.") }
        isLoggingIn = true
    }

    /// Logs in with a QR code's pairing code (scanned, opened from the Camera app, or typed).
    func logIn(pairing: PairingLink) async throws {
        try await logIn(to: pairing.server) {
            do {
                try await api.logIn(pairing: pairing, device: deviceInfo())
            } catch APIError.unauthorized {
                throw APIError.transport("That code didn't work: it may have been used or run out. Show a new one on the server.")
            } catch APIError.http(status: 429, _) {
                throw APIError.transport("Too many wrong codes. Wait a few minutes, then try again.")
            }
        }
    }

    private func didLogIn(to url: URL) async {
        Log.app.info("Logged in to \(url.host() ?? "?", privacy: .public)")
        serverURL = url
        // The login screen's server field, so it shows this server after a QR code's login too.
        UserDefaults.standard.set(url.absoluteString, forKey: LoginView.serverKey)
        loginMessage = nil
        signupStart = nil  // a sign-up's sheet, which logged in, or one an invite left open
        phase = .loggedIn
        isLoggingIn = false  // in the same step as the phase, so no second login slips between
        await refresh()
        await startHealthObservers()
        if usesPush { await PushRegistrar.registerIfAuthorized() }
    }

    /// Logs this phone out (the server removes the device) and forgets everything cached.
    func logOut() async {
        await api.logOut()
        await endSession(message: nil)
    }

    /// Ends every login of this user, this phone's included.
    func logOutEverywhere() async throws {
        try await api.logOutEverywhere()
        await endSession(message: nil)
    }

    /// Deletes the account and everything of the user's on the server, for good. A wrong
    /// password is a `403` and changes nothing.
    func deleteAccount(password: String) async throws {
        do {
            try await api.deleteAccount(password: password)
        } catch APIError.http(status: 403, _) {
            throw APIError.http(status: 403, detail: "Wrong password.")
        }
        await endSession(message: "Your account was deleted.")
    }

    /// Forgets everything cached on this phone, queued changes included, and pulls it all again.
    /// Stays logged in. For when the cache looks wrong.
    func resetLocalData() async {
        await engine?.cancelSyncs()  // a pull under way would otherwise write into the wiped cache
        try? await engine?.store.wipe()
        forgetHealthBackfill()  // its progress goes with the reset
        await health?.reset()
        lastReport = nil
        selectedActivityID = nil
        openedInjuryID = nil
        openedGearID = nil
        forgetHistoryReads()
        Log.sync.notice("Local data reset")
        await refresh()
    }

    /// Moves saved data that matches no version aside and starts a new copy on disk, which
    /// refills from the server. What was queued in the old one can't be read, so it's lost.
    func startOverWithNewSavedData() async {
        // Once only: on iPad two windows can each show the alert, and a second start over would
        // set the new store aside. Checked and set before the first wait, on the main actor.
        guard storeProblem == .matchesNoVersion, !isStartingOver else { return }
        isStartingOver = true
        defer { isStartingOver = false }
        // The start makes the engine on the container of the moment, across a wait: if this ran in
        // that wait, it would find no engine to make again, and the start would then leave it on
        // the old cache, in memory. So the start finishes first. (No test: nothing can hold the
        // start in that wait without guessing at timing.)
        await start()
        await engine?.cancelSyncs()
        do {
            container = try TerminatorStore.startOver(at: storeURL)
        } catch {
            // The alert comes back at the next launch, and the log says why.
            Log.app.error("Couldn't start over with new saved data: \(error.localizedDescription, privacy: .public)")
            forgetHistoryReads()  // a read the stop cut off tries again, on the same cache
            return
        }
        storeProblem = nil
        storeCouldNotOpen = false
        selectedActivityID = nil
        openedInjuryID = nil
        openedGearID = nil
        forgetHistoryReads()
        if engine != nil {
            engine = SyncEngine(api: api, store: await SyncStore.make(container: container), cursors: changesCursors)
        }
        Log.app.notice("Started over with new saved data; the unreadable copy is set aside")
        await refresh()
    }

    private static func logStore(_ problem: TerminatorStore.StoreProblem?, waitingForUnlock: Bool) {
        switch problem {
        case .matchesNoVersion: Log.app.error("The saved data matches no schema version: running from memory")
        case .unreadable where waitingForUnlock: Log.app.notice("The saved data can't be read yet: trying again once unlocked")
        case .unreadable: Log.app.error("The saved data couldn't be opened: running from memory")
        case nil: break
        }
    }

    private func endSession(message: String?) async {
        guard phase != .loggedOut else { return }
        // First, so an answer that arrives while this runs (after the wipe below, say) is
        // already stale, and isn't stored into the cache the log out has just emptied.
        sessionNumber += 1
        // Stop any sync first: a pull under way would write the old account's data back.
        await engine?.cancelSyncs()
        try? await engine?.store.wipe()
        changesCursors.forgetAll()
        forgetWidget()  // today's steps and the week are the last account's
        forgetHealthBackfill()
        await health?.reset()
        lastReport = nil
        lastHealthUpload = nil
        selectedActivityID = nil
        openedInjuryID = nil
        openedGearID = nil
        openingActivityID = nil
        showsTotals = false
        showsRecords = false
        selectedTab = .home
        showsSettings = false
        loginMessage = message
        notice = nil  // the old login's, about a link or an activity
        serverURL = nil
        FeatureFlag.forgetServer()  // the next server may set its switches differently
        UserDefaults.standard.removeObject(forKey: Self.webAppKey)  // and may have its web app or not
        serverHasWebApp = true
        namePresets = nil
        MeasurementKeepLimits.forget()  // the next server may say otherwise
        keepLimits = MeasurementKeepLimits()
        keepLimitsLoaded = false
        notifyAgain = [:]
        fullDetails = [:]
        stravaSync = nil
        stravaSyncFollower?.cancel()
        stravaSyncFollower = nil
        forgetHistoryReads()
        // Reads still on their way end without storing (another login's): the next login's pages
        // start their own rather than waiting on them.
        loadingDetails = []
        detailsAskedAgain = []
        lastSettingsSave = nil
        applyFeatureSwitches()
        phase = .loggedOut
        Log.app.info("Logged out")
    }

    func deviceInfo() -> DeviceInfo {
        DeviceInfo(
            name: UIDevice.current.name, appVersion: Self.appVersion,
            pushToken: PushRegistrar.lastToken, pushSandbox: PushRegistrar.isSandbox,
            // This install's id, so a login retried after a lost answer gets the same device back.
            // Apple's own: kept while any of the developer's apps stays installed. Nil only
            // briefly after a restart, before the first unlock, when a login then goes without.
            clientID: UIDevice.current.identifierForVendor?.uuidString
        )
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(version) (\(build))"
    }

    // MARK: Syncing

    /// Sends queued changes and pulls what changed. `everything`: pulls it all whatever changed
    /// (pull to refresh, the way to put right anything the cache has wrong).
    func refresh(everything: Bool = false) async {
        guard phase == .loggedIn, let engine else { return }
        syncsRunning += 1
        defer { syncsRunning -= 1 }
        // Beside the sync: neither waits for the other.
        async let config: Void = loadClientConfig()
        async let presets: Void = loadNamePresets()
        async let kinds: Void = loadMeasurementKinds()
        let report = await engine.sync(everything ? .everything : .changes)
        await config
        await presets
        await kinds
        lastReport = .newest(lastReport, report)
        // A `reset` pull starts older pages again (a full Strava sync may have brought older ones).
        await recheckOlderActivities()
        await updateWidget()
        await sendCrashReports()  // now it's known whether the server answers; nothing waiting, it returns at once
        if Log.isVerbose {
            Log.sync.notice("Sync \(String(describing: report.outcome), privacy: .public): sent \(report.sent), \(report.pending) waiting")
        }
    }

    /// For a background refresh: sync, and send new Health data.
    func backgroundRefresh() async {
        guard FeatureFlag.backgroundRefresh.isEnabled(), await api.currentCredentials != nil else { return }
        await start()  // may be launching right now: wait for it
        await refresh()
        // A background refresh wakes the app too: only with "Upload in the background" on.
        if let health, health.isConnected, healthChoices.wakesApp {
            await uploadHealth(automatically: true)
        }
    }

    // MARK: Push

    func didReceivePushToken(_ token: Data) async {
        let hex = PushToken.hex(token)
        PushRegistrar.lastToken = hex
        guard phase == .loggedIn else { return }
        _ = try? await api.send(API.updateCurrentDevice(DeviceUpdate(
            appVersion: Self.appVersion, pushToken: hex, pushSandbox: PushRegistrar.isSandbox,
            pushPayloadVersion: PushPayload.supportedVersion  // an update may read a newer one
        )))
    }
}

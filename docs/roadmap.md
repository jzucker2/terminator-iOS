# Roadmap

What's planned, then what's done. **Planned** is grouped by area, each roughly in order of
priority; **Done** is newest release first, each with the release it shipped in.

## Planned

### Quarantined tests

Flaky tests disabled until they're fixed (AGENTS.md, "UI tests must not be flaky"): each with
where it fails, how, since when, and what it covered. None at the moment.

### Look and feel

- [ ] **Go over the activity's page** (`ActivityDetailView`): it looks unfinished. Two causes
  are known. The icon beside the sport is too big: it's `.resizable().scaledToFit()` in a `Label`
  with no frame, so it grows to the room it's given; size it to the text, as the rows do. And
  it shows the sport's icon even when the activity has a preset: it uses
  `ServerIcon.forSport`, where the rows use `ServerIcon.forActivity` (the preset's icon, then
  the sport's, as the server's web app does). Beyond those, look at its layout as a whole: the
  header, the stat grid, the gear row, and how it reads on a small phone and an iPad.
- [ ] **Clean up the UI throughout**: consistent spacing, headers and empty states, current
  SwiftUI styles, and the same look on iPhone and iPad.
- [ ] **Toggles and filters on lists** (activities, measurements, devices): show or hide kinds,
  sort, and filter, remembered between launches. Builds on Activities' "Filters and totals".
- [ ] **Quick actions on lists**: swipe actions and context menus for what's done most (rename,
  edit, pick shoes, delete), so an activity needn't be opened first.
- [ ] **Show the change on measurements**: beside each value, its
  change since the one before (or a week or month ago), as a direction and a percentage, coloured
  by whether it's good for that kind (weight down is green when losing, steps up is green), never
  by colour alone (an arrow and the number too, for colour blindness and VoiceOver). To decide:
  what "good" means for each kind, and whether the user sets their goal (losing, gaining,
  keeping) or the server knows it.
- [ ] **Say what's missing today, and why**: when today has nothing
  from a source, say which and what it likely means, instead of an empty list. No activity yet
  (none recorded, or Strava hasn't sent it: the server's webhook or its last sync), no Health
  data (not connected, refused, nothing uploaded since a time, or the phone hasn't been
  unlocked: Health is locked until then), no weight today (not measured, which is fine), a
  sync that's failing or offline. Each with what to do, if anything (connect, upload now,
  check Strava on the server). The server now says when it last heard from Strava
  (`strava.last_synced_at`, `last_event_at` and `webhook` on `GET /home`, its 0.52.0; or
  `GET /strava/account`).
- [ ] **A launch screen with the app's image**: today it's blank (`UILaunchScreen: {}` in
  `project.yml`). Give it the robot from the app icon (`docs/design/app-icon.svg`) on a
  background colour, light and dark, through `UILaunchScreen`'s `UIImageName` and
  `UIColorName` (images in the asset catalog, no storyboard). To decide: the image's size and
  whether it matches the icon's close-up or shows the whole robot; and it should look like
  the first screen that follows, so the app seems to open at once.

### Notifications

- [ ] **Send an activity's notifications again, from its page**: a button on an activity's
  detail page that has the server send that activity's notifications again, for one that was
  missed, dismissed or came before the app was set up. The server has it since its 0.53.0
  ([terminator#69](https://github.com/jzucker2/terminator/pull/69), for
  [terminator#68](https://github.com/jzucker2/terminator/issues/68); merged and deployed):
  `POST /activities/{id}/notify`, `202` with a job (`already_queued` when one is waiting). They're
  the activity's own notifications, not a sample, so their buttons change it, and they count as
  the last one sent of each kind. They go to every phone of the user with a push token, for an
  activity of any age, offering everything its sport gets, even with nothing missing, whatever
  kinds are off and without `notify_new_activities`. Refusals: `422` for a sport without
  notifications (show the button only for runs, workouts and yoga, as the web app's "Send
  notification" does), `409` with no phone that has a push token or a workout with no presets
  for its sport, `503` when the server can't send any, `404` for an activity that isn't the
  user's. The app's side: the button (online only, like a sample), the server's `detail` as its
  message, and the route with these codes in `FakeTerminatorServer`.
- [ ] **Show refused notification actions** on the next launch more prominently than
  Settings › Sync.

### Activities

- [ ] **Filters and totals**: by sport, gear and date, and weekly and monthly totals
  (`/activities/totals`) with Swift Charts.
- [ ] **Map** of an activity's route (`summary_polyline`), with Garmin's attribution.
- [ ] **Page through all activities** rather than the newest 600, fetching older ones as you
  scroll.

### Apple Health

- [ ] **More extensive Apple Health support**: send more of what Health keeps, as the server
  learns to store it (sleep, heart rate and resting heart rate, HRV, VO2 max, workouts with
  their routes, nutrition, mindful minutes), and read back what's useful in the app. To decide
  with the server: which kinds it accepts (its `apple-health.md`), and each kind's permission,
  background delivery and batching here. The items below are parts of it.
- [ ] **Switches for Apple Health sync**, in Settings › Health, gated on Health's permission like
  Notifications is on iOS's: "Connect Apple Health" until asked, a way to Health's settings once
  refused, the switches only once allowed. Health doesn't say whether reading was refused (only
  writing), so "refused" may have to mean "asked, and nothing comes back".
  - **First, an overall switch**: "Sync with Apple Health", on or off. Off, nothing is read or
    sent: the observer queries and their background delivery stop (`disableBackgroundDelivery`)
    and "Send now" is hidden. Turning it back on picks up from the saved anchors, so nothing
    is sent twice or missed. Under it, the upload switches below.
  - **Then, separate switches for background and automatic uploads**, when they're built:
    "Upload automatically" (sends new Health data on its own, whenever the app runs: on opening,
    after a sync, from Health's observers while it's open) and "Upload in the background"
    (lets iOS wake the app to send: Health's background delivery, and any `BGProcessingTask`
    from "Investigate background uploads"). They overlap (background uploads are automatic
    ones too), so to define then: whether background is a choice under automatic, what each
    turns on and off exactly, and what "Send now" does with both off.
  - **Later, a switch per group**: body measurements (weight, waist, body fat, ...), daily
    totals (steps, distance, flights, energy), and activities (workouts) once the app sends
    them, then per kind within each (weight but not body fat). A kind switched off isn't
    read, and isn't asked permission for when Health is connected.
  - Separate from the `healthSync` feature switch (Settings › Developer, set by the server),
    which says whether the feature is there at all; these are the user's choices. Remembered
    on the phone; maybe on the server too, if they should apply to every phone (it would need
    a preference for them). Tested: the switches starting and stopping observers (behind the
    protocol in "Test `HealthSyncService`"), only switched-on kinds read and sent, and the
    section's three states.
- [ ] **Backfill Health history**: send older data on request, in steps of 6 months, 1 year,
  2 years or everything, from Settings › Health. Measurements already go back to the start
  (their first anchored query has no anchor); daily totals go back only seven days, so a
  backfill is mostly theirs, and each new kind's (sleep, heart rate) once the app sends more.
  Sent oldest first in the server's batches (at most 1000 entries an upload, about 200 days of
  every daily kind), with progress shown, resumable after being stopped or going offline, and
  safe to run again (the server replaces a day's totals). Rate-limited on both sides: a pause
  between batches here, honouring 429 and `Retry-After`, and run while charging or in a
  `BGProcessingTask` for "everything". To decide with the server: whether it wants its own
  limit for backfills, and whether to send the range first so it can say how much it'll take.
- [ ] **Investigate background uploads**: whether Health's background delivery (hourly at best,
  per kind) is enough, or a `BGProcessingTask` should also upload when charging, catch up after
  a missed wake, and send large first uploads in pieces. Measure how often iOS really wakes the
  app, how long it may run, and what that costs in battery, then decide what "Upload automatically"
  turns on.
- [ ] **Add measurements by hand** (a waist measured with a tape), queued offline like
  renames, with `POST /apple-health/measurements`. Send the measurement's local id as its
  `client_id` (the server's 0.41.0, [terminator#48](https://github.com/jzucker2/terminator/issues/48)),
  so one sent again after a lost answer isn't stored twice.
- [ ] **Charts** of each measurement over time, and of daily totals with the step goal.
- [ ] **Write by-hand measurements to Health too**, once the app adds them, so they're in
  both places.
- [ ] **Workouts from Health** once the server keeps them (on its roadmap).

### Offline and sync

- [ ] **Home from one request** (`GET /home?tz=`, the server's 0.52.0,
  [terminator#67](https://github.com/jzucker2/terminator/pull/67), merged and deployed): today's steps toward the
  goal and the week's, this week's totals in all and per sport (with `garmin_devices` for
  Garmin's attribution), this week's activities, what needs doing (the last 7 days), the Strava
  account's freshness, current injuries and the workout rotation when it's shown on Home. Sent
  with the phone's time zone (`TimeZone.current.identifier`), so today and this week follow the
  phone's calendar and week start, not the server's `TIMEZONE`. To decide, keeping Home offline
  first: cache the answer (a new `@Model`, so a new schema version and its migration test, after
  "Schema versions that can't go wrong") or keep it in memory and fall back to what Home works
  out from the cache today; and how a change still queued shows on top (an activity renamed
  offline shouldn't jump back in "needs doing"). Needs a `/home` route in
  `FakeTerminatorServer` with its `422` for an unknown time zone. Then Home can show the
  rotation and when Strava was last heard from ("Say what's missing today").
- [ ] **Schema versions that can't go wrong** (major). Seen testing 0.8.0: a phone that ran an
  early 0.7.0 build has a store that no version in `TerminatorMigrationPlan` matches, because
  stored fields were added to `SchemaV5` after that build had saved with it. With a migration
  plan, Core Data must match the store to a known version before it migrates (it won't infer
  from an unknown one), so it fails with "Cannot use staged migration with an unknown model
  version". The app then falls back to a cache in memory, silently: nothing is kept between
  launches, queued changes included, and it happens again on every launch, since nothing moves
  the file. Only deleting and reinstalling the app clears it. To decide:
  - **A rule** (AGENTS.md): once a schema version has been on any phone, a test build included,
    a stored change always gets a new version, never an edit to that one. And a check that
    enforces it (for example a test comparing each frozen version's entity hashes to a recorded
    copy, so editing one fails).
  - **What the app does with a store it can't open**: move it aside and start a new one on disk
    (the cache refills from the server; what was queued in it is lost, but it couldn't be read
    anyway), or keep it and tell the user. Either way, say so in the app and in bug reports
    rather than running from memory without a word.
  - **Until then** (0.8.0): an alert at launch says the saved data couldn't be opened, that
    nothing will be kept, and to delete and reinstall the app (`TerminatorStore.makeAppContainer`).
    Only for a store that matches no version (read from its file's metadata, since SwiftData
    throws the same error for every failure).
  - **A store that's only locked**: a launch in the background before the phone's first unlock
    can't open it either. There's no alert then, but that process keeps running from memory
    after the unlock, so changes made in it are lost. Open the store again once protected data
    is available (`UIApplication.protectedDataDidBecomeAvailableNotification`), or don't start
    a sync until then.
- [ ] **Tests for launching and resuming with no network** (airplane mode, no Wi-Fi). The parts
  are tested on their own: changes queued offline and sent later (`SyncTests`), an unreachable
  server reported as offline without ending the login
  (`APIClientTests.offlineIsReportedAsOfflineAndKeepsTheLogin`), and the server's switches
  holding while it can't be reached. Nothing tests the app as a whole:
  - **Cold launch offline**, logged in, with a cache on disk: the app opens on its tabs (not
    the login screen), shows what's cached, says it's offline, keeps queued changes, and sends
    them once the network is back. An `AppModelTests` case with an on-disk store and the fake
    server offline, then a second launch from the same store; and one UI test launching with
    the fake server offline (a launch argument), kept as stable as AGENTS.md asks.
  - **Resuming offline**: back to the foreground with no network, the refresh (`scenePhase`
    `.active`) fails quietly, nothing is undone, and the network coming back syncs
    (`NetworkMonitor`).
  - **A cache that can't be opened**: see "Schema versions that can't go wrong" above; a
    two-launch test would catch the fallback.
- [ ] **Preferences offline**: queue settings changes (units, notifications) in the outbox
  rather than needing the network.
- [ ] **Incremental pulls** once the server can list what changed since a time (and what was
  deleted), rather than pulling the newest N each time.
- [ ] **Retry with backoff** for changes the server keeps failing (5xx). Today one is given
  up on after five tries; waiting longer between them would spare a struggling server.

### Profile, settings and accounts

- [ ] **Sign up** in the app (`POST /auth/register`, with an invite code when the server needs
  one).
- [ ] **Change password**, and the rest of Settings: units, week start, step goal, name presets.
- [ ] **The workout rotation** in the Profile tab (`GET /rotation`, `GET`/`PUT /rotation/rules`):
  yesterday, today and tomorrow, and pausing workouts (`paused`), which a current injury's page
  could suggest, as the server's web app does. Offline like injuries: rules cached, a change
  queued.
- [ ] **An injury's course** (`GET /injuries/{id}/course`): its check-ins beside each day's
  activities, narrowed to a sport or a preset, as on the server's injury page. Online only
  unless the activities it needs are cached (the newest 600 may not reach back far enough).
- [ ] **Check-in reminders**: a notification asking how a current injury is. The server's
  roadmap has it ("More notifications"); the app would need its category and a Check in action.

### Metrics and logs

- [ ] **MetricKit**: Apple's daily reports of crashes, hangs, launch time, battery and disk
  use, from real phones, at no cost to the app. Collect them and send them with the rest, and
  put the latest crash in bug reports (today a crash is covered only by the logs saved when the
  app last went to the background).
- [ ] **Send bug reports to the server** (a `POST /api/v1/bug-reports` for admins to read),
  beside sharing them, once the server has somewhere to keep them.
- [ ] **OpenTelemetry**, opt-in. [opentelemetry-swift](https://github.com/open-telemetry/opentelemetry-swift)
  (the official SDK, works on iOS) records logs, metrics (sync times, queued changes, upload
  sizes, failures by kind) and traces (a sync, an upload). It sends them over OTLP/HTTP to an
  [OpenTelemetry Collector](https://opentelemetry.io/docs/collector/), which passes logs to
  **Loki**, metrics to **Prometheus** (or Mimir) and traces to **Tempo**, beside the server's
  own metrics. On the phone they're buffered on disk and sent in batches when the app goes to
  the background or in a background refresh, so they cost little battery. No health values,
  names, tokens or locations go in them.
- [ ] **Where to send them**: through the server (a `POST /client-telemetry` that checks the
  login, rate-limits and forwards to the collector), or straight to a collector behind an
  authenticating proxy. Not with a secret built into the app: anything in an app can be pulled
  out of it.

**Can an iOS app push to Loki itself?** Yes, but it shouldn't. Loki's push API is plain HTTP
(`POST /loki/api/v1/push`: JSON of streams, each with labels and timestamped lines), so a small
uploader could batch OSLog lines and post them. There's no maintained iOS Loki client, though,
and the app would have to carry credentials for Loki: anyone with the app could pull them out
and write to (or flood) it. Sending through the Collector or the server, as above, keeps the
credentials there, lets them rate-limit and strip sensitive fields, and Loki 3 takes OTLP
logs directly from the Collector.

### Project

- [ ] **TestFlight builds** for each release, from CI (fastlane or `xcodebuild archive` with an
  App Store Connect API key, signed with the team's certificate in the repo's secrets).
- [ ] **Snapshot tests** of the main screens in light, dark and large text.
- [ ] **Faster app tests in CI**, what's left after 0.8.3. [Testing](testing.md) records where
  the time goes and everything tried so far, with what worked and what didn't; add each new
  attempt there. The simulator's first boot on a fresh runner takes about 4 minutes before any
  test runs, on each runner; booting it early doesn't help on these runners (0.8.2), and a
  fourth shard would go over GitHub's limit of 5 macOS jobs at once. To try, one at a time and
  measured from the job's log:
  - caching the build between runs (DerivedData, keyed on `project.yml`, the package's sources
    and the Xcode version);
  - fewer, longer UI tests (one launch walking several screens), since each launch costs about
    7 seconds, keeping them stable as AGENTS.md asks.
- [ ] **Localization**: the strings are in English only.
- [ ] **A widget** with today's steps and the week's activities.

- [ ] **A docs site**: the app's own docs as a site, like the server's. To decide what's best
  for an iOS project: DocC (Apple's, builds from the code's comments and articles, publishes to
  GitHub Pages, and documents `TerminatorKit`'s API too) or MkDocs, which the server uses (one
  look for both projects). Covers installing, running on a phone, architecture and the roadmap,
  moved from `docs/`.
- [ ] **More badges on the README**, beside CI's: the latest release, the iOS version, Swift
  version, licence, and the docs site once it exists.
- [ ] **Rewrite the README** once the docs site is up: a short page that says what the app is,
  shows it, and links to the site for the rest.
- [ ] **A dev and a prod app, side by side**: two builds with different bundle ids, names and
  icons (a "Dev" badge), so a development build can live on the same phone as the one used
  every day, each with its own login, cache and keychain. How is to be worked out then: a
  build configuration per app (Debug and Release, each with its own id suffix), or separate
  targets or schemes. Everything keyed to the bundle id needs both: the extension's id, the
  app group and keychain group, the URL scheme for pairing, the background task id, and APNs,
  since a push's topic is the bundle id (the server's `APNS_TOPIC` names one app, so it may
  need to know which app a device registered from, or a sandbox and production split).

### Smaller follow-ups

- [ ] **A UI test's launch can still fail on CI** ([Testing](testing.md), "Known flakes"): the
  warm-up's "Timed out while launching" hasn't come back since 0.8.3 (and on iOS 27.2 the first
  launch still takes 43 to 64 seconds, so it's still needed), but 0.8.4's first run had a
  different one: the app launched, and the test runner didn't learn its process for 69 seconds
  and failed the launch ("does not have a process ID"), on an idle machine. Since 0.8.4 a shard
  retries a launch failure once (`scripts/retry-launch-failures.sh`), so these no longer fail CI. Watch
  the shards' warnings: if forgiven retries pass about one run in five, find the cause (each
  costs a few minutes).
- [ ] **A sleep left in the app's unit tests**: `loggingOutDuringAPullLeavesNothingBehind`
  waits 0.4 seconds (`Task.sleep`) after logging out during a pull, where AGENTS.md says to
  await what it waits for. Find what's still finishing then (a write after the pull's answer)
  and await it, or hold it at the fake server's gate.
- [ ] **Show the phone's and the server's time zones** in Settings, perhaps in About, perhaps
  only when they differ (where it goes is still to decide). The server works in its own
  `TIMEZONE`: weekly and monthly periods, check-in dates, and a time sent without an offset
  follow it, so a phone in another zone can see a day's totals split differently than expected.
  The phone's zone is `TimeZone.current`. The server's is `timezone` on `GET /home` asked
  without `tz` (its 0.52.0); with "Home from one request" below, the app sends its own zone and
  the difference matters less (check-in dates and `GET /activities` filters still follow the
  server's).
- [ ] **Measurement and daily total labels from the server's kinds lists**
  (`/apple-health/kinds`, `/apple-health/daily/kinds`), checked by a test as the icons are.
  They agree today; the app's are built in.
- [ ] **Words for notification kinds** to match the server's, once Settings shows them by kind.
- [ ] **Test `HealthSyncService`** behind a small protocol over `HKHealthStore`, so the
  simulator can run it without Health permission: the upload stopped by a log out, running
  steps from workouts, and an upload that fails halfway keeping its anchors.
- [ ] **A test that reproduces the gap between syncs** (a caller arriving as one sync ends and
  its follow-up starts). It's fixed, but `syncsNeverOverlap` only checks the rule under load;
  catching the exact moment needs a hook in `SyncEngine`.
- [ ] **Remove what adding by hand left behind** if it isn't brought back: `MeasurementCreate`
  and `API.addMeasurement`. (`SyncState.pendingCreate` is used again, by injuries and check-ins
  made offline.)
- [ ] **Each injury's check-ins in `GET /injuries`** (an `include` the server would add): today a
  pull fetches the check-ins of each current injury, and of any whose latest changed, one
  request each. Few people have many injuries, but it's a request per current one each sync.
- [ ] **Check-ins deleted on the web from an injury that's over** reach the app only when its
  latest check-in changes, since a pull doesn't fetch those injuries' check-ins otherwise.

## Done

- [x] **The monthly check says when CI has caught up** (0.8.6): once CI's runner has the
  project's Xcode, an issue still saying it's behind (like #18) is flagged to close, in the
  change that moves CI to it. A failed lookup of that issue reads as "couldn't check", not as
  no issue.
- [x] **Staying current with iOS, Xcode and the tools** (0.8.4): AGENTS.md has a checklist for
  each new Xcode, major iOS and pinned tool's release, covering the project, CI and the tests,
  and a rule for CI's Xcode lagging the project's (allowed short term, with an open issue: #18).
  A monthly workflow (`stay-current.yml`, `scripts/check-current.sh`) keeps one issue listing
  what's behind. CI's log names the simulator and iOS version it tested on.
- [x] **One retry when the simulator fails to launch the app** (0.8.4): when every failure in a
  shard is the app not launching, those tests run once more; any other failure fails the shard
  (`scripts/retry-launch-failures.sh`; AGENTS.md has the rule).
- [x] **Quarantining flaky tests** (0.8.4): a test that's flaky (everywhere or only on CI) and
  can't be fixed at once is skipped and listed under Planned's "Quarantined tests", with how
  it fails and what it covered, until its cause is fixed (AGENTS.md has the rule).
- [x] **Three test shards** (0.8.3): the app's tests run on three runners at once (`make
  test-shard SHARD=3`), with the last shard still everything not listed, and notes and a script
  (`scripts/shard-times.sh`) for keeping them balanced. SwiftLint on Linux, to free a macOS
  runner, worked but wasn't worth its parts, so it stays on macOS. [Testing](testing.md) has the
  measurements.
- [x] **Booting the simulator early in CI, tried again and dropped** (0.8.2). Started in the
  background before the tools and the build, it slowed everything else on the runner's few
  cores: Xcode took 5.3 minutes to open the project (normally seconds), and single compile steps
  took 1 to 2 minutes. Both shards ran over 17 minutes without finishing, against about 12
  without it. It lost in 0.4.0 too, so don't try it again without a bigger runner. Building, waiting
  for the boot (`simctl bootstatus`) and testing as three steps was slower too, and a test timed
  out launching; a shard is one `xcodebuild test` again. CI now builds without Xcode's code
  index (no measurable change). The measurements are in [Testing](testing.md).
- [x] **Faster app tests in CI** (0.8.1). Measured first on 0.8.0's run (17 minutes): the
  build took 1.5 minutes, the simulator's first boot 4.6, the unit tests 0.8 and the UI tests
  10. Now the app's tests run on two runners at once (`make test-shard SHARD=1` and `2`, the same
  commands locally), split by UI test class so that anything not listed runs in the second, and
  the UI tests are quicker: those not about logging in start logged in (`-ui-testing-logged-in`,
  through the same login code), animations are off in UI tests, and scrolling a form checks
  that a row exists before asking whether it can be tapped. Locally the UI tests went from 360
  seconds to 270; on CI the app's tests took 12 minutes instead of 17 to 19 (the shards 10.1
  and 12.1 minutes, then evened out by moving `ProfileUITests`). The workflows' actions are on
  their current versions (`actions/checkout` and `actions/upload-artifact` v7, on Node 24), and
  Dependabot opens one grouped pull request a month to keep them so.
- [x] **No crash after tapping a notification's button with the app open** (0.8.0): the
  notification callbacks answered iOS off the main thread, which UIKit asserts on. Seen with a
  sample's button.
- [x] **Says when its saved data can't be opened** (0.8.0): rather than running from memory
  without a word, the app shows an alert at launch saying nothing will be kept and to delete
  and reinstall it. Handling such a store properly is the planned "Schema versions that can't go
  wrong".
- [x] **A switch for each kind of notification** (0.8.0): Settings › Notifications turns a
  run's shoes, a run's name, a workout's preset and a yoga session's name on or off on their own,
  each saying when one was last sent (the server's 0.51.0,
  [terminator#64](https://github.com/jzucker2/terminator/issues/64)). Read from the server as
  Settings shows them, not cached; with an older server there are none.
- [x] **Edit's gear in the server's order** (0.8.0): for a run, gear for runs first; then the
  defaults; each most recently used first, as the server's web app offers it (its
  `gear.for_edit`). Before, shoes always came first, and a run didn't look at "For runs"
  ([#10](https://github.com/jzucker2/terminator-iOS/issues/10)).
- [x] **Sample notifications** (0.8.0): Settings › Notifications › Send a sample sends the
  newest run's, workout's or yoga session's own notifications, every button offered, to try
  them without a new activity (the server's 0.49.0). Its buttons change nothing: they send their
  request as a dry run, and the app says what the server would do, or why it would refuse (the
  server's 0.51.0, [terminator#66](https://github.com/jzucker2/terminator/issues/66)). With no
  such activity the server says so.
- [x] **Waiting changes show on rows** (0.8.0): the not-sent mark is on every list's rows, not
  only an item's page: injuries (one with a check-in waiting too), gear, Profile's Gear row,
  check-ins, activities and measurements.
- [x] **A check-in starts at the last pain** (0.8.0): the slider starts where the injury's last
  scored check-in left it, or at 5, the middle, for its first.
- [x] **Sent again safely** (0.7.0): new injuries and check-ins send their local id as
  `client_id`, and a login sends the install's (`identifierForVendor`), so a request whose answer
  was lost and is sent again finds what the first stored instead of adding a second injury,
  check-in or device (the server's 0.49.0,
  [terminator#61](https://github.com/jzucker2/terminator/pull/61)). AGENTS.md now asks every
  new create to do the same, and `docs/architecture.md` lists each.
- [x] **Activity rows say when** (0.7.0): each row shows its start's day and time, in the
  phone's time zone and clock, beside its moving time; a run's shows its distance too (other
  sports' don't, for now).
- [x] **A Profile tab** (0.7.0), in place of the Settings tab: you (name, email, step goal),
  your injuries, and a row opening your gear, with Settings in its toolbar (units and week start are there). All from the
  cache, so it opens offline.
- [x] **Gear** (0.7.0), a screen opened from Profile: shoes and bikes with their distance and
  use, each kind's default first, with those not in use apart. Make one your default, retire it or mark it for runs (the
  server's `PATCH /gear/{id}`: kept on the server, as Strava's API can't change Strava's
  default), offline through the outbox; refresh one from Strava. An activity's page names its
  gear, and the Edit sheet picks from the cached gear, so offline too.
- [x] **Injuries and check-ins** (0.7.0): add, change and delete injuries (what, where, which
  side, when it started and was over, a note) and check in on them (a pain score from 0 to 10,
  better, the same or worse, a note), all offline: an injury and its check-ins made offline are
  sent in order once the server can be reached. "It's over today" ends one. Home lists current
  injuries, each opening a check-in. Health information: never logged, and bug reports and
  refusals say only what kind of change it was.
- [x] **What needs doing, per activity, on Home** (0.6.0): each activity from the last week
  that's missing something, as the server says (`missing`, its 0.47.0: a run's shoes and
  name, a workout's preset, yoga's name), with what it needs. Tapping one opens what fixes it
  (Edit for shoes, Rename for the rest). A rename made here clears it at once; shoes clear with
  the server's answer, since the default ones still count as missing. The Rename
  sheet offers the user's presets for that sport (`GET /users/me/name-presets`), and a name
  typed that's a preset is sent as one. The detail view says what's missing too.
- [x] **View on Strava** (0.6.0): on each activity's detail view, in Strava's words and orange,
  opening it in the Strava app or on its site; also in a row's context menu.
- [x] **Highlight today** (0.6.0): today's activities, measurements and daily totals are tinted,
  and say "Today" in place of their date, so it's never by colour alone.
- [x] **A Home tab** (0.5.0): the first tab, with today's steps toward the goal, this week's
  activities and totals per sport (the week starting on the user's `week_start`), the changes
  waiting or refused, and when the last sync and Health upload were. Worked out from the cache,
  so it opens at once and offline; an activity opens on the Activities tab. What each activity
  is missing followed in 0.6.0.
- [x] **The server web app's icons and words** (0.5.0): its own line icons, in the asset
  catalog, for sport types, gear kinds and its default name presets, with a workout named like a
  preset showing the preset's icon; and sport types written as it writes them ("Trail Run").
  Built in, for speed and offline, with a test holding the server's tables. A sport type the app
  doesn't know gets the generic icon and its spaced name, as on the web.
- [x] **A new app icon** (0.5.0): a close-up of the server web app's robot, centred on its
  glowing eye, with dark and tinted appearances (`docs/design/app-icon.svg`).
- [x] **The server's feature switches** (0.4.0): the app reads `GET /client-config` (the
  server's 0.46.0) with each refresh, as defaults for the switches in Settings › Developer, so
  a feature can be turned off for everyone without a release. A switch set on the phone still
  wins, and Developer settings say where each value comes from, with a button to go back to
  the server's. What the server said last holds while it can't be reached, and is forgotten at
  log out. A server from before 0.46.0 answers 404, and the app's defaults apply.
- [x] **The app tells the server which payload version it reads** (0.4.0):
  `push_payload_version` (2) with the device at login and pairing, and again with
  `PATCH /devices/current` whenever iOS hands out the push token, so the server holds a newer
  version back from phones still on this app (its 0.46.0).
- [x] **Names tidied as the server's 0.46.0 does** (0.4.0): control characters dropped, and
  invisible characters (zero-width spaces, byte-order marks, bidi marks) trimmed from the ends,
  so a name with nothing visible is refused like a blank one; zero-width joiners and a flag's
  tag characters inside are kept. Tested against the server's own `names.tidy` answers.
- [x] **New names tidied and checked as the server does** (0.4.0): every rename (the
  Rename sheet, a name typed into a notification, a preset) loses its padding and runs of
  spaces and line breaks before it's queued, and a blank or too long one is refused, so the
  outbox never holds one the server would refuse (`ActivityName`).
- [x] **Pinned tools in CI, and two speed-ups tried** (0.4.0): SwiftLint and XcodeGen are
  installed at pinned versions, checked against their checksums (as `make tools` does
  locally). Booting the simulator early, beside the build, and running the UI tests on two
  simulator clones were tried and measured on GitHub's runner: the app job took 28 minutes
  instead of 16. The early boot slowed the build and tool installs as much as it saved
  (generating the project went from 0 to 76 seconds), and the UI tests took 17 minutes on two
  clones instead of 7.5 on one, each clone booting fresh on few cores. Both were taken out of
  CI; parallel UI tests stay as `make test-ui PARALLEL=1`, faster on a Mac. Worth trying
  again on a larger runner.
- [x] **Tested against the server's own example notifications** (0.4.0): its docs' payloads,
  as they are, in `ServerPayloadTests`.
- [x] **Docs-only changes skip the app's CI job** (0.3.0): a pull request whose changes since
  its last passing commit are only Markdown and `docs/` skips the 15-minute build and tests.
- [x] **Confirm before logging out, logging out everywhere or deleting the account** (0.3.0):
  alerts with Cancel and a destructive button; deleting asks once more after the password.
- [x] **iOS 27 and later only** (0.3.0): the newest SDK, off what it deprecates (background
  refresh's async `submitTaskRequest`), and CI on Xcode 27.
- [x] **Notification settings follow iOS's permission** (0.3.0): Settings › Notifications shows
  "Allow notifications" until asked, a link to iOS Settings once refused, and the switches only
  once notifications are allowed. It reads the permission again on returning to the app.
- [x] **Log in with a QR code** (0.3.0): scan the code on the server's Settings › Logins (in the
  app, or with the Camera app, which opens its `terminator://pair` link), or type the code shown
  under it, instead of a password (`POST /auth/device-pair`, the server's 0.40.0).
- [x] **Pick shoes or a preset from a notification** (0.3.0): for the server's payload version
  2 (its 0.43.0), where a run gets two notifications, its shoes and its name. A Notification
  Content Extension builds the shoes and a workout's name presets from the payload; a run's
  name and yoga's have a Rename text action. The app handles the taps through the outbox, so the
  extension needs no login or app group, and it clears a run's other notification once its
  part is given some other way.
- [x] **Edit an activity** (0.3.0): its sport type, gear, description, commute and trainer, on
  Strava (`PATCH /activities/{id}`), through the outbox like renames. Edits made offline merge,
  so each change is sent. The cache's schema moved to V2, migrating V1 stores.
- [x] **About and Report a bug** (0.2.0): Settings › About shows the app's version, build and
  git commit, the server's version (`GET /version`), and links to the release notes, roadmap and
  code. Report a bug (in Settings, and on the login screen) collects what you write, the
  versions, the sync state, settings and the logs of this launch and the one before, shows it
  all, and shares it as a text file.
- [x] **Releases and repo safety** (0.1.0): a GitHub release with notes from every merge to
  `master` (`make bump`), secret scanning (gitleaks, before each commit and in CI), and git
  hooks that refuse commits and pushes to `master`.
- [x] **Logs** (0.1.0): OSLog by area (`app`, `sync`, `health`, `push`), with verbose logging
  switchable in Settings › Developer. Read it in Console.app or with
  `log stream --predicate 'subsystem == "terminator"'`.
- [x] **Developer settings** (0.1.0): feature switches, refreshing the login tokens, resetting
  local data, switching server.
- [x] **Push notifications** (0.1.0): new runs, workouts and yoga from the server; rename one
  from its notification, or tap to open it; a test notification in Settings.
- [x] **Apple Health** (0.1.0): weight, body measurements and daily totals (with running steps
  from workouts), only what's new or deleted each time, in the background as Health gets them.
- [x] **Offline mode** (0.1.0): a SwiftData cache, with renames and deletes queued in an
  outbox and sent in order; deletes both ways; refused changes undone and reported.
- [x] **Activities** (0.1.0): search, stats, renaming (here or on Strava too); a split view on
  iPad.
- [x] **Logging in and out** (0.1.0) as a phone device: tokens refreshed on their own and kept
  in the keychain, log out everywhere, delete the account, any server.

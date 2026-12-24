# Roadmap

What's planned, then what's done. **Planned** is grouped by area, each roughly in order of
priority; **Done** is newest release first, each with the release it shipped in.

## Planned

### Quarantined tests

Flaky tests disabled until they're fixed (AGENTS.md, "UI tests must not be flaky"): each with
where it fails, how, since when, and what it covered. None at the moment.

### Look and feel

- [ ] **Go over the activity's page** (`ActivityDetailView`) on a small phone and an iPad: the
  header, the stat grid, the gear row, and how they read there. (0.10.0 fixed its two known
  causes, the icon that grew to fill the page and the sport's icon shown over a preset's; it
  now looks right on an iPhone 18 Pro.)
- [ ] **Clean up the UI throughout**: consistent spacing, headers and empty states, current
  SwiftUI styles, and the same look on iPhone and iPad.
- [ ] **Toggles and filters on lists** (activities, measurements, devices): show or hide kinds,
  sort, and filter, remembered between launches. Activities has a filter (0.21.0), remembered
  since 0.46.0, but can't sort; measurements and devices have neither.

### Widgets

- [ ] **Configurable, fully developed widgets**: today there's one (0.34.0), with today's steps
  and the week's activities, in small and medium and on the Lock Screen (circular and
  rectangular), and only its sports can be chosen (0.35.0). To build, as steps of their own:
  - **More to show**, as a gallery of widgets or one that's told what to show in Edit Widget: steps
    (today, the week, against the goal), the week's activities against last week's, the last
    activity, the workout rotation's today and tomorrow, a measurement with its change and goal,
    a current injury's pain and check-in, and what needs doing.
  - **More settings in Edit Widget**: which measurement, which figures (count, distance, time), and
    the period (this week, the last 4 weeks).
  - **Every size**: large, extra large on iPad, and the inline Lock Screen one, each laid out for
    its size, with small charts where they fit, in tinted and clear Home Screens and StandBy.
  - **Taps that open what's shown** (the activity, Health, the injury), not only Home, and buttons
    where they save opening the app (check in, name an activity), queued like any change.

  To decide: one configurable widget or several (each `kind` stays for good once it's on a phone,
  so the one there now must keep working), what goes in the snapshot (`WidgetSnapshot`; the widget
  never calls the server or opens the store, so a button needs a way to queue its change), and
  whether health values (a weight, an injury) show on a locked phone. Nothing needed from the
  server: it's all in the cache.

### Exercises and yoga poses

- [ ] **Log a workout as you go**: tick off each set as it's done, with a rest timer. The biggest of
  these. To decide before starting (what's suggested isn't decided):
  - **The rest timer with the phone locked**: a Live Activity (suggested), a notification when the rest
    ends, or only in the app.
  - **How long rests are**: one setting for every exercise, changed during a workout if need be (suggested
    to start with), or one for each exercise.
  - **One that isn't finished**: kept on the phone until it's finished or discarded, also when the app is
    closed, with nothing sent before then (suggested). Keeping it may need a new schema version, whose
    options are to be gone over first.
- [ ] **Pictures of exercises and poses**, once the server has them (on its roadmap: users' own
  first). To decide then: how many to keep on the phone for offline.
- [ ] **Instructions for the built-in exercises**, once the server has them (on its roadmap); poses
  have theirs already. Each one's credit has to show with it.
- [ ] **Exercises in "Open in the app" and "Open on the server"**, once the server has the links' cases
  (`tests/app_link_cases.json`).

### Activities

- [ ] **Revisit: Home's last weeks from the cache or from `GET /home`** (decided for 0.28.0: the
  cache). Home works out this week against last and the 8 weeks' charts from cached activities,
  as it does the week, so they show offline and with changes still queued, from one source. The
  server's 0.72.0 sends the same sums in `GET /home` (`recent_weeks`, `recent_garmin_devices`),
  which the app doesn't read. Reasons to switch: matching the web app exactly (its week is in
  the server's time zone, the phone's in its own; it groups by `sport_groups` as they are on the
  server that day), or a cache that no longer holds 8 weeks (a pull brings the newest 600
  activities, and older ones come only once the list has scrolled to them, so only at about ten
  a day). Switching would mean decoding
  both, saving them with `CachedHome` (a new schema version), and adding them to the server's
  `tests/test_mobile_app.py`; queued changes would then show only after the next pull.
- [ ] **Home's "needs doing" beyond the cache**: `missing=` on `GET /activities` (the
  server's 0.50.0) for activities older than the phone keeps, which Home's list can't see now.
  Asked for on the server's roadmap ("The iOS app"). To decide: how far back to ask, and
  whether it's online only or kept in the cache.

### Apple Health

- [ ] **More extensive Apple Health support**: send more of what Health keeps, as the server
  learns to store it (sleep, heart rate and resting heart rate, HRV, VO2 max, workouts with
  their routes, nutrition, mindful minutes), and read back what's useful in the app. To decide
  with the server: which kinds it accepts (its `apple-health.md`), and each kind's permission,
  background delivery and batching here. The items below are parts of it.
- [ ] **Investigate background uploads**: whether Health's background delivery (hourly at best,
  per kind) is enough, or a `BGProcessingTask` should also upload when charging, catch up after
  a missed wake, and send large first uploads in pieces. Measure how often iOS really wakes the
  app, how long it may run, and what that costs in battery, then decide whether "Upload in the
  background" (0.30.0, HealthKit's background delivery and the background refresh) should turn
  more on.
- [ ] **Write by-hand measurements to Health too** (the app adds them since 0.46.0), so they're in
  both places. To decide: HealthKit's permission to write, and how one written there and then read
  back by the Health sync isn't stored on the server twice.
- [ ] **Workouts from Health** once the server keeps them (on its roadmap, "Apple Health workouts",
  with how they're counted beside Strava's still to decide there).

### Offline and sync

- [ ] **Tests for launching and resuming with no network**, what's left after 0.46.0, which
  tests the app as a whole launched offline from an earlier launch's cache, and refreshed
  offline (`AppModelTests+Offline`):
  - **A UI test launching with the fake server offline** (a launch argument, and a cache on disk
    from an earlier launch), kept as stable as AGENTS.md asks, if the unit tests turn out not to
    be enough.
  - **A cache that can't be opened**: handled since 0.9.0 (start over, or wait for the
    unlock); a UI test of two launches, the first leaving a store no version matches, would
    check the alert and Start Over through the screens.
- [ ] **Prune the cache on its own** (0.46.0 does it by hand, Settings › Sync › Saved data): drop
  what's older than a sync keeps without being asked, say what hasn't been looked at for a few
  months, at launch or after a sync. To decide: whether it's worth it once people have seen how
  big their saved data gets, and how old is old, since what's dropped no longer shows offline.

### Profile, settings and accounts

### Metrics and logs

- [ ] **MetricKit, what's left** ([terminator#120](https://github.com/jzucker2/terminator/issues/120)):
  the app sends crashes and hangs with `source: "crash_report"` (0.39.0), which the server's
  0.85.0 counts apart with limits of its own, at most its 10 a day (0.40.0). Left: **the daily
  figures** only go in bug reports until the server has somewhere for them (the telemetry item
  below).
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

- [ ] **Go through `GET /labels`**, never done yet (the route is the server's 0.60.0; gear's
  `sport_types` its 0.90.0): go through every list it sends
  (`sports`, `gear_kinds` with their `sport_types`, `presets`, `sport_groups`,
  `notification_kinds`, `generic_icon`) against what the app has built in, and see what else
  should use it. Today the app never calls it: `ServerIconTests` holds copies of the icon tables,
  the sport groups and, from 0.45.0, which sports take which gear, and `ServerWordingTests` the
  notification kinds' labels (which agree with Settings' since the server took the app's two,
  [terminator#80](https://github.com/jzucker2/terminator/issues/80), in its 0.61.0). To decide:
  keep copying its lists into tests, or read it at launch (cached) so new words and tables arrive
  without a release; and which of the app's own lists (`SportType.runs`, the gear labels, the
  presets' icons) should come from it. Update AGENTS.md's rules on what to copy (the list of
  server files in "Sources of truth") to match whatever's decided. Measurement and daily total
  labels are its `/apple-health/kinds` and `/apple-health/daily/kinds`, which agree with the
  app's today.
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
- [ ] **A dev and a prod app, side by side**: two builds with different bundle ids, names and
  icons (a "Dev" badge), so a development build can live on the same phone as the one used
  every day, each with its own login, cache and keychain. How is to be worked out then: a
  build configuration per app (Debug and Release, each with its own id suffix), or separate
  targets or schemes. Everything keyed to the bundle id needs both: the extension's id, the
  app group and keychain group, the URL scheme for pairing, the background task id, and APNs,
  since a push's topic is the bundle id (the server's `APNS_TOPIC` names one app, so it may
  need to know which app a device registered from, or a sandbox and production split).

### Smaller follow-ups

- [ ] **`TerminatorKit`'s API reference** (from 0.36.0), maybe: DocC's, beside the Sphinx pages.
  To decide: whether it's worth it for a package only this app uses, and how the site would host
  it (DocC builds a static site of its own, which `docs.yml` would build and copy in).
- [ ] **Try the Health backfill's background task on a phone** (0.30.0): its
  `BGContinuedProcessingTask` hasn't been tried on one yet; the tests cover the backfill itself,
  which runs the same with or without it. Check on a phone that iOS shows its progress, that it goes on after
  leaving the app, and that cancelling it in iOS's UI stops it with "Continue" left in Settings.
  If iOS refuses it for want of a background mode, add the one it asks for in `project.yml`.
- [ ] **Activities' filters and search reach only the cache** (0.29.0): older activities come
  into the list as it scrolls, so a filter or a search shows what's cached, and the list's last
  row reads older pages while it's on screen (all of them, when few match, or none do since 0.46.0; only as
  far back as the filter's dates). The server's
  `GET /activities` takes the same filters: a filtered list could ask it for matches instead.

- [ ] **Days uploaded under another calendar** (0.25.0): before 0.25.0 a phone set to a
  Buddhist or Japanese calendar uploaded Health's days under that calendar's year ("2569-12-17",
  "0008-12-17"), and the server stored them as ordinary days. 0.25.0 uploads Gregorian days, but
  can't repair those already stored (it can't tell which they are), and now shows them as days far
  ahead or far back, beside the same days sent again. The cleanup, and refusing such days from
  now on, is the server's: terminator#94. Nothing for the app to do unless the server asks it to
  send older days again.
- [ ] **Home's rotation after a change to the rules** (0.12.0): Home's yesterday, today and
  tomorrow come from `GET /home`, so a change made offline shows on Profile at once but on Home
  only once it's sent and the next pull brings Home's. Could Home hide the rotation while a
  change is queued, or say it's out of date? Nothing's wrong meanwhile, only behind.
- [ ] **A UI test's launch can still fail on CI** ([Testing](testing.md), "Known flakes"): the
  warm-up's "Timed out while launching" hasn't come back since 0.8.3 (and on iOS 27.2 the first
  launch still takes 43 to 64 seconds, so it's still needed), but 0.8.4's first run had a
  different one: the app launched, and the test runner didn't learn its process for 69 seconds
  and failed the launch ("does not have a process ID"), on an idle machine. Since 0.8.4 a shard
  retries a launch failure once (`scripts/retry-launch-failures.sh`), so these no longer fail CI. Watch
  the shards' warnings: if forgiven retries pass about one run in five, find the cause (each
  costs a few minutes).
- [ ] **Test running steps from workouts**: `HealthKitSource.dailyTotals` (the steps inside
  each running workout, 0 on days without a run) is HealthKit's side, so it isn't covered by
  `HealthSyncTests`; it would need HealthKit's own data, on a simulator with Health permission.
- [ ] **A test that reproduces the gap between syncs** (a caller arriving as one sync ends and
  its follow-up starts). It's fixed, but `syncsNeverOverlap` only checks the rule under load;
  catching the exact moment needs a hook in `SyncEngine`.

## Done

- [x] **Look through past workouts off the main thread** (0.51.1): a workout's form looks for those to start from
  and each exercise's last sets in the background, stops when others are asked for, and looks again only when it
  has read workouts from the server. Not timed on a phone. Also, several exercises found to be deleted at once
  are marked in one pass over the workouts, not one each: on a Mac, 8 with 500 workouts take 0.11 seconds, from 0.91.
- [x] **Settings keeps the app busy as it opens** (0.49.1): on CI, the app was sometimes busy for about five
  minutes after the tap that opens Settings. How it's opened was the likely cause, and ten runs since
  the change have had no such stall ([Testing](testing.md), "Known flakes").
- [x] **Start a workout from last time** (0.51.0): a new workout can be filled in from a past one, the latest
  of each name ("Start from last time", under the routines, or "Do it again" on a workout's page), and
  each exercise added offers the sets it was last done with, to fill in with a tap. Nothing is filled in
  unasked. Notes stay behind, since they were about that day, and exercises deleted since are left out and named. It
  goes by the workouts this phone has read, so it works offline.
- [x] **Attach from the activity's page** (0.51.0): an activity without a workout offers that day's workouts
  that have no activity, beside "Log exercises and sets".
- [x] **Attach a workout to an activity** (0.50.0): a workout logged on its own can be given its activity,
  when it's logged or later: the form offers that day's activities that have no workout yet, and
  "None" takes it off again. It works offline, and changes to what's attached reach the server in the
  order they were made, so an activity passed from one workout to another isn't refused.
- [x] **Settings redrawing without end: the rest of it** (0.49.1): SwiftUI took Settings for a new view each time it
  looked at it, so it was drawn twice as it opened, and could have gone on. It's now opened
  behind a view that holds nothing, and is drawn once, even with the query that made it loop in 0.48.0
  put back. An injury's page and gear's, opened the same way from a reminder or a link, too. Two lint
  rules and the compiler keep queries off such screens. It's also the likely cause of CI's five-minute stalls opening
  Settings ([Testing](testing.md), "Known flakes").
- [x] **A second tap on Save never does it twice** (0.49.1): two quick taps could add an injury, a
  check-in or a measurement twice. Each form now makes its id once and the store adds it once, as for
  exercises, workouts and routines. Every other button that starts something was gone through: a second
  tap on "Look up missing", a test notification, changing the password, logging in with a typed code,
  sending a bug report or refreshing gear now does nothing until the first is done.
- [x] **Exercises, workouts and routines with each sync** (0.49.0;
  [#90](https://github.com/jzucker2/terminator-iOS/issues/90)): what's changed on the web or another
  phone comes with the next sync, so these screens open at once, offline too, instead of reading them
  each time. The exercise library is still read only once it's needed. The oldest server supported is now
  0.96.0.
- [x] **What you delete stays deleted when an answer was lost** (0.49.0): something added here,
  stored by the server without the app hearing back, then deleted here, came back with the next sync.
  Now the delete reaches the server too, for measurements, injuries, check-ins, exercises, workouts
  and routines.
- [x] **Routines** (0.49.0; [#87](https://github.com/jzucker2/terminator-iOS/issues/87),
  [#88](https://github.com/jzucker2/terminator-iOS/issues/88)): Routines, from Profile, has the
  server's built-in ones and the user's own, added, changed, copied and deleted offline. A workout
  starts filled in from one, and a workout can be saved as one. Each name preset can have a routine, picked in the
  rotation's editor: Home offers to start today's, and logging exercises for an activity with that name
  fills it in.
- [x] **Workout totals and each exercise's progress** (0.49.0;
  [#86](https://github.com/jzucker2/terminator-iOS/issues/86)): Totals, from Workouts, adds them up by
  week, month or year, muscle and exercise, and an exercise's page has its best sets and a chart.
  Both are worked out by the server, so they need the network.
- [x] **Log workouts: exercises with their sets, for an activity or on their own** (0.48.0;
  [#84](https://github.com/jzucker2/terminator-iOS/issues/84)): from an activity's page, which then
  shows it, or from Profile › Workouts, with exercises and poses picked from the library, each set's
  reps, weight (in the user's units) and seconds, and notes. Adding, changing and deleting work
  offline. One the server refuses is kept on the phone with why, to put right and save again. The
  oldest server supported is now 0.92.0.
- [x] **Browse the exercise library, change it and add your own** (0.47.0;
  [#83](https://github.com/jzucker2/terminator-iOS/issues/83)): Exercises, from Profile, has the
  server's 897 exercises and 290 yoga poses, searched and filtered on the phone, each with a page and
  the credit the poses' licence asks for. Adding, changing, deleting and "Undo my changes" work
  offline. The library is read when the screen first opens and again after a server update. The oldest
  server supported is now 0.91.0. The words are copied from `GET /labels` into tests, as the others are.
- [x] **Add measurements by hand** (0.46.0): + on Health adds a weight, waist, body fat, lean mass,
  BMI or height, in the user's units, at any time up to now. It shows at once and is queued
  offline like the rest, with its local id as its `client_id` (the server's 0.41.0,
  [terminator#48](https://github.com/jzucker2/terminator/issues/48)), so one sent again after a
  lost answer isn't stored twice. The server's ranges are checked as it's saved, and a bug report
  hides the numbers in a refusal, which quotes the value.
- [x] **Clear or prune the cache** (0.46.0): Settings › Sync › Saved data shows how much is saved
  and how big it is, and "Free up space" removes what's older than a full pull keeps (the newest 600
  activities, 500 measurements with at least 60 of each kind, and 366 days). By hand only. Never
  removed: anything with a change still queued, injuries and check-ins. What's removed is read from
  the server again as the list scrolls or a chart shows "All".
- [x] **Activities' filter remembered** (0.46.0): the sports, gear and dates picked are there at
  the next launch, until log out.
- [x] **Launching and resuming with no network, tested** (0.46.0): the whole app launched offline
  from an earlier launch's cache (it stays logged in, shows what's saved, and sends its queued change
  once back online), and refreshed offline with nothing undone.
- [x] **Home's UI test no longer fails on a Tuesday** (0.46.0): it waited for a row the list
  hadn't made, depending on how much of the week had gone ([Testing](testing.md), "Known flakes").
- [x] **The quick menu offers gear only for sports done in it** (0.45.0): an activity's quick
  menu offered every pair of shoes for any sport, a workout or yoga too. It now offers shoes for
  runs, walks and hikes, bikes for rides ("Bikes"), and nothing for the rest; Edit still offers
  all gear, as the server's edit form does. Which sport types each kind is for is the server's
  (its 0.90.0, each gear kind's `sport_types` in `GET /labels`, asked for in
  [terminator#131](https://github.com/jzucker2/terminator/issues/131)), copied into
  `SportType.gearSports` and checked in `ServerIconTests`, so Handcycle and Velomobile are rides.
- [x] **The test shards rebalanced for shard 3** (0.45.0): `QuietDayUITests` moved to shard 2, as
  shard 3 passed 5 minutes on two of 0.44.0's three runs (up to 6.9, most of it the unit tests on a
  slow runner) and is where new tests land; from the class times, each shard about 4.5 to 5.5
  minutes now, apart from that slow run ([Testing](testing.md)).
- [x] **The test shards rebalanced again** (0.44.0): `HomeUITests` moved to shard 1, as shard 2's
  testing passed 5 minutes on all three of 0.43.0's runs (up to 6.8) while shard 1 took 3.5 to
  3.9; its first two runs took 5.7, 4.8, 4.9 and 4.5, 4.2, 5.7 minutes, so shard 2 is under 5
  on both ([Testing](testing.md)).
- [x] **Name presets offline** (0.43.0): the presets are kept in the cache (SchemaV17), pulled
  with each sync, so renaming, the context menu, the rotation's editor and an injury's course
  offer them offline too. A change to a sport's names shows at once and waits in the outbox, one
  per sport (a later change to the sport replaces it), sent as the server's `PUT` or `DELETE
  /users/me/name-presets/{sport}`; a refused one puts that sport's back and says so in the sync
  banner, and Settings says when one isn't sent yet. Going back to the defaults stays online,
  since only the server knows them, and waits until what's queued is sent. "Needs a name" comes
  right with the pull after a change is sent, as before.
- [x] **Look up missing: say when it's done** (0.43.0): once the press's job has queued the
  lookups, Settings follows them (`GET /activities/conditions/lookup-missing`, the server's
  0.88.0, asked for in [terminator#127](https://github.com/jzucker2/terminator/issues/127) and
  added by its #128; issue #78): how many have run so far, then, once done, what they found,
  weather and air quality apart, and how many gave up after retries. It asks every 5 seconds,
  as the server allows, for up to 10 minutes, then says to look back later. Opening Settings
  picks up lookups still under way from a press before the app opened. Decided: a line in
  Settings, no notification. The oldest supported server is now **0.88.0**.
- [x] **Suggest pausing workouts from an injury's page** (0.43.0): a current injury's page, with
  a rotation set up, has the server's web app's line and a button that opens the rotation's
  editor at its pause switches. Decided: no suggestion by body part, as the web app makes none.
- [x] **Look up missing: say what it queued** (0.43.0): Settings follows the lookup's job
  (`GET /jobs/{id}`) and says what it queued, from its `result`: how many activities were
  missing some, the lookups queued, the older ones left for a later hour, and those tried in
  the last 30 days that found nothing. Kept on the model, so leaving Settings doesn't lose it.
  Then what the lookups found ("Look up missing: say when it's done").

- [x] **Conditions in the activity lists or Home** (0.42.0): the rows in Activities and Home's
  week show the server's conditions summary (`conditions_summary`, its 0.87.0,
  jzucker2/terminator#125 and #126): the temperature and weather in words, and the AQI with its category and colour, with
  the source's credit under them in the server's words. Kept on the cached activity (SchemaV16),
  from every pull; the first after updating is a full one, to fill them (issue #74).
- [x] **The test shards rebalanced again** (0.42.0): `InjuryUITests` moved to shard 2, as shard 1
  passed 5 minutes on three runs in a row; the app's tests build without concurrency warnings.
- [x] **Map** of an activity's route (0.41.0): its page shows the route (`summary_polyline`, on every
  activity the server sends) on Apple's map, or as its outline alone, north up, as the server's
  web app draws it (`RoutePolyline` decodes it as the web app's `decode_polyline` does), with
  its start and finish and the Garmin device's attribution. Kept with the activity (SchemaV15),
  so offline the outline shows; the changes cursor's key moved to `changesCursors.v5`, so the
  first pull after it is a full one and the cached activities get their routes.
- [x] **The docs site's loose ends** (0.41.0), all but DocC, which stays planned: the README
  and the Features page show the app, taken by `make screenshots` (`ScreenshotUITests`, skipped
  unless that runs it) from the simulator with the fake server's made-up data; AGENTS.md says to
  take them again when a screen they show changes. The server's docs link this site (jzucker2/terminator#111, closed).
- [x] **Totals by name preset** (0.41.0): Totals splits by name preset as well as by sport
  (`by_preset`, the server's 0.14.0), one at a time as the server takes them, and says that
  activities not named with a preset are left out, as the server leaves them out of the totals.
- [x] **Weather and air quality from every source** (0.40.0, #67): an activity's page shows
  "Conditions at the start" as the web app does, each source the server asked (the National
  Weather Service and AirNow's observations, Open-Meteo's models) in its own block with a heading
  when there's more than one, the AQI with its category in words and the EPA's colour, and each
  source's credit (Open-Meteo.com under CC BY 4.0 with its link, CAMS for its air quality, and
  AirNow's preliminary data). Read when the page opens (`GET /activities/{id}/conditions`, the
  server's 0.84.0) and kept on the activity (SchemaV14), so it shows offline. Settings' new
  **Weather and air quality** has the three switches (`look_up_weather`, `look_up_air_quality`,
  `look_up_open_meteo`), changed offline through the outbox, shown only for the sources the
  server has set up and saying when one's off for now (`conditions` in `GET /client-config`, the
  server's 0.86.0), and **Look up missing** (`POST /activities/conditions/lookup-missing`) with
  how far back each source reaches. The oldest supported server is now **0.86.0**: with it go
  Records' fallbacks for 0.77.0 servers (the 404's "needs a newer server", and working out its
  years), and crash reports go from 3 a day to the server's 10.
- [x] **Crash and performance reports from iOS (MetricKit)** (0.39.0): the app listens to iOS
  27's `MetricManager` for crashes, hangs, CPU and disk exceptions and slow launches, and each
  day's figures, and keeps them on the phone (`DiagnosticsStore`). Every bug report gets a
  "Crashes and performance (from iOS)" section and the latest crash's whole report (its
  exception, signal and each thread's frames). Settings' new **Send crash reports** (off until
  turned on) sends each new crash or hang through `POST /bug-reports` with `source:
  "crash_report"` (the server's 0.85.0, #70: Admin marks them, and they have limits of their
  own), a `signature` saying which crash it is (the server's 0.86.0, #71,
  [terminator#123](https://github.com/jzucker2/terminator/pull/123): Admin shows repeats as one,
  and the fake server checks one by its rules), a `client_id` from the report so a retry stores
  it once, no logs, and at most 3 a day. What's left is under "Metrics and logs".
- [x] **No export question for each upload** (0.38.1): the app's Info.plist says it uses only
  exempt encryption (HTTPS and Apple's own, `ITSAppUsesNonExemptEncryption`), so App Store
  Connect no longer asks about it for each TestFlight build.
- [x] **Invite someone from the app, and the docs on signing up** (0.38.0): the server's admins
  get Settings › Invite someone, which makes an invite (`POST /admin/invites`, the server's
  defaults) and shows its QR code, its code and a Share button that sends the link and code.
  Listing and withdrawing invites stay on the server's Admin. Each invite sends the app's own id
  (`client_id`, the server's 0.82.0, asked for in jzucker2/terminator#114), so an answer lost
  on the way is sent again and gets the same invite. The oldest supported server goes
  up to 0.76.0, so the app reads invites' `link`; with it go the fallbacks for older servers
  (`GET /auth/signups`' 404, a `GET /client-config` without `web_app`). Getting started's "Get
  an account" says what the login screen offers for each of the server's sign-up modes, how to
  invite someone, and the three ways to open an invite, linking the server's pages on accounts
  and invites.
- [x] **The docs from the app** (0.37.0): Settings › Developer has a Docs section linking this
  app's docs site and the server's, opened in Safari; About's "Roadmap" opens the site's roadmap
  page rather than the Markdown file on GitHub. The addresses are in `AppInfo` with the repo's,
  and `AppInfoTests` holds them.
- [x] **A docs site, a shorter README and more badges** (0.36.0): `docs/` is now a site,
  <https://jzucker2.github.io/terminator-iOS/>, built with Sphinx, MyST and Furo as the server's
  is, so the two read alike, and published on each merge to master (`docs.yml`); CI's Docs job
  builds it on every pull request. The README's long sections became its Features, Getting
  started and Development pages (with the oldest server, wrongly 0.71.0 there, now 0.73.0), and
  the README is a summary, a quick start and links, with badges for CI, the docs, the latest
  release, iOS, Swift, Xcode, the oldest server and the licence. The app is MIT licensed, as the
  server is (`LICENSE`). The site's sidebar links the server's docs.
- [x] **The widget's sports** (0.35.0): Edit Widget chooses which sports it shows (Running, the
  common sports, any other done); none chosen, every sport of the week, as before. With some, the
  week's count and totals are only theirs, and each shows even with nothing this week.
- [x] **A Developer setting to break the saved data, for testing Start Over on a phone**
  (0.35.0; 0.9.0's recovery): Settings › Developer › Break saved data asks, then the next launch
  replaces the store with one no version matches, before opening it, once; the real alert shows.
  Refused while changes wait to be sent, when asked and again at the launch (one queued after
  asking stops it), so it can't lose one. It can't test the wait for the
  unlock, which needs iOS's own file protection.
- [x] **A widget** (0.34.0): today's steps toward the goal and this week's activities, on the
  Home Screen (small: the steps and the week's count; medium: each sport's too) and the Lock
  Screen (a ring of the steps, or a line of each). It shows what Home works out, from a snapshot
  the app writes to their app group after each sync and as it goes to the background; it never
  calls the server, and asks to open the app when logged out. A tap opens Home.
- [x] **Records** (0.33.0, #60; the server's 0.77.0 and 0.78.0): your fastest three efforts at
  each distance, all time or in a year (`GET /activities/records`; the years the server's
  `years` lists, from 0.78.0, or back to the oldest run the phone knows of from 0.77.0, which
  doesn't send them), from Activities' toolbar beside
  Totals, from Profile, and from "Your records" under a run's best efforts. Each effort shows its
  place, time, pace, run, date and Garmin's attribution, and opens its run behind Records (read
  from the server first when it's older than the cache). It counts the runs without full details
  (`runs_without_details`) and lists them (`GET /activities?details=false`), each opening its run,
  whose page can fetch them. Each period's last answer is kept (`CachedRecords`, SchemaV13), so
  Records shows offline what the server said last, and when; a server older than 0.77.0 gets a
  message that it needs a newer one. The server's web app links its Records page to it ("Open in
  the app", `page=records`, its 0.78.0), and its contract test covers what the app calls
  (terminator#108).
- [x] **An activity's breakdowns as the web app shows them** (0.33.0; the server's 0.77.0): best
  efforts first, then splits, then laps. Best efforts by elapsed time, as Records ranks them,
  with a pace and Strava's "PR", "2nd best" or "3rd best"; splits and laps each with distance,
  time, pace and elevation, and heart rate when one was recorded. The units are in the headings
  so the columns fit a phone, and the last split's length shows it's a short one.
- [x] **Sign up in the app** (0.32.0, #57; the server's 0.76.0): the login screen asks the
  server who may sign up (`GET /auth/signups`) and offers "Create an account" unless it's
  closed, with an invite code when the server asks for one. The sign-up
  (`POST /auth/register`) logs in at once with the same email and password; a lost answer is
  sent again and its `409` finishes with the login, and an email already taken says so. Invite
  links and QR codes from the server's Admin (`terminator://signup`) open sign-up with the
  server and code filled in, checked against the server's `tests/app_link_cases.json`.
- [x] **Opening the web app's links in the app** (0.31.0): the web app's "Open in the app"
  links (`terminator://open`, the server's 0.75.0) open the same screen: an activity, an injury,
  gear, measurements, the rotation (on Home) and Totals. Only for the server the app is logged
  in to; another server's link, a newer version or a page without a screen says why. An
  activity older than the cache is read from the server and stored. `ServerAppLinkTests` copies
  the server's `tests/app_link_cases.json`. A custom scheme, as the server chose; universal
  links stay on its roadmap.
- [x] **Hide "Open on the server" when the web app is off** (0.31.0): `web_app` in
  `GET /client-config` (the server's 0.75.0); a server older than that doesn't say, and the
  links show.
- [x] **Open an activity from an injury's course** (0.31.0): a tap opens it on Activities,
  read from the server first when it's older than the cache; a notification's Open does the
  same.

- [x] **More switches for Apple Health sync** (0.30.0): a switch per kind under the groups
  (Settings › Apple Health › Choose kinds; running steps go only with steps), and "Upload
  automatically" with "Upload in the background" under it. Automatic off: nothing is watched, and
  only Send now, pulling to refresh on Health and a backfill send. Background off: HealthKit no
  longer wakes the app (background delivery off, no Health upload in a background refresh), and
  uploads go on while it's open. Kept on this phone; remembering them on the server for every
  phone would need a preference there, not asked for yet.
- [x] **Backfill Health history** (0.30.0): "Send older daily totals" in Settings › Apple
  Health, 6 months, 1 year, 2 years or everything (from Health's oldest day, never before 1990).
  Oldest first, 200 days an upload with a second's pause between, progress shown and saved after
  each step, so it carries on with "Continue" after being stopped, going offline or the app
  quitting, and safe to run again. It runs in iOS 26's `BGContinuedProcessingTask`, so it goes on
  after leaving the app, with iOS showing its progress, and only while the app is open when iOS
  won't run one. Measurements needed none (each kind's first read sends everything). The server
  doesn't rate-limit Health uploads, so it asked nothing of it: a failure, `429` included, stops
  it with its progress kept.
- [x] **Show refused notification actions** (0.30.0): a change made from a notification's
  button that the server refuses is said at once in a local notification with the server's
  reason (a tap opens the activity), and in a banner at the top of Home until dismissed, besides
  Settings › Sync's list.
- [x] **"Running" in the Activities and Totals filters** (0.29.0), as the server's web app has
  it since its 0.72.0: the filter's sports start with "Running, every kind" (Run, Trail Run and
  Virtual Run together, `SportGroup`) when more than one kind of run is cached. The list matches
  any of them; Totals sends each of the group's sport types, as `GET /activities/totals` takes
  sport types only.
- [x] **A measurement's change over a week and a month** (0.29.0; issue #53, the server's
  0.74.0, its pull request #102): beside the change since the one before, each measurement in
  Health shows its change against the last one on or before the day 7 and 30 days back, by
  days in the phone's time zone, saying how many days it covers after a gap and nothing past 10
  and 45 days, coloured by the kind's goal. Worked out from the cache, so it shows offline.
  `ServerMeasurementChangeTests` checks it against the server's
  `tests/measurement_change_cases.json`, copied as it is from its `master`; copy it again when
  the server adds cases. The server's contract test checks what 0.29.0 reads too (its 0.74.0,
  [terminator#101](https://github.com/jzucker2/terminator/issues/101)). Its iOS page now says
  preferences are queued offline and sent a setting at a time (the app's 0.22.0), and its
  roadmap has the app's finished items under Done, as asked in
  [terminator#92](https://github.com/jzucker2/terminator/issues/92).
- [x] **Activities past the newest 600, and every chart's whole history** (0.29.0; issues #50 and
  #51, the server's 0.73.0): scrolling the Activities list past what a sync keeps reads the
  next 200 from the server, by `next_cursor`, so one added or deleted meanwhile never makes
  another come twice or go missing; and a sync's own pages go by it too. A Health chart's "All"
  reads that chart's whole history once a launch, measurements by following the `Link` header
  (a page that ends among a scale's readings of one moment loses none) and days back with
  `until`. Both are kept in the cache, so they show offline afterwards; offline, the list's
  last row and the chart say they come once online. The oldest server supported is now 0.73.0.
- [x] **Say whether a Strava sync is a full one** (0.29.0; issue #52, the server's 0.73.0): "Get
  everything from Strava again" reads the job's `full`. When an ordinary update was already under
  way, Settings says so, follows it, and once it's done asks for everything by itself, once; a
  second update in the way is said, not asked again.
- [x] **When gear was last used, on Gear's list** (0.28.0): each row says "Last used today" or
  "Last used Dec 16" (with the year when it isn't this one) under its kind and distance, from
  the server's `last_used_at`, which the app already kept for ordering gear in Edit. Gear never
  used shows nothing.
- [x] **Home: this week against last, and the last 8 weeks** (0.28.0; issue #48, the server's
  0.72.0): each sport on Home says how this week compares with the whole of last week ("▲ 7.00 km
  vs last week", by distance, or by time for a sport without any; "Same as last week", "None last
  week"), a line under the week's totals gives last week's, and a new "Last 8 weeks" section
  charts the three sports with the most activities, one bar a week, with the Garmin devices
  behind them. Runs of every kind are one "Running" (`SportGroup`, copied from the server's
  `sport_groups`), on Home's week too. The week's activities show only the newest 5 at first,
  with "Show all" for the rest, so a busy week doesn't push Home's other sections far down.
  Worked out from the cache (`HomeSummary+Weeks`), not
  read from `GET /home`: see "Revisit" under Activities.
- [x] **Health's sync tested on the Mac** (0.27.0): `HealthSync` moved into the package behind
  `HealthSource` (HealthKit's calls only, `HealthKitSource` in the app), with tests against
  `FakeHealthSource` for what's read, watched and sent, an upload that fails keeping its
  anchors, a log out stopping the upload under way and one waiting, overlapping switches, and
  a late permission answer. Background delivery now follows what's watched a type at a time,
  and a type HealthKit refuses is asked again.
- [x] **Caught up with the server's 0.71.0** (0.27.0): the oldest supported server is now 0.71.0.
- [x] **The change on measurements coloured by goal** (0.27.0; the server's 0.71.0,
  [terminator#95](https://github.com/jzucker2/terminator/issues/95)): green toward the user's goal
  for the kind and red away from it, said in words too ("toward your goal"), by the server's rule:
  `lose` and `gain` by the way it moved (no change shown is neither), `keep` within the kind's
  `keep_within` (`GET /apple-health/kinds`, remembered on the phone; uncoloured until it's read).
  The change itself now follows the server too, so the app and the web app agree: from the stored
  values, "the one before" the next in the server's order (two at the same moment included), and
  body fat in points with a share ("▼ 1.2 pts · 6.1%").
- [x] **Measurement goals in Settings** (0.27.0): lose, gain, keep or none for each kind
  (`measurement_goals` in `PATCH /users/me/preferences`), offline too, a kind at a time; kept on
  the cached profile (SchemaV12).
- [x] **Get everything from Strava again, for admins** (0.27.0; built in 0.26.0, the server's
  0.71.0, [terminator#96](https://github.com/jzucker2/terminator/issues/96)): Settings › Sync's
  button shows only when `GET /users/me`'s `is_superuser` is true (cached, SchemaV12), and a 403
  says only the server's admins can. It has the server pull every activity from Strava again
  (`POST /strava/sync?full=true`), after a confirmation, follows its job (`GET /jobs/{id}`, every
  5 seconds while the app is open, whatever screen is), then pulls what changed; one already
  under way is followed, not queued again.
- [x] **Switches for Apple Health sync** (0.27.0): Settings › Apple Health shows "Connect Apple
  Health" until Health has been asked, then "Sync with Apple Health" and a switch each for body
  measurements and daily totals. What's off isn't asked permission for, read, watched (its
  observers and background delivery stop) or sent, and carries on from its anchors once back on;
  with the sync off, "Send now" is hidden. When nothing has ever come from Health, it says so and
  links to iOS's Settings (Health doesn't say whether reading was refused). Remembered on the
  phone. "More switches for Apple Health sync" followed in 0.30.0.
- [x] **A tapped "sync finished" pulls** (0.26.0): tapped while the app is open, it opens
  Activities and pulls what the sync brought; before, the new activities waited for the next pull.
- [x] **Settings › Sync's Status row without the gap under it** (0.26.0): its icon and "Online"
  are one line of text now; a `Label` as a row's value left a tall blank space on iOS 27.
- [x] **The change on measurements** (0.26.0): beside each value on the Health tab, its change
  since the one before of the same kind, as an arrow, the amount in the user's units and a
  percentage (none for body fat, already one), and read out for VoiceOver; "No change" when it
  rounds to nothing. Worked out from the values as shown (one decimal), so it agrees with the rows,
  and against the latest strictly earlier one, so two taken at the same moment aren't compared
  with each other. Neutral, until the server kept goals (0.27.0 colours it, by the server's rule).
- [x] **Read the server's dates in the Gregorian calendar** (0.25.0, found in 0.21.0): `DayKey`
  reads and writes the server's `yyyy-MM-dd` in a Gregorian calendar, taking only the time zone
  from the calendar it's given. On a phone set to another calendar (Buddhist, Japanese,
  Hebrew…) the app used to misread every server date (injuries and check-ins, Home, steps, the
  course, totals' titles) and upload Health's days under that calendar's years; dates are still
  shown in the phone's own calendar. Every sync works out each cached day's date again from its
  key, so days cached under the old reading are put right; injury labels count the era in "this
  year" (Japanese years start again with each era).
- [x] **"Not in use" collapsed on the Gear screen** (0.25.0): retired gear is one row with how
  many there are, which opens to list them; closed to start with, and remembered open or closed
  between launches (on the phone, not the account). Not in a UI test: the simulator would keep
  it between tests, so one test's tap would change how the next starts.
- [x] **Charts** (0.25.0): each measurement kind and Daily totals on the Health tab has a
  "Chart" link in its section's header. A measurement shows as a line over 1 month, 3 months, a
  year or all, with its latest value and its change; daily totals (steps, distance, flights or
  energy) as bars, with the step goal as a dashed line, the days that met it in green, the daily
  average and how many days met it. Drawn from the cache, so they work offline, and so "All" is
  what the phone keeps: the last 366 days and the newest 500 measurements. Longer history would
  need the server's paging (`GET /apple-health/daily` and `/measurements` take only `limit`).
- [x] **"Open on the server" links** (0.25.0): an activity, an injury (once it's on the server)
  and a piece of gear link to their pages in the server's web app; Health links to its
  measurements, Home's rotation to `/rotation`, and Totals to `/totals`. They open in Safari,
  which keeps the web app's own login (a cookie, not the app's token), so only the first may ask
  to log in. Nothing needed from the server while those paths stay; a sign-in handing over the
  app's login would be a server change, to ask for only if logging in again proves a nuisance.
  A server with its web app turned off (`WEB_ENABLED=false`) answers them with a 404: the app
  can't tell, since no endpoint says so.
- [x] **Your time zone in Settings** (0.24.0; the server's 0.69.0,
  [terminator#91](https://github.com/jzucker2/terminator/pull/91),
  [#42](https://github.com/jzucker2/terminator-iOS/issues/42)): Settings › Preferences shows
  and changes the account's own time zone beside the week start: the server's, or this phone's
  (and the account's, when it's another). It changes offline through the outbox like the other
  preferences, and an unknown zone's 422 puts the server's back. It's what the server uses for
  Totals, injuries' days and the check-in reminder's hour; the app still sends the phone's `tz`
  on Home and the rotation. About's "Time zone" under Server is the one the server uses for
  you. The oldest supported server is 0.69.0.
- [x] **More of an activity's full details** (0.24.0,
  [#41](https://github.com/jzucker2/terminator-iOS/issues/41)): calories, temperature and
  perceived exertion on every activity, and once its full details are fetched, its laps, splits
  (in the user's units, a short last one by its length) and best efforts from `raw`, all kept with the activity (SchemaV11) so
  they show offline. When a sync says the server has newer ones (fetched on its own or from
  another phone), the page reads them from `GET /activities/{id}` as it opens. "Get them again
  from Strava" once it has them, for an activity changed on Strava since.

- [x] **A sync finishing, and check-in reminders** (0.23.0; the server's 0.68.0,
  [terminator#90](https://github.com/jzucker2/terminator/pull/90)): the server's two new kinds of
  notification. Settings › Notifications has their switches, "A Strava sync finishing" and
  "Checking in on an injury", with when each was last sent, and the reminder's hour (in the
  account's time zone on the server); they change offline through the outbox like the other preferences. A tap on
  a sync finishing opens Activities; on a check-in reminder, the injury's page, or Profile's
  injuries when it names several. Their names and the server's two examples are copied into
  `ServerWordingTests` and `ServerPayloadTests`. The profile keeps them (SchemaV10, a lightweight
  migration: they show after the first pull). The oldest supported server is now 0.68.0.
- [x] **Get an activity's full details from Strava** (0.23.0; the server's 0.68.0): an
  activity's page has "Get its full details from Strava" until the server has them
  (`details_fetched_at`, kept by the activity in SchemaV10), calling
  `POST /activities/{id}/fetch-details` and storing the activity it answers with. When Strava's
  limit is used up (429) it queues `POST /activities/{id}/details-job` instead and says they'll
  show after a sync. Online only, like sending notifications again. The first sync after
  updating is a full one (a new `/changes` cursor key), so every cached activity gets
  `details_fetched_at`. The page showed only the description of them until 0.24.0
  ("More of an activity's full details", above).
- [x] **Preferences offline** (0.22.0): units, the week's first day, the daily step goal, the
  notification switches ("For every activity", "For every run", each kind's) and the post-run
  stretch change offline: shown at once from the cache, queued in the outbox a setting at a time
  (`PATCH /users/me/preferences`), and sent when the server can be reached; a refused one shows
  the server's value again and says so. Settings says when one hasn't been sent yet, and reads
  them all from the cache, so it works offline too. The profile keeps the switches and the
  server's copy of the preferences (SchemaV9, a lightweight migration: they show after the first
  pull). Name presets stay online ("Name presets offline").
- [x] **The server's contract test caught up** (with 0.22.0; the server's 0.67.0,
  [terminator#89](https://github.com/jzucker2/terminator/pull/89), and
  [terminator#84](https://github.com/jzucker2/terminator/issues/84) for `/changes`): its
  `tests/test_mobile_app.py` and `docs/ios-app.md` now have what the app's 0.16.0 to 0.21.0 use
  (`GET /changes`, check-ins from it, changing the password, `week_start`, editing name presets,
  an injury's course, totals). No change to the server's code or the app's; nothing to copy.
- [x] **Filters and totals** (0.21.0): Activities narrows to sports, gear (or none) and a date
  range from its toolbar, on the cached activities, so offline too. Totals shows what that
  filter matches per week, month or year (`GET /activities/totals`), as a Swift Charts bar chart
  of distance, time, elevation or count, split by sport if asked, with a row per period and the
  Garmin devices named. Totals are read from the server (online only), since they add up every
  activity, not just the newest cached ones.
- [x] **An injury's course** (0.20.0): an injury's page links to its course
  (`GET /injuries/{id}/course`), each day's check-ins beside that day's activities, newest
  first, narrowed to sports and name presets from the toolbar, as on the server's injury page.
  Read from the server as it shows (online only), since the newest 600 cached activities may
  not reach back far enough.
- [x] **Quick actions on lists** (0.20.0): an activity's context menu in the list renames it
  with one of its sport's presets, picks its shoes or gear, and sends its notifications again,
  besides Rename and Edit (which the swipe actions have too), so it needn't be opened first.
  Activities can't be deleted (they come from Strava, and the server has no delete); the other
  lists already swipe to delete.
- [x] **The rest of Settings** (0.19.0): Settings › Preferences changes units, the week's first
  day and the daily step goal, and edits the name presets: per sport, add, rename, delete and
  reorder names; add or remove a sport; go back to the defaults. Online only, like the other
  settings kept on the server ("Preferences offline" is still planned).
- [x] **Injuries' check-ins from `/changes`** (0.19.0, [#35](https://github.com/jzucker2/terminator-iOS/issues/35),
  the server's 0.66.0): added and deleted check-ins come in the answer, so a sync no longer
  fetches every injury's check-ins when one changed. The first pull after updating is a full
  one. The oldest supported server is now 0.66.0.
- [x] **Waiting between tries** (0.18.0): a queued change the server keeps failing (a `5xx`,
  a `429`) waits 1 minute, then 5, 30 and 120 before its next try, and the changes after it
  wait behind it, in order; it's still given up on after five. The wait is stored on its row
  (SchemaV8's `PendingOperation.nextAttemptAt`), so a restart doesn't ask at once; pull to
  refresh tries at once; the banner says when the next try is. The server's `Retry-After`
  isn't read: it sends one only from routes the outbox doesn't use.
- [x] **Change the password** (0.18.0, [#33](https://github.com/jzucker2/terminator-iOS/issues/33),
  the server's 0.65.0): Settings › Account › Change password, with the current one, the new
  one twice and the server's rules (8 to 128 characters). This phone stays logged in with the
  answer's tokens; every other login ends. Online only, sent once. The oldest supported server
  is now 0.65.0.
- [x] **An injury's page cleaned up** (0.17.0): a header card with the name, place and dates, a
  "Current" or "Over" badge in place of the "Over:" prefix, and the latest pain as a big number
  with its feeling and day; "Check in" and "It's over today" as buttons under it; a small chart
  of pain by day (Swift Charts, the day's latest check-in with a pain, `PainTrend`), shown once
  two days have one. Profile's injury rows and Past injuries carry the same badge, and Past
  injuries has an empty state. Home's injury rows keep "Check in" at their right (it had
  dropped onto a line of its own under a long last check-in). All from the cache.
- [x] **Pulling only what changed** (0.16.0, [#14](https://github.com/jzucker2/terminator-iOS/issues/14),
  the server's `GET /changes?since=`, its 0.55.0): a sync pulls the profile, the rotation, Home
  and what changed since the last pull (activities, measurements and days changed or deleted,
  and gear and injuries whole when they changed), rather than the newest 600 activities, 500
  measurements, 366 days, all gear and all injuries every time. Everything is pulled the first
  time after logging in, when the server says to (`reset`), when the cache is new (started
  over), after the server refused a change (to put its values back), and on pull to refresh.
  `refetch_activities` pulls activities again. The cursor is kept in UserDefaults by server
  and account, only once everything it stands for is stored, and forgotten on log out; no
  schema change. Check-ins deleted on the web from an injury that's over now reach the app too
  (every injury's check-ins are fetched again when the injuries change). The server's docs
  now list what the app has done (its 0.62.0, [terminator#82](https://github.com/jzucker2/terminator/issues/82)).
- [x] **Whose default each pair is, on the Gear screen** (0.15.0, the server's 0.61.0): each
  row is tagged as the server's web app tags it, "Default" (Strava's), "Local default" (yours)
  or "Strava default" (Strava's, replaced by yours), and a pair's page says whose. Under Shoes,
  why an old pair keeps turning up on new runs: Strava puts its default on each one, and a run
  with it, or with your own default, still asks which you wore (the server counts both as no
  shoes), so the fix is on Strava.
- [x] **"For every run"** (0.14.0, the server's 0.61.0): a switch in Settings › Notifications,
  under "For every activity", sends a run's notifications for every run, not only when
  something's missing, to check its shoes each time (workouts and yoga still only when
  something's missing). Read live like the kinds' switches, so it isn't cached. Settings' live
  switches (the kinds, this one, the post-run stretch) now save one after another on the model,
  and a read waits for any save on its way, so Settings left mid-save and opened again shows
  what was saved, not what was there before.
- [x] **The oldest supported server is 0.61.0** (0.14.0): the README now lists the oldest
  server for each release ("Which server each release needs"), and AGENTS.md says to add a row
  whenever it goes up. Nothing in the app was there only for servers 0.56.0 to 0.60.0.
- [x] **Notifications' words come from the server** (0.14.0,
  [#29](https://github.com/jzucker2/terminator-iOS/issues/29), the server's 0.61.0): AGENTS.md
  says each kind's name, title and body are the server's "Wording" table, changed there first;
  `ServerWordingTests` holds the table, as it is, and checks Settings' names and the server's
  example notifications against it.
- [x] **Send an activity's notifications again** (0.14.0, the server's 0.53.0): a button on a
  run's, workout's or yoga session's page has the server send its own notifications again (not
  a sample: their buttons change it), for one missed or from before the app was set up. Online
  only, like a sample; the server's refusals (no phone with notifications, no presets for a
  workout's sport) are shown in its words. How it went is kept by activity, so leaving the
  page while one is on its way neither loses it nor lets it be sent twice.
- [x] **Dates on injuries and check-ins** (0.14.0): a year only when it isn't this one,
  "Yesterday" as well as "Today", each check-in's day of the injury ("day 6"), and the injury's
  day while current ("Since Dec 10 · day 7") or how long it lasted ("Dec 1 – Dec 20 · 20 days").
  The page itself is "An injury's page cleaned up".
- [x] **A launch screen with the app's image** (0.14.0): the server web app's whole robot,
  96 points, on the grey Home's list sits on (black in dark mode), so the app seems to open
  straight onto Home.
- [x] **The phone's and the server's time zones** in Settings › About, with a note when they
  differ saying what follows which (0.14.0). The server's comes from `GET /home` asked without
  `tz`, its only answer that says it.
- [x] **The server's example notifications, every kind** (0.14.0, the server's 0.60.0,
  [terminator#78](https://github.com/jzucker2/terminator/issues/78)): `ServerPayloadTests`
  holds its docs' examples as they are (a run's shoes, name and stretch reminder, a workout,
  yoga, a sample and the test), and `docs/samples/` match them, with `yoga.apns` added.

- [x] **The post-run stretch** (0.13.0, [#17](https://github.com/jzucker2/terminator-iOS/issues/17),
  the server's 0.56.0): a run missing its stretch says "Needs a stretch" on Home and in
  Activities, and a tap on it in Home opens the run (a stretch is another activity), unless the
  run is missing something it can fix. Its reminder (`terminator.run.stretch`) has no buttons
  and opens the run. Settings › Post-run stretch turns it off (then no run misses one) and sets
  how long the stretch can wait, 1 to 12 hours, read and changed live like the notification
  switches; the app pulls again after a change, since it changes old runs too. The server's
  docs have no example of the reminder yet, so `ServerPayloadTests` builds one from what they
  say it carries.
- [x] **The server's name tidying cases** (0.13.0, [#20](https://github.com/jzucker2/terminator-iOS/issues/20),
  the server's 0.57.0): `ServerNameTidyingTests` reads the server's `tests/name_cases.json`,
  copied into the package's test resources as it is, in place of the hand-copied list (50
  cases, all passing).
- [x] **Nothing for servers older than 0.56.0** (0.13.0): the oldest supported server is now
  0.56.0, and what was there for older ones is gone: the 404s from `GET /client-config` (before
  0.46.0), `GET /home` (before 0.52.0) and `GET /rotation/rules`, the notification switches
  being optional (before 0.51.0), an activity's `missing` being optional (before 0.47.0),
  Home's Strava `webhook` taken as off when absent, Try asking the server's version first
  (`dry_run` before 0.51.0), and the fake server's ways of being an older server. `POST
  /apple-health/measurements`, which nothing called, went too (see "Add measurements by
  hand"). Checked against the server's code first: Home's retry without `tz` stays, since a
  current server answers 422 for a zone its time zone data doesn't know, and deletes still take
  a 404 as already gone.
- [x] **Bug reports sent to the server** (0.12.0,
  [#12](https://github.com/jzucker2/terminator-iOS/issues/12)): logged in, Report a bug has a
  Send button beside Share, for the server's admins to read on Admin › Bug reports (its 0.54.0,
  `POST /bug-reports`). Online only, not queued. The same report keeps its `client_id`, so a
  second tap after a lost answer stores it once, and an edited one gets a new one, so the edit is
  stored too. A report over the server's 400,000 bytes leaves out the launch before's logs, then
  this launch's oldest lines, saying so. The server's refusals (10 a day, 20 waiting to be read)
  show in its words. Servers older than 0.54.0 aren't supported, so Send doesn't check for them.
  From the login screen it stays share-only.
- [x] **Setting up the workout rotation** (0.12.0): Profile's Workout rotation row opens an
  editor like the server's web page: a day for each name preset (and anything already in the
  rotation), the workouts paused for now, Show on Home, and Clear rotation. Offline like gear:
  the rules are saved on the phone (`CachedRotation`, SchemaV7), a change shows at once and is
  sent as one `PUT /rotation/rules` (a newer one replaces it), and a refused one gives the
  server's back with a sync issue. What the server would refuse for its shape (one day, a gap
  in the days, more than 10 workouts a day) is refused before it's queued, saying why.
- [x] **The rotation's time zone, settled on the server's side** (0.11.0): the server's 0.59.0
  ([terminator#76](https://github.com/jzucker2/terminator/issues/76), fixed by its pull request
  77) now documents what the app already relied on since 0.10.0: the rotation's dates are in
  the `tz` a request names, or the server's `TIMEZONE` without one, and a client naming them
  from its own calendar should always send `tz`. The app's comments and
  [Architecture](architecture.md) say the same; nothing in the app changed. `GET /rotation`
  took `tz` too; the app doesn't call it (Home's rotation comes from `/home`, the editor's rules
  from `/rotation/rules`, which have no dates).
- [x] **Home says why today has nothing** (0.11.0): in place of "Nothing from Apple Health
  today yet", the first reason that applies: Health not on the device, not connected (tap to
  connect), sync switched off, the last upload failed (tap to retry), or nothing found all week
  (a hint to check Health's access, as HealthKit can't say it was refused). A day without an
  activity says whether Strava isn't linked, hasn't been heard from in a day, or arrives only
  with the server's sync (no webhook). A failed sync shows in "Up to date", tap to retry. Weight
  isn't on Home, so nothing for it.

- [x] **Home shows the workout rotation and when Strava was last heard from** (0.10.0), from
  the server's `GET /home` (its 0.52.0), pulled with the rest at each sync and saved on the phone
  (`CachedHome`, SchemaV6), so they show offline too. Only what the cache can't work out comes
  from it: the totals, activities and what needs doing are still Home's own, from the cached
  activities, with unsent changes on top. A server without `/home` (a 404) shows neither. The
  rotation is asked for in the phone's time zone, so its today is the phone's, and shows
  yesterday, today and tomorrow, so one pulled yesterday is still named right. The week's totals name the Garmin devices behind them, as Garmin asks.
- [x] **The activity's page has a small icon again, and a preset's** (0.10.0): the sport's icon
  had grown to fill half the page, and showed the sport's icon where the lists show a preset's.
  Gear's page and Profile's gear row had the same unsized icon. All use `ServerIconImage` now,
  sized to the text.
- [x] **No sleeps left in the unit tests** (0.10.0): `loggingOutDuringAPullLeavesNothingBehind`
  and `cancellingASyncStopsItWritingAfterAWipe` waited 0.4 seconds for a write after a
  cancelled pull. None can come: a sync's call returns only once its task, and the fetches it
  runs as children, have ended.

- [x] **Saved data that can't be opened is handled, and can't be caused again** (0.9.0). Seen
  testing 0.8.0: a phone that ran an early 0.7.0 build had a store no schema version matched
  (`SchemaV5` had been edited after that build saved with it), so the app ran from memory,
  keeping nothing, on every launch, and only reinstalling fixed it. Now its alert offers **Start
  Over**: the store is set aside (one copy, never sent) and a new one on disk refills from the
  server; what was queued in the old one is lost, as nothing could read it. A launch before the
  phone's first unlock, when the store is locked, waits for the unlock instead of running from
  memory and losing what it did. A schema version never changes once on a phone (AGENTS.md),
  and `SchemaFreezeTests` fails if one does. Bug reports say what state the saved data is in.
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
  and reinstall it. Since 0.9.0 it offers to start over instead.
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

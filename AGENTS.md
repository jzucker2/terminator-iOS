# AGENTS.md

Guidance for AI coding agents (and humans) working in this repo. `CLAUDE.md` points here.

## What this is

The iOS client for [terminator](https://github.com/jzucker2/terminator), a FastAPI server
that syncs Strava activities and Apple Health data. SwiftUI app, SwiftData cache with offline
changes queued in an outbox, HealthKit uploads, APNs notifications.

## Sources of truth

The server decides how the app talks to it. Before designing or changing anything that touches
it (endpoints, payloads, push notifications, accounts, what's allowed), read what the server
says, and follow it over this repo's code, docs or memory:

- **The server's docs:** <https://jzucker2.github.io/terminator/>, built from the `docs/`
  folder of the server's repo. Above all the API (`api.md`), Apple Health (`apple-health.md`),
  push notifications (`push-notifications.md`) and accounts (`accounts.md`).
- **The server's repo:** <https://github.com/jzucker2/terminator>. Its Pydantic models
  (`app/models/`) are the wire types, its routes (`app/api/routes/`) the status codes, and its
  services (`app/services/`) what the docs leave out (a push notification's collapse id, the
  sport types it accepts). Read its latest `master`, and its `docs/roadmap.md` for what's coming.

When the server changes (a new payload version, a split category, a new field), change the app
to match it and support only the current version, unless a change is meant to keep old ones
working (the oldest supported is below). A change to its notifications also means copying its
docs' new examples into `ServerPayloadTests`, as they are; a change to its web app's icons or
sport labels (`app/services/labels.py`, `static/icons.svg`), or to which sport types it groups
or does in each kind of gear (`app/services/sports.py`), means copying its
tables into `ServerIconTests` and its SVGs into `ServerIcon/`; a change to exercises' words, categories
or limits (`app/models/exercise.py`, `app/services/exercises.py`), into `ExerciseWords`,
`ExerciseRules` and their tests; a change to workouts' limits or refusals (`app/models/workout.py`,
`app/services/workouts.py`), into `WorkoutRules` and `WorkoutRulesTests`; a change to routines'
(`app/models/routine.py`, `app/services/routines.py`), into `RoutineRules` and `RoutineSyncTests`; a change to a measurement's
sensible range (`KINDS` in `app/models/apple_health.py`), into `storedRange` and `MeasurementEntryTests`; a change to how it tidies names
means copying its `tests/name_cases.json` into `TerminatorKitTests/Resources/`, as it is, and a
change to how it works out a measurement's change over a week and a month its
`tests/measurement_change_cases.json` likewise, and a change to its web app's "Open in the app"
links its `tests/app_link_cases.json` (never add a case to any of them only on the app's side:
send it to the server's file: in an issue). If the server's docs and code
disagree, or the app needs something the server doesn't have, say so rather than guessing: the
fix may belong in the server.

**Ask the server for changes with an issue, never a pull request.** Whatever the server's repo
needs (code, docs, a test case, a word), open an issue on it (`gh issue create -R
jzucker2/terminator`) saying what and where: the files, what's wrong and what it should say, and
any open pull request of the server's it overlaps. Never branch, commit, push or open a pull
request there: its changes are made on its side, often on a release branch already under way.
Read it freely.

**Notifications' words come from the server.** Each kind's name (Settings' switches), and the
titles and bodies its notifications show, are the server's "Wording" table in
`push-notifications.md` and its `GET /labels`; never choose them here. `ServerWordingTests`
holds that table, copied as it is, and checks the app's names against it: when the server
changes it, copy the new table there. To change a name or a title, change the server first
(open an issue on its repo), then copy it. The words on a notification's
buttons and the app's own screens stay the app's.

### Which endpoints and versions the app supports

The app supports the server's current version only; the oldest it supports is **0.96.0**
(exercises, workouts and routines in `GET /changes`, and `next_cursor` for the first two; routines, `/routines`, their links to the rotation's workouts, and workouts' totals and progress;
with what 0.76.0 to 0.92.0 brought: workouts, `/workouts`, the library of exercises and yoga poses,
signing up in the app, invites' `link`, Records' `years`, crash reports' `source` and `signature`,
weather and air quality from every source, and which sources it offers, `conditions` in
`GET /client-config`, following "Look up missing" until its lookups are done, and each activity's
`conditions_summary`).
`docs/getting-started.md`'s "Which server each release needs" lists the oldest server for each
of the app's releases; keep it true. Keep what the app calls matched to what the server has:

- **When touching an endpoint**, check which server version added it and what it answered
  before. Don't add a check or fallback for a server older than the oldest supported; take out
  one you find for such a server (a 404 read as "an older server", a retry without a parameter
  an older one refused, a value kept optional only because an older one didn't send it), with
  its fake server path and tests. A 404 that means "nothing there" (a delete of something already
  gone) is not a version fallback: keep it.
- **When the server drops or renames an endpoint**, or the app stops calling one, take it out of
  `API/`, `FakeTerminatorServer` and the tests in the same change.
- **Regularly** (with each new server release the app adapts to, and at least when the monthly
  "Staying current" issue comes round), compare the endpoints in `API/` with the server's
  routes (`app/api/routes/` on its latest `master`, or its `/openapi.json`): what the app calls
  that the server no longer has, what changed shape, and what's new that a planned item could
  use. Put what's left to do on the roadmap.
- **When the oldest supported version goes up** (the server's change is one every client must
  have, or the user decides so), raise it here, add a row to `docs/getting-started.md`'s "Which
  server each release needs" with the app's new version, raise the server badge and the Quick
  start's version in the README, raise `FakeTerminatorServer`'s `serverVersion` to match,
  and take out what it makes dead, as for a new minimum iOS.

## Commands

Use the Makefile (`make help` lists everything).

| Task | Command |
| --- | --- |
| Install tools, generate the project | `make bootstrap` |
| Install the pinned SwiftLint and XcodeGen (into `.tools/`) | `make tools` |
| Regenerate `Terminator.xcodeproj` | `make project` (after adding, moving or deleting files, or editing `project.yml`) |
| Build for the simulator | `make build` |
| Lint | `make lint` (SwiftLint `--strict`: warnings fail) |
| Package tests (fast, macOS) | `make test-kit` |
| App unit + UI tests (simulator) | `make test` (runs the package tests first) |
| A third of the app's tests, as one of CI's three runners runs them | `make test-shard SHARD=1` (or `2`, `3`) |
| Lint and every test | `make check` |
| Scan every commit for secrets (Docker) | `make secrets-check` |
| Build the docs site (needs uv; warnings fail) | `make docs` (`make docs-open` to look at it) |
| Take the docs' screenshots again (simulator, fake server) | `make screenshots` |
| Bump the version | `make bump part=patch` (or `minor`, `major`) |
| What's behind: Xcode, the pinned tools | `scripts/check-current.sh` |

CI skips the app's build and tests on a pull request when everything since its last passing
commit is Markdown or `docs/` (`scripts/ci-changes.sh`), since nothing builds or tests those.
If a build or test ever reads such a file (a sample payload a test loads, say), stop the script
counting it as docs in the same change, or CI will pass without testing it.

**CI splits the app's tests in three.** They run on three runners at once, as `make
test-shard SHARD=1`, `2` and `3`, which are the same commands you can run on your Mac. Every
test must run in exactly one of them, never in none:

- Shards 1 and 2 are the UI test classes in the Makefile's `SHARD_1_CLASSES` and
  `SHARD_2_CLASSES`; shard 3 is everything else, the unit tests included. So a new test class,
  or a new test in any class, runs in shard 3 without being listed anywhere. Never make the last
  shard a list too.
- Renaming or deleting a listed class means changing the list in the same change: `make
  test-shard` fails when a list names a class that doesn't exist, or a class is in both lists,
  and each shard fails if it ran no tests.
- A fourth shard would go over GitHub's limit of 5 macOS jobs at once for the account
  (SwiftLint, the package tests and three shards use all 5), so a run would wait for runners: see
  `docs/testing.md` before adding one.
- Split only by class (`-only-testing` and `-skip-testing` of a whole class), never by test
  method, so a test can't be left out by a typo.
- Keep the three about even in time, and rebalance when they drift: the run takes as long as
  its slowest shard, so one shard getting long slows every pull request. New tests land in the
  last shard, so it's the one that grows. `scripts/shard-times.sh` prints each shard's phases
  and its classes' times from a CI run. Judge by the testing phase, not the job's total (the
  simulator's boot alone varies by about 4 minutes between identical runners), and rebalance
  when one shard's testing is more than about a minute longer than another's on two runs, or
  any shard's testing passes about 5 minutes. Move a whole class (`SHARD_1_CLASSES`,
  `SHARD_2_CLASSES`); when one class is too long for any shard, split it into two classes.
  Check this after any change that adds UI tests, and say in the pull request what you moved
  and the times before and after. `docs/testing.md` ("Balancing the shards") has the how and
  each rebalance so far.
- The job named "App build, unit and UI tests" passes only when every shard passed (or all
  were skipped for a docs-only change), so it's the one to require on master.

Before you finish a change, run `make lint` and the tests that cover it (`make test-kit` for
package changes; `make test` for app changes), and make sure they pass. Judge "passed" from the
exit status (`make check; echo "exit $?"`), not from filtered output: `xcodebuild` prints
"passed" lines for test cases even when the run fails later.

The `.xcodeproj` is generated by XcodeGen and git-ignored, as are `App/Info.plist` and
`App/Terminator.entitlements`. Change `project.yml` instead, then `make project`. Never edit the
generated files: the next `make project` overwrites them. For the same reason, don't accept
Xcode's "Update to recommended settings": put the settings in `project.yml` and raise its
`xcodeVersion` to the Xcode in use.

**Signing.** A team picked in Xcode's Signing & Capabilities tab is written into the generated
project, so it's wiped whenever the project is generated again. That's not only `make project`:
`make open`, `make build`, `make test`, `make test-unit`, `make test-ui` and `make check` all
run it first, so an agent running the tests wipes it too. The team belongs in
`Config/Local.xcconfig` (`DEVELOPMENT_TEAM`, from `Local.xcconfig.example`), which every target
reads, extensions included, and which generating the project never touches. Leave signing
alone: never set `DEVELOPMENT_TEAM` in `project.yml` or `Base.xcconfig` (the repo is public, and
CI builds unsigned), and never edit or commit `Local.xcconfig`. When a build fails for want of a
team, tell the user to set it there.

## Layout

- `App/`: the app target. `AppModel` (`@MainActor @Observable`) is the state and the actions
  views call; `AppDelegate` owns it from launch. `Views/` are SwiftUI; `Health/` is
  `HealthKitSource` (HealthKit's calls, behind the package's `HealthSource`); `Push/` is
  permission, categories and the APNs token; `Diagnostics/` is About's facts (`AppInfo`), bug
  reports and `LogArchive`.
- `Packages/TerminatorKit/`: everything that doesn't need UIKit or HealthKit, so its tests run
  on the Mac. `API/` (client, endpoints, DTOs), `Auth/` (keychain), `Persistence/` (SwiftData
  models, schema, `SyncStore`), `Sync/` (`SyncEngine`, outbox operations, network monitor),
  `Health/` (kinds and units, upload batching, and `HealthSync`, which decides what's read,
  watched and sent), `Support/` (formatting, push payloads, server presets, feature switches),
  `Testing/` (`FakeTerminatorServer`, `FakeHealthSource`).
- `NotificationContent/`: the Notification Content Extension. It builds a notification's
  buttons from its payload (`PushPayload.choices`); the app handles the taps.
- `Widget/`: the widget extension. It reads the `WidgetSnapshot` the app writes to their app
  group after each sync (`AppModel.updateWidget`), and never calls the server or opens the store.
- `AppTests/` (Swift Testing, hosted), `AppUITests/` (XCTest, run with `-ui-testing`).
- `Config/`: xcconfigs. `Local.xcconfig` (git-ignored) holds a developer's team id, bundle id
  prefix and servers.
- `docs/`: the docs site's pages and its Sphinx config (`conf.py`, `index.md`, `uv.lock`):
  `features.md`, `getting-started.md`, `development.md`, `architecture.md` (read it before
  changing sync), `testing.md` (read it before changing how the tests run or adding UI tests),
  `device-setup.md`, `roadmap.md`, and
  `samples/` (`run-shoes.apns`, `run-rename.apns`, `run-stretch.apns`, `workout.apns`, `yoga.apns`,
  `sync-done.apns`, `injury-check-in.apns`: notifications for the simulator, as the server sends
  them).

## Conventions

**Platforms and deprecated APIs.** The app supports **iOS 27 and later** only
(`deploymentTarget` in `project.yml`, and `platforms` in `Package.swift`, whose macOS version
is just what the package tests need on a Mac). Build with the newest Xcode and SDK.

- Use the current API, not one Apple has deprecated or replaced: the async forms of
  callback APIs, `@Observable` rather than `ObservableObject`, SwiftUI's current modifiers.
  Check a framework's documentation before using an API you haven't used recently.
- Keep the build free of deprecation warnings, like concurrency warnings. When a new SDK
  deprecates something the app uses, move off it soon, in its own change, rather than
  silencing the warning. If there's no replacement yet, say so in a comment where it's used.
- No `#available` checks or fallbacks for iOS versions older than the minimum. When the
  minimum goes up (to a new major release, once it ships), raise it in both files, delete
  checks and fallbacks the new minimum makes dead, and move off what that release deprecated.
- Prefer Apple's frameworks to third-party packages for what they cover.

**Staying current with iOS, Xcode and the tools.** Dependabot keeps the workflows' actions
and the docs site's tools (`docs/uv.lock`) current, but nothing else: Xcode, the iOS SDK,
GitHub's runner images, simulator runtimes and the pinned tools are ours to watch. The monthly
workflow `stay-current.yml` runs `scripts/check-current.sh` on CI's runner image and keeps
one issue, "Staying current: what's behind", listing what to act on (run the script locally for
your Mac's view). When it, or a release you notice, says something's behind:

- **A new Xcode (or iOS SDK).** One pull request that moves everything to it, not just the
  project:
  - the project: `xcodeVersion` in `project.yml` (and the settings Xcode recommends, put there),
    and the build free of new warnings and deprecations (move off them in their own change);
  - CI: the runner label (`xcode-27`) and the comments that name a version, and whether
    `setup-xcode`'s `latest-stable` now picks it (a shard's log shows `/Applications/Xcode_…`);
  - the tests: every test passing on the new simulator runtime (CI picks the newest installed,
    `scripts/simulator-destination.sh`, and logs which), and the speeds in "Keep the tests fast"
    and `docs/testing.md` measured again, since a new runtime or image changes them;
  - the docs that name versions (README, AGENTS.md, `docs/`).
- **A new major iOS.** The above, then raise the minimum as "Platforms and deprecated APIs"
  says, once it ships (`deploymentTarget`, `Package.swift`), and move off what it deprecated.
- **CI's Xcode behind the project's.** CI should build with the project's Xcode. When GitHub's
  runner image doesn't have it yet, building with the newest it has is allowed for a while, but
  only with an open issue saying so (what's behind, what to watch for, when to close it; #18
  is the first). Until it closes, use nothing that only the newer Xcode has, since CI would fail
  on it; close the issue in the change that moves CI to it. `check-current.sh` flags CI behind
  with no such issue open, and such an issue still open once CI's runner has caught up.
- **A pinned tool's new release** (SwiftLint, XcodeGen, gitleaks): its version (and checksums)
  in `scripts/install-tools.sh` or the Makefile and `docs/getting-started.md`, in one pull
  request, with lint and the secrets scan passing on the whole repo (a new SwiftLint can add rules).
- **When an upgrade isn't mechanical** (an API to migrate, a runtime that's broken with the new
  Xcode, a runner without it, a tool with breaking changes): put it on the roadmap's Planned
  list with what blocks it and what's decided, and open an issue if it waits on someone else
  (GitHub, the server, a tool's maintainers).

**Concurrency (Swift 6, strict).** The build has complete concurrency checking; keep it free of
warnings.

- The main thread only draws. Network calls go through `APIClient` (an actor); cache writes go
  through `SyncStore` (a `@ModelActor` made off the main thread with `SyncStore.make`). Never
  write to SwiftData from a view's `modelContext`.
- Only `Sendable` values cross actors: DTOs, `UUID`s, `PersistentIdentifier`s, reports. Never
  pass a `@Model` object between contexts or actors.
- Views read with `@Query` and call `AppModel` to change anything.
- A `navigationDestination` opens a view named `…Screen` that holds only what it's given, never a
  `@Query` (`OpenedScreens.swift`; lint wants it `Equatable`, and one with a query then doesn't compile): SwiftUI makes that view again each time it
  looks at the stack, and one with a query is never equal to the last, so it's drawn again, with a
  filtered query without end, at 100% CPU (0.48.0, 0.49.1). Put the query in a view inside it.
  `Self._logChanges()` in a body shows such a loop: "@self changed", thousands of times.

**Offline first.** Every change a user makes to server data goes through the outbox:

1. Add a case to `OutboxOperation` (with its `entityKey`, so later changes to the same thing
   replace it).
2. In `SyncStore`, a method that changes the cached row (setting its `syncState`) and queues
   the operation in the same save.
3. In `SyncEngine.send`, the request and the `OperationOutcome`; handle it in
   `SyncStore.complete` and `SyncStore.fail` (undo the change and store a `SyncIssue`).
4. Tests in `SyncTests` for: offline, then sent; refused (undone); and deletes both ways.

Pulls must never lose a change still queued: a row whose `syncState` isn't `synced` keeps its
change. (Activities take the server's values and then show what's still queued on top, so a
refused change goes back while the rest stay; `SyncStore.show`.) Never replace or merge into the
operation being sent (`SyncStore.beginSending`): queue the new change beside it. A delete hides the row
(`pendingDelete`) until the server confirms it, and the views filter with the models'
`visible` predicates. Actions that can only work online (preferences, devices, account) call
`APIClient` directly and show the error.

**The API.** DTOs map every key explicitly in `CodingKeys` (no key strategy) and decode only
what the app uses; unknown keys are ignored, so the server can add fields. Values are SI as
the server sends them (`distance_m`, `moving_time_s`); convert only for display
(`DisplayFormat`, `HealthMeasurementKind.formatted`). Dates go through `ServerDate` (the
server sends microseconds). Each new endpoint gets a route in `FakeTerminatorServer`, with the
server's status codes.

**Sending again safely.** An answer can be lost after the server stored the request, and the
app then sends it again. So every request that creates something on the server, one at a time
or in bulk (an upload of many), sends an id the server finds it again by, so it isn't stored
twice: a `client_id` (the row's local id) where the server takes one, or an id it already
dedups on (a Health sample's UUID). Test the retry against `FakeTerminatorServer` (the request
stored, the answer lost, sent again: one copy). If the server's API has none, don't ship a
create without it silently: open an issue on the server's repo asking for one (as for
measurements' `client_id`), add a roadmap item for the app's side, and say in the code and
`docs/architecture.md` what the app does until then. The table in `docs/architecture.md`
("Sending again safely") lists every such request and how it's safe; add a row for a new one,
and check it again when the server changes.

**A second tap never does it twice.** A form that adds something makes its id once, as it opens
(`newID`), and the store ignores an add with an id it already has; its `isSaving` stays set until the
form closes, or there's something to put right. A button that asks the server for something checks and
sets its flag before the first `await`. Test it: the same id saved twice, before and after the first was sent.

**SwiftData schema.** The models' versions are in `Persistence/Schema.swift` (`SchemaV1` on).
Changing a stored property means a new schema version, the model's old shape frozen in the
previous one, and a migration stage in `TerminatorMigrationPlan`, with a test migrating a store
of the old shape on disk: the cache can be rebuilt from the server, but queued changes can't. Store enums as raw strings (`syncStateRaw`), since
predicates can't compare enums.

- **A version never changes once it has been on any phone**, a test build or a branch
  installed for testing included: a store saved with its old shape would then match no
  version, and the app couldn't open it (0.7.0 did this once, editing `SchemaV5` after a build
  had saved with it). A change to a stored property, even on a version not released yet, gets a
  new version once any phone may have run the old one. When unsure, add a version: it costs a
  lightweight stage.
- `SchemaFreezeTests` holds each version's shape as Core Data hashes it, and fails when one
  changes. Adding a version means recording its hashes there (the test prints them). Never
  edit a recorded version's hashes to make it pass: that's the change the rule forbids.
- What the app does with a store it can't open is in `docs/architecture.md` ("The cache"):
  starting over and waiting for the phone's unlock were the user's decisions; ask before
  changing them, or designing any other recovery.

**Tests.** Swift Testing (`@Test`, `#expect`) for unit tests, XCTest for UI tests. Use
`FakeTerminatorServer` and `TerminatorStore.makeContainer(inMemory: true)`, never a real
server. Suites that make SwiftData stores go in an `extension StoreSuites`, which runs them one at a
time (Core Data can crash when in-memory stores are set up in parallel, and `.serialized` on a
suite keeps only its own tests apart, not two suites). Avoid sleeps; await the engine instead
(`await engine.sync()` waits for any sync already running). To act while a request is under
way, hold it at the fake server (`server.gate.hold`, `await server.gate.arrival(of:)`,
`server.gate.release`) rather than guessing how long it takes: a sleep long enough on a Mac
can be too short on CI. UI elements tests use get an
`accessibilityIdentifier` (`"login.email"`, `"settings.logout"`).

**Test the edges and the wrong inputs, not only the path that works.** Before calling a change
done, list what could go in or already be there, and test each that could behave differently
(0.46.0's review found two that weren't: a limit an error named and then refused, and a fix for
one kind of filter that made another read the whole history):

- **Each kind, not one example.** When code handles several kinds (each filter, sport, unit
  system, measurement, sync state), test every one, with `@Test(arguments:)` over `allCases`
  where there is one, and those that mix. When fixing a reported case, ask which other cases the
  fix now also changes, and whether it's right for each: the report's example is only one.
- **Boundaries.** The value just inside, exactly at and just outside each limit; none, one and
  many; a full page and one short of it; two rows with the same time; the first and last day of a
  range, midnight, another time zone or calendar. A value the app shows (a limit, a rounded or
  converted number) must be one it takes back.
- **Invalid input.** Empty, only spaces, too long, not a number, negative, NaN or infinite, the
  other language's decimal comma, another script's digits; and from the server, a missing or null
  value, one it doesn't know yet, and each refusal. Test that it's refused with words to show, and
  that nothing was stored or queued.
- **What's already there.** An empty cache, one with gaps, a row with a change queued, something
  saved by an earlier version, a value not known yet (nil), offline, and the same thing asked for
  twice or while another is under way.
- **What it costs, and when it stops.** For anything that repeats (paging, polling, retrying),
  test that it stops, and doesn't ask for what can't help: count the fake server's `requests`.

These are nearly always unit tests, which cost little: put the decision in a function a test can
call, rather than in a view. A test that only restates what the code does proves nothing, so write
what should happen before looking at what does. A side effect noticed and left (in a comment, a
pull request, a review's concerns) is a question to answer first: is it right in every case?

**Keep the tests fast.** CI's app job once crept from 11 minutes to 19 without anyone deciding
it should; don't let that happen again. `docs/testing.md` is the reference: where the time goes,
how to measure it from CI's log, and every speed-up tried, with what worked and what didn't
(read it before trying one, so a failed idea isn't tried again unknowingly). Where they stand
(0.8.5, with three shards): each of CI's app shards takes 12 to 16 minutes (1 to 2 building, 5
to 7.5 booting and warming up the simulator, about 3 to 4 testing), so the boot, not the tests,
is most of it and varies most between runners; the package tests take about 1.5, and locally
the UI tests about 4.5 minutes (`make test-ui`). Each UI test costs 15 to 45 seconds on CI, a
unit test a fraction of one.

- Prefer a unit test. Add a UI test only for a path through the screens that a unit test can't
  cover, and extend an existing one where it already goes there rather than launching again.
- After a change that adds tests, compare the shards' times with the last run on master (the
  job's log has each test's time). If a shard got more than about a minute slower, or a single
  test takes over a minute, find out why before pushing more: a wait that always runs to its
  timeout, a scroll that searches the whole form, a fake server call that's slow.
- When a change makes the tests noticeably slower and it's worth it, say so: in the pull
  request's description and to the user, with the numbers, rather than letting it pass
  quietly. When it isn't worth it, fix it in the same change.
- Update the numbers above, and in `docs/testing.md`, when they change for good (a new shard,
  a new runner).
- Record every attempt to make the tests faster in `docs/testing.md`, in the same pull request
  as the attempt, whether it worked or not, and also when it's taken out again before merging
  (most of what's been tried failed, and a failure is what stops it being tried again):
  - a row in "What's been tried": the release, what was tried, the measurements against the
    run before (phase by phase, not just the total), why it worked or didn't, and whether it
    was kept;
  - a summary of the lesson when it teaches one beyond the row (like "The lesson of the two
    early boots"), and the item moved out of "Still to try", or into "Decided against" with
    the reason.

**UI tests must not be flaky.** They're the most brittle tests: a slower CI machine, a smaller
simulator or the keyboard coming up can break one that passes on your Mac, and a flaky test
teaches everyone to ignore red. So test logic in unit tests, and keep UI tests to a few paths
through the screens. In a UI test:

- Wait for something that's always on screen (a toolbar button, a title) before looking for
  what depends on it, with timeouts long enough for CI (logs and pulls are slower there).
- Forms and lists only make the rows they show. Scroll to a row (`scrollTo`) before checking
  it, and check rows lower in a form before typing, since the keyboard covers them.
- Check what a tap did (a switch's value, a button becoming enabled) before going on; a tap
  can be lost on a busy machine.
- Each must stand alone, never relying on another having run first or on what it left behind:
  `make test-ui PARALLEL=1` runs them on two simulator clones at once, a class at a time.
- Never use sleeps or fixed waits. When one fails on CI only, fix the cause, and run it a few
  times before pushing (`-test-iterations 5 -run-tests-until-failure`); don't just run CI
  again.
- **Investigate every flaky failure, even once CI ends green.** A test that failed and then
  passed with nothing changed (on a re-run, a retry, or the next commit) has a cause; find it
  in the change that saw it, before calling the pull request ready. Read the test's steps in the
  log up to the failure (where the time went, which query it waited on), then ask whether the
  test could be rewritten to be both more stable and faster, not only made to pass:
  - the shared helpers in `UITestCase` (`scrollTo`, `tap(_:until:)`, `type`, `waitForHome`)
    instead of a loop or wait of its own: they hold what each earlier flake taught;
  - no query that searches a whole long form, or asks `isHittable` of a row the form hasn't
    made yet (it retries over the form, and once took 5 minutes on CI);
  - a shorter path to what it checks, or a unit test in its place.

  Record what you found in `docs/testing.md`'s "Known flakes" (the test, the message, the cause,
  the fix). When a helper is made to avoid a fragile pattern, move every test still using the
  pattern onto it in the same change, so the next flake isn't one already fixed elsewhere.
- **The one exception: the simulator not launching the app.** Sometimes the iOS simulator on
  CI's runners fails a test before the test runs: "Timed out while launching application", the
  app launches but XCTest never gets its process ("does not have a process ID"), or the app left
  by the test before is killed but XCTest never sees it go ("Failed to terminate
  com.jzucker2.terminator"). That's the simulator's problem (Apple's, on a small virtual Mac),
  not the test's, and nothing in the app or the test can fix it. So when every failure in a
  shard is one of those launch messages, `scripts/retry-launch-failures.sh` runs just those
  tests once more, and the shard passes if they do; any other failure fails the shard at once,
  with no retry. Retries show as warnings in the shard's log. (Not xcodebuild's
  `-retry-tests-on-failure`: a launch failure restarts the test runner, and xcodebuild then
  skips the retry.)
  - Add a message to the script's `LAUNCH_FAILURES` only for a failure that happens before the test's
    own code runs, with the evidence (the session log, the result bundle) in
    `docs/testing.md`'s "Known flakes". Never add a failure from a query, a tap or an
    assertion: those are the test's.
  - Never retry more than once, or retry the whole run, or re-run CI until it passes.
  - Look at the warnings when you check the shards' times: if retries become common
    (more than about one run in five), find out why, since each one costs a test's timeout.
- **Quarantine a test that's flaky and can't be fixed in the change at hand.** A test is
  flaky when it fails and then passes with nothing changed: a failure that a re-run of the same
  commit doesn't repeat, or a launch retry landing on the same test twice in about ten runs (then the launch is that test's problem, not
  the simulator's). Flaky everywhere or only on CI, the same steps:
  - Fix it in the change that found it if you can. If not, disable it, never delete it: an
    XCTest gets `throw XCTSkip("Quarantined: flaky, see docs/roadmap.md")` as the first line
    of the test, a Swift Testing test `.disabled("Quarantined: flaky, see docs/roadmap.md")`.
    Skipped tests show in the results, so it isn't silently gone.
  - In the same change, add it to the roadmap's "Quarantined tests" (under Planned): the test,
    where it fails (everywhere, or CI only), what it does (the message, the step, how long),
    the runs it failed in, the date, what's been ruled out, and what it covered that nothing
    else does now. That list is how the user sees which tests are trouble.
  - Tell the user, and say it in the pull request.
  - A quarantine is temporary. Fixing the cause removes the skip and the roadmap item in the
    same change (moved to Done, with the cause), after running it a few times
    (`-test-iterations 5 -run-tests-until-failure`, on CI too when it was CI only). A test
    quarantined for good is a test to rewrite or replace: say so on the roadmap instead.

**Style.** SwiftLint's config is `.swiftlint.yml`; 140 columns. Comments say why, in plain
sentences. User-facing text is short and says what happened and what to do. Garmin data shows
its `attribution`, as Garmin requires.

**Feature switches.** Add a case to `FeatureFlag` (in `Support/FeatureFlag.swift`) with its
default and its name in the server's `GET /client-config`, check it where the feature starts, and
it appears in Settings › Developer. The phone's setting wins over the server's, which wins over
the default. A new switch needs the server's side too (its `ClientFeatures`): say so rather than
inventing a name it doesn't send.

## Sensitive information

This repo is public. Treat everything committed as published: git keeps a secret in the history
even after a later commit removes it.

- Never commit secrets or personal data: `Config/Local.xcconfig` (team id, servers), APNs keys
  (`.p8`), signing certificates and profiles (`.p12`, `.mobileprovision`), tokens, API keys
  (`tk_...`), passwords, or anything real from Health or a real server (names, emails,
  activities, locations, measurements). The files are git-ignored; keep new local-only files
  ignored before they exist.
- Examples, samples and tests are obviously fake: `example.com` addresses and hosts,
  documentation IPs (`192.0.2.x`, `198.51.100.x`, `203.0.113.x`) or private ones, made-up
  names and values (`FakeTerminatorServer`'s sample data), never pasted from a real account.
- No machine-specific paths (a home folder) or private hostnames in code, docs or comments.
- Logs (`Log` in `App/Log.swift`) never include tokens, passwords or health values; mark
  interpolated values `privacy: .public` only when they're safe to show. Users share their logs
  in bug reports: `privacy: .public` means anyone they send one to can read it. Bug reports
  redact emails, tokens and API keys (`Redaction`) as a second line of defense, not the first;
  a new kind of secret gets a rule there too. Report facts are versions, counts and states,
  never what a change was about (an activity's name, a measurement's value).
- Secret scanning (gitleaks, `.gitleaks.toml`): the pre-commit hook scans staged changes, and
  CI scans every commit (`make secrets-check`). A finding that isn't a secret goes in
  `.gitleaksignore` by fingerprint, with a comment saying why, only after checking it. Never
  weaken the rules to get a commit through. When the app gets a new kind of secret, add a rule
  for it.
- If a real secret is committed or pushed: stop, tell the user, and rotate it (revoke the APNs
  key or token, change the password). Removing it from the history comes after, and isn't
  enough on its own.

## Docs

- **The roadmap** (`docs/roadmap.md`) has two sections. **Planned** holds what's still to do,
  as `- [ ]` items under a `###` heading for their area, roughly in order of priority; loose
  ends of finished work go under "Smaller follow-ups". **Done** holds what shipped, as `- [x]`
  items naming the release they shipped in (`(0.2.0)`), newest first. Read it before starting
  work: the item may already say what's decided, what's left open, what the server needs, or
  that it's done; and a change shouldn't make a planned item harder. Keep it true, in the
  same change as the work:
  - A change that finishes a planned item moves it to the top of Done with its release (the
    version `make bump` set), keeping the item's bold name as it was, so a search for the name
    finds it there: rewrite what follows the name to say what shipped, never the name itself.
    Work that was never planned but users will notice (a feature, a new minimum iOS, a changed
    screen) gets a Done entry too.
  - A change that does part of an item, or changes what it needs, rewrites the item to say
    what's left. Loose ends it leaves go under "Smaller follow-ups".
  - New ideas, and ones the user asks for, go into Planned under their area, saying what's to
    decide and what the server would need.
  - Before opening or updating a pull request, read Planned and Done against the branch:
    nothing shipped still unchecked, nothing listed that the branch already does.
  - Keep it matched to the server too, not only to this repo. When starting a release, with each
    server release the app adapts to, and with the endpoint comparison in "Which endpoints and
    versions the app supports", read the server's roadmap (its "The iOS app" and "For the iOS
    app" sections, and what it plans for notifications, accounts and Health) and its open pull
    requests. What it asks of the app, or adds that the app could use, gets an item here naming
    the server's version and pull request; an item whose server side has shipped says so; and
    one the server has finished asking for (its iOS page or contract test now covers it) comes
    out. Judge "shipped" from the server's `master`, never from a branch or an open pull request:
    an item waiting on one says it's open.
- **The docs site** (<https://jzucker2.github.io/terminator-iOS/>) is `docs/`'s Markdown pages,
  built with Sphinx, MyST and Furo as the server's site is (`docs/conf.py`, the tools locked in
  `docs/uv.lock`), and published by `docs.yml` on each merge to master. CI's Docs job builds it
  on every pull request, with warnings failing. A new page goes in a toctree in
  `docs/index.md`. Link between pages with plain relative links (`testing.md#a-heading`), which
  work on GitHub and on the site, and to anything outside `docs/` with a full GitHub URL. The
  README stays short: what the app is, the badges, a quick start and links to the site.
- **Screenshots** (`docs/images/`, on the README and `docs/features.md`) show the app as it is.
  A change to a screen they show (its layout, its words, what it lists), or to the fake server's
  sample data they're taken from, takes them again in the same change: `make screenshots`, which
  runs `ScreenshotUITests` on the simulator against the built-in fake server, so they hold only its
  made-up data, never a real account's. Look at each before committing (a map's tiles can be
  missing, a sheet can be half open). A new screen worth showing gets a step in
  `ScreenshotUITests` and a place on the page. The class is skipped unless `make screenshots` runs
  it, so it costs CI's shard nothing.
- Change the page about what you changed, in the same change: `docs/architecture.md` for sync,
  threads and storage, `docs/testing.md` for how the tests run and their speed,
  `docs/device-setup.md` for signing, entitlements and push, and
  the pages the README points to for features, installation and commands (`docs/features.md`,
  `docs/getting-started.md`, `docs/development.md`; the README keeps only a summary).

## Git

Work on a branch and open a pull request; don't commit or push to `master`. The git hooks in
`.githooks` refuse both, and scan staged changes for secrets. `make bootstrap` turns them on,
and so does Claude Code's SessionStart hook (`.claude/hooks/protect-master.sh`). CI must pass.

Every merge to `master` publishes a release (`.github/workflows/release.yml`), so every pull
request bumps the version with `make bump`: `patch` for fixes, `minor` for features, `major`
for breaking changes. CI's Version check fails until it does. Commit subjects become the
release notes, so write them for someone reading what changed. Dependabot's monthly pull
requests, for the workflows' actions and for the docs site's tools (`.github/dependabot.yml`),
are no exception: before merging one, push a `make bump part=patch` commit to its branch, or the
Version check stays red. Read the actions' release notes for breaking changes first (a new
`runs.using`, a changed input), and check the release and docs workflows too, since only a
merge runs them; for the docs tools, CI's Docs job building the site is the test. Master's
branch protection should have "Require branches to be up to date before merging" on, so two
pull requests can't both merge the same version.

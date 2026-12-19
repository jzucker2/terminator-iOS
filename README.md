# terminator-iOS

[![CI](https://github.com/jzucker2/terminator-iOS/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/jzucker2/terminator-iOS/actions/workflows/ci.yml?query=branch%3Amaster)

The iPhone and iPad app for [terminator](https://github.com/jzucker2/terminator), the server
that syncs your Strava activities and Apple Health data. It shows your activities and health
data, works offline, sends Apple Health data to your server in the background, and gets the
server's push notifications for new activities.

**Stack:** Swift 6 (strict concurrency), SwiftUI, SwiftData, HealthKit, APNs, Swift Testing
and XCTest UI tests, XcodeGen, SwiftLint, GitHub Actions. iOS 27 and later.

## Contents

- [Features](#features)
- [Installation](#installation)
  - [Requirements](#requirements)
  - [Build and run in the simulator](#build-and-run-in-the-simulator)
  - [Run the backend locally](#run-the-backend-locally)
  - [Run on your phone](#run-on-your-phone)
- [Development](#development)
  - [Commands](#commands)
  - [Tests](#tests)
  - [Releases](#releases)
  - [Project layout](#project-layout)
- [Documentation](#documentation)
- [Roadmap](#roadmap)

## Features

- **Sign up** in the app, on a server that takes sign-ups (with an invite code when it asks for
  one), and log in at once. An invite link or QR code from the server's Admin opens sign-up with
  the server and code filled in.
- **Log in and out** as a phone "device" on your server, with your password or the QR code on
  the server's Settings › Logins (scanned in the app or with the Camera app, or its code typed
  in). Tokens refresh by themselves and live
  in the keychain. Logging out stops this phone's notifications. Also: change your password
  (this phone stays logged in; every other login ends), log out everywhere, delete your account, and point the app at any server (a picker plus any address you type).
- **Home:** today's steps toward your goal, this week's activities and totals per sport (runs of
  every kind as one "Running"), each sport against last week and a small chart of the main ones
  over the last 8 weeks, what
  needs doing (a run without shoes or a name, a workout without a preset, changes waiting or
  refused), current injuries to check in on, the workout rotation from yesterday to tomorrow,
  and when it last synced and the server last heard from Strava. A day with nothing yet says
  why (Health not connected or failing, Strava not linked or quiet, a sync that failed). Worked out from the cache, so
  it opens at once and offline.
- **Activities:** search them, open one for its stats, rename it (here only, or on Strava
  too), and change its sport type, gear, description, commute and trainer on Strava. On iPad they're a list beside the selected activity.
  Sports, gear and name presets have the server web app's icons and names. Rename offers
  your presets. Each activity links to Strava ("View on Strava"). Today's rows are highlighted.
  Touch and hold one in the list to rename it with a preset, pick its shoes or gear, or send its
  notifications again, without opening it. Filter the list by sport (or "Running, every kind"),
  gear and date, and see
  totals of what the filter matches per week, month or year, charted by sport (totals need the
  network). An activity's page can have the server get its full details from Strava, which a
  sync leaves out (the description, laps, splits and best efforts among them), or in the
  background when Strava is busy, and get them again once it has them. They're kept with the
  activity, so they show offline, with its calories, temperature and perceived exertion.
  A sync keeps the newest 600; scrolling past them reads older ones from the server, and keeps
  them too. An activity's page shows its best efforts (with Strava's PR rank), splits and laps,
  as the server's web app does.
- **Records:** your fastest three efforts at each distance (400m, 1K, 1 mile, 5K and so on), all
  time or in a year, from Activities or Profile; each opens its run. It says how many runs have
  no full details yet, so their best efforts may be missing, and lists them. The last answer is
  kept, so it shows offline. Needs a server of version 0.77.0 or later.
- **Health:** body measurements and daily step totals from Apple Health, each with a chart over
  a month, three months, a year or all of it (steps with your goal): "All" reads the rest of
  the history from the server once, and keeps it. Each measurement
  shows its change since the one before, green toward your goal for it and red away (goals are
  picked in Settings, lose, gain or keep), and its change over about a week and a month, as the
  server's web app has them, for daily weigh-ins. Swipe to delete.
- **Widget:** today's steps toward your goal and this week's activities, on the Home Screen
  (each sport's totals on the medium one) and the Lock Screen, as Home shows them, or only the
  sports you choose in Edit Widget. Up to date after each sync; a tap opens Home.
- **Open on the server:** an activity, injury or piece of gear, your measurements, the rotation
  and Totals open their page in the server's web app, in Safari, unless the server has no web
  app. The other way, the web app's "Open in the app" links open the same screen in the app.
- **Profile:** you and your injuries, your workout rotation, a Gear screen, and Settings in its
  toolbar. Add an injury (what, where, which side, when) and check in on it (a pain score,
  better or worse, a note); an injury's page shows whether it's current, its latest pain and a
  chart of pain over time, and its check-ins say which day of it they were. Its course shows its
  check-ins beside each day's activities, narrowed to sports or presets (needs the network). Set up the workout rotation: a day for each of your name presets,
  workouts paused for a while, and whether Home shows it.
  See each pair of shoes' or bike's distance and use, whose default it is (Strava's or your
  own), make it your default, retire it, or mark it for runs. All of it works offline.
- **Offline mode:** everything is cached in SwiftData. Changes made offline (renames,
  edits, deletes, gear settings, injuries and check-ins, the rotation, preferences and
  notification switches) show at once, are queued, and are sent in order when the server can be
  reached. Deletes go both ways. Each sync pulls only what changed since the last (pull to
  refresh pulls everything). See [Architecture](docs/architecture.md#offline-mode).
- **Responsive:** network and cache work run on background actors, never the main thread.
  Layouts adapt from iPhone to iPad (sidebar, split view, adaptive grids).
- **Apple Health sync:** weight, waist, body fat, lean mass, BMI, height and daily totals
  (steps, running steps, distance, flights, active energy), with only new and deleted samples
  sent each time, in the background as Health gets them. Settings turns the sync off, body
  measurements or daily totals, or each kind on its own (what's off isn't read), and whether it
  uploads on its own and in the background; and it sends older daily totals (6 months, 1, 2
  years or everything) as iOS's background task, resumable if stopped.
- **Push notifications:** new runs, workouts and yoga from the server. Pick a run's shoes or a
  workout's name preset, or rename it, straight from its notification (a Notification Content
  Extension builds the buttons), or tap to open it. A change made there that the server refuses
  is said at once in a notification of its own, and at the top of Home until dismissed. Settings asks for notifications first (or,
  once refused, links to iOS Settings) and, once they're allowed, shows their switches (one for
  each kind, with when one was last sent, and "For every run" to get a run's every time, not
  only when something's missing), a test notification, and samples of your newest
  run's, workout's or yoga's notifications, whose buttons ask the server what they would do and
  change nothing. A run's, workout's or yoga session's page can have the server send its own
  notifications again, for one missed or from before the app was set up. Two more, each off until
  turned on in Settings: a Strava sync finishing (a tap opens Activities), and a daily reminder,
  at the hour you pick, to check in on a current injury (a tap opens it).
- **Post-run stretch:** a run with no stretch after it (a workout named with "stretch") needs
  one, on Home and in its notification, and gets a reminder about an hour after it ends.
  Settings › Post-run stretch turns it off or changes how long the stretch can wait.
- **Preferences:** Settings › Preferences changes units, the week's first day, your time zone
  (the server's, or this phone's) and the daily step goal, and edits your name presets for each sport (add, rename, delete, reorder, add or
  remove a sport, or go back to the defaults). Units, the week, the time zone and the goal change offline, like
  the notification and stretch settings; editing name presets needs the network.
- **Get everything from Strava again:** for the server's admins, Settings › Sync has the server
  pull every activity from Strava again, follows it while the app is open, then pulls what it
  brought. When an ordinary update was already under way, it says so, follows that, and asks
  for everything once it's done.
- **Developer settings:** feature switches (the server's defaults, which the phone can override), refreshing the
  login tokens, resetting local data, and breaking the saved data on purpose to test Start Over
  on a phone.
- **About and Report a bug:** Settings › About has the app's version, build and commit, the
  server's version, and both time zones, the one the server uses for you and the phone's (with what follows
  which when they differ). Report a bug (in Settings, and on the login screen) is what you write, plus
  the versions, sync state, settings and recent logs, shown in full and shared as a text file
  through the share sheet. Logged in, it can also be sent to the server, for its admins to read
  on Admin › Bug reports.

## Installation

### Requirements

- macOS 26 or later with **Xcode 27 or later** (the iOS 27 SDK).
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.49.1 and
  [SwiftLint](https://github.com/realm/SwiftLint) 0.65.1, the versions CI pins: `make tools`
  (part of `make bootstrap`) puts them in `.tools/`, checked against their release checksums,
  and the Makefile uses them ahead of any others. [Homebrew](https://brew.sh), for gitleaks
  (the pre-commit hook's secret scan).
- A terminator server, **0.71.0 or later**: [run one locally](#run-the-backend-locally), or use
  one you've deployed. The app supports the server's current version; older servers aren't
  supported, and with one older than a release needs it can't sync ("Unexpected answer from
  the server"): update the server first.

#### Which server each release needs

The oldest server each release of the app supports. A release not listed needs what the one
above it does.

| App | Oldest server | Why |
| --- | --- | --- |
| 0.29.0 | 0.73.0 | Paging past the cache (`next_cursor`, the `Link` header), and whether a Strava sync gets everything (`full`) |
| 0.27.0 | 0.71.0 | Measurement goals (`measurement_goals`, `keep_within`), and whether you're an admin (`is_superuser`) |
| 0.24.0 | 0.69.0 | Your time zone in Settings (`time_zone`) |
| 0.23.0 | 0.68.0 | A sync finishing and check-in reminders (`notify_sync_done`, `check_in_reminders`), and an activity's full details |
| 0.19.0 | 0.66.0 | Injuries' check-ins from `GET /changes` |
| 0.18.0 | 0.65.0 | Changing the password in Settings (`POST /users/me/password`) |
| 0.14.0 | 0.61.0 | Settings' "For every run" (`notify_run_always`) |
| 0.13.0 | 0.56.0 | The post-run stretch's settings and reminders |
| 0.12.0 | 0.54.0 | Sending a bug report to the server |

### Build and run in the simulator

```bash
git clone https://github.com/jzucker2/terminator-iOS.git
cd terminator-iOS
make bootstrap     # install XcodeGen, SwiftLint and gitleaks, turn on the git hooks, generate the project
make open          # open it in Xcode, pick an iPhone simulator, and Run (⌘R)
```

The Xcode project is generated from [`project.yml`](project.yml) and isn't checked in. Run
`make project` after pulling changes that touch it, or after adding files.

The simulator needs no Apple developer account. HealthKit works in it with sample data you add
in the simulator's Health app. Push notifications can be tried with
`xcrun simctl push booted docs/samples/run-shoes.apns` (or `run-rename.apns`, `run-stretch.apns`,
`workout.apns`, `yoga.apns`, `sync-done.apns`, `injury-check-in.apns`).

### Run the backend locally

In a checkout of [terminator](https://github.com/jzucker2/terminator) (it needs Docker):

```bash
make env    # then add your Strava app's id and secret to .env
make up     # http://localhost:8847
```

Make an account on <http://localhost:8847/>, then log in to the app with the server
`http://localhost:8847` (the default).

### Run on your phone

Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig`, set your team id and a bundle
id prefix, then `make open` and Run on your phone. On the login screen, use your Mac's network
address (`http://192.168.1.20:8847`), not `localhost`. [Running on a phone](docs/device-setup.md)
has the details, including push notifications from your server.

> [!NOTE]
> Set your team in `Config/Local.xcconfig`, not in Xcode's Signing & Capabilities tab. Xcode
> saves it in the generated project, which `make project` replaces, and so do `make open`,
> `make build`, `make test` and `make check`, which generate it first. `Local.xcconfig` is
> git-ignored, every target reads it (the notification extension too), and it stays put.

## Development

### Commands

Run `make help` for the list.

| Task | Command |
| --- | --- |
| Install tools, generate the project | `make bootstrap` |
| Install the pinned SwiftLint and XcodeGen | `make tools` |
| Regenerate the project | `make project` |
| Open in Xcode | `make open` |
| Build for the simulator | `make build` |
| Lint (warnings fail, as in CI) | `make lint`; `make lint-fix` fixes what it can |
| Scan every commit for secrets (needs Docker) | `make secrets-check` |
| Package tests (fast, on the Mac) | `make test-kit` |
| App unit tests / UI tests | `make test-unit` / `make test-ui` (`PARALLEL=1`: two simulators at once) |
| A third of the app's tests, as CI's three runners split them | `make test-shard SHARD=1` (or `2`, `3`) |
| Each CI shard's phases and test classes' times, for balancing them | `scripts/shard-times.sh [run id]` |
| What's behind: a newer Xcode, CI's Xcode, the pinned tools | `scripts/check-current.sh` |
| Everything CI runs | `make check` |
| Bump the version (every pull request) | `make bump part=patch` (or `minor`, `major`) |

The simulator is picked by `scripts/simulator-destination.sh`, an iPhone on the newest iOS runtime
installed: set `SIMULATOR_NAME="iPhone 17 Pro"` for a particular one, or `DESTINATION=...` for
anything else.

CI ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)) runs SwiftLint, a secret scan, the
package tests, and the app's build with its unit and UI tests on every push and pull request,
and checks a pull request's version (see [Releases](#releases)). A pull request skips the app's
build and tests (the longest job, about 15 minutes) when everything since its last passing
commit is docs: Markdown files and `docs/` (`scripts/ci-changes.sh`). Lint and the project use
the pinned tools (`scripts/install-tools.sh`).

### Releases

Every merge to `master` is a release. [`release.yml`](.github/workflows/release.yml) tags
`v<version>` and publishes a GitHub release whose notes list the commits since the last one,
then the pull requests merged.

The version is `MARKETING_VERSION` in [`Config/Base.xcconfig`](Config/Base.xcconfig), with the
build number `CURRENT_PROJECT_VERSION`. So each pull request bumps them with
`make bump part=patch` (`minor` for new features, `major` for breaking changes), and CI's
Version check fails until it does: the version and build must be above both the last release's
and master's. `make release-notes` shows what the next release's notes will say.

Merges close together each get their release, whatever order their runs finish in; the
workflow's Latest job then marks the highest version latest. In the repo's settings, master's
branch protection should have "Require branches to be up to date before merging" on, so two
pull requests can't merge the same version.

### Tests

- **`Packages/TerminatorKit/Tests`** (Swift Testing, run on the Mac): decoding the server's
  JSON, the API client (token refresh shared between requests, logging out offline), and the
  offline cache and outbox: renames and edits made offline, deletes both ways, queued changes merging, pulling only what changed, migrating the
  cache's schema,
  refused changes undone, an expired login.
- **`AppTests`** (Swift Testing, in the simulator): the app model's flows, such as logging in,
  syncing, logging out, resetting local data, an expired login, and notification actions.
- **`AppUITests`** (XCTest): log in, see activities, log out; a wrong password; open a
  measurement's chart and delete the measurement.

None needs a server: they use `FakeTerminatorServer`, an in-memory stand-in for the backend.
The UI tests launch the app with `-ui-testing`, which does the same. You can too (Edit Scheme
› Arguments), to try the app without a server: any email, password `password`.

### Project layout

```text
App/                    The app target: SwiftUI views, AppModel, HealthKit, push
  Views/                Login, Home, Activities, Health, Profile (gear, injuries), Settings (with Developer)
  Health/               HealthKitSource: HealthKit's calls for the package's HealthSync
  Push/                 Notification permission, categories and the APNs token
  Diagnostics/          About's facts, bug reports, and the logs kept for them
Widget/                 The Home and Lock Screen widget, from the snapshot the app writes
NotificationContent/    The notification buttons' extension
Packages/TerminatorKit/ Everything that doesn't need UIKit or HealthKit, tested on the Mac
  API/                  APIClient, endpoints, the server's JSON (DTOs)
  Auth/                 The keychain login
  Persistence/          SwiftData models, the schema, SyncStore (background writes)
  Sync/                 SyncEngine (outbox and pulls), NetworkMonitor
  Testing/              FakeTerminatorServer
AppTests/, AppUITests/  App unit tests and UI tests
Config/                 xcconfig files (team, bundle id, servers); Local.xcconfig is yours
docs/                   Architecture, testing, running on a phone, sample push payload
project.yml             The Xcode project, for XcodeGen
```

[AGENTS.md](AGENTS.md) has the conventions, for people and coding agents alike.

## Documentation

- [Architecture](docs/architecture.md): the layers, threads and actors, and how offline mode
  works (the cache, the outbox, deletes, refused changes).
- [Running on a phone](docs/device-setup.md): signing, entitlements, push notifications and
  HealthKit.
- [Testing](docs/testing.md): how the tests run, where their time goes, and every attempt to
  make them faster, with what worked and what didn't.
- [Roadmap](docs/roadmap.md): what's planned and what's done.
- [`docs/samples/`](docs/samples): sample notifications as the server sends them, for
  `xcrun simctl push booted docs/samples/run-shoes.apns`.
- The backend's docs: <https://jzucker2.github.io/terminator/>, especially
  [the API](https://github.com/jzucker2/terminator/blob/master/docs/api.md),
  [Apple Health](https://github.com/jzucker2/terminator/blob/master/docs/apple-health.md) and
  [Push notifications](https://github.com/jzucker2/terminator/blob/master/docs/push-notifications.md).

## Roadmap

[The roadmap](docs/roadmap.md) has what's planned, by area, and what's done, by release.
Coming next: picking shoes from a notification, editing more of an activity, adding
measurements by hand, charts, and metrics with OpenTelemetry (and why not straight to Loki).

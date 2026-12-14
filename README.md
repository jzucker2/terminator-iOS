# terminator-iOS

[![CI](https://github.com/jzucker2/terminator-iOS/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/jzucker2/terminator-iOS/actions/workflows/ci.yml?query=branch%3Amaster)

The iPhone and iPad app for [terminator](https://github.com/jzucker2/terminator), the server
that syncs your Strava activities and Apple Health data. It shows your activities and health
data, works offline, sends Apple Health data to your server in the background, and gets the
server's push notifications for new activities.

**Stack:** Swift 6 (strict concurrency), SwiftUI, SwiftData, HealthKit, APNs, Swift Testing
and XCTest UI tests, XcodeGen, SwiftLint, GitHub Actions. iOS 18 and later.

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

- **Log in and out** as a phone "device" on your server. Tokens refresh by themselves and live
  in the keychain. Logging out stops this phone's notifications. Also: log out everywhere,
  delete your account, and point the app at any server (a picker plus any address you type).
- **Activities:** search them, open one for its stats, rename it (here only, or on Strava
  too). On iPad they're a list beside the selected activity.
- **Health:** body measurements and daily step totals from Apple Health. Swipe to delete.
- **Offline mode:** everything is cached in SwiftData. Changes made offline (renames,
  deletes) show at once, are queued, and are sent in order when the server can be
  reached. Deletes go both ways. See [Architecture](docs/architecture.md#offline-mode).
- **Responsive:** network and cache work run on background actors, never the main thread.
  Layouts adapt from iPhone to iPad (sidebar, split view, adaptive grids).
- **Apple Health sync:** weight, waist, body fat, lean mass, BMI, height and daily totals
  (steps, running steps, distance, flights, active energy), with only new and deleted samples
  sent each time, in the background as Health gets them.
- **Push notifications:** new runs, workouts and yoga from the server. Rename a run straight
  from its notification, or tap to open it. There's a test notification in Settings.
- **Developer settings:** feature switches, refreshing the login tokens, resetting local data.

## Installation

### Requirements

- macOS with **Xcode 16 or later** (iOS 18 SDK; built and tested with Xcode 27).
- [Homebrew](https://brew.sh), for [XcodeGen](https://github.com/yonaskolb/XcodeGen) and
  [SwiftLint](https://github.com/realm/SwiftLint).
- A terminator server: [run one locally](#run-the-backend-locally), or use one you've deployed.

### Build and run in the simulator

```bash
git clone https://github.com/jzucker2/terminator-iOS.git
cd terminator-iOS
make bootstrap     # brew install xcodegen swiftlint, then generate Terminator.xcodeproj
make open          # open it in Xcode, pick an iPhone simulator, and Run (⌘R)
```

The Xcode project is generated from [`project.yml`](project.yml) and isn't checked in. Run
`make project` after pulling changes that touch it, or after adding files.

The simulator needs no Apple developer account. HealthKit works in it with sample data you add
in the simulator's Health app. Push notifications can be tried with
`xcrun simctl push booted docs/samples/run.apns`.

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

## Development

### Commands

Run `make help` for the list.

| Task | Command |
| --- | --- |
| Install tools, generate the project | `make bootstrap` |
| Regenerate the project | `make project` |
| Open in Xcode | `make open` |
| Build for the simulator | `make build` |
| Lint (warnings fail, as in CI) | `make lint`; `make lint-fix` fixes what it can |
| Package tests (fast, on the Mac) | `make test-kit` |
| App unit tests / UI tests | `make test-unit` / `make test-ui` |
| Everything CI runs | `make check` |
| Bump the version (every pull request) | `make bump part=patch` (or `minor`, `major`) |

The simulator is picked by `scripts/simulator-destination.sh`: set `SIMULATOR_NAME="iPhone 17 Pro"`
for a particular one, or `DESTINATION=...` for anything else.

CI ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)) runs SwiftLint, the package
tests, and the app's build with its unit and UI tests on every push and pull request.

### Releases

Every merge to `master` is a release. [`release.yml`](.github/workflows/release.yml) tags
`v<version>` and publishes a GitHub release whose notes list the commits since the last one,
then the pull requests merged.

The version is `MARKETING_VERSION` in [`Config/Base.xcconfig`](Config/Base.xcconfig), with the
build number `CURRENT_PROJECT_VERSION`. So each pull request bumps them with
`make bump part=patch` (`minor` for new features, `major` for breaking changes), and CI's
Version check fails until it does. `make release-notes` shows what the next release's notes
will say.

### Tests

- **`Packages/TerminatorKit/Tests`** (Swift Testing, run on the Mac): decoding the server's
  JSON, the API client (token refresh shared between requests, logging out offline), and the
  offline cache and outbox: renames made offline, deletes both ways, queued changes merging,
  refused changes undone, an expired login.
- **`AppTests`** (Swift Testing, in the simulator): the app model's flows, such as logging in,
  syncing, logging out, resetting local data, an expired login, and notification actions.
- **`AppUITests`** (XCTest): log in, see activities, log out; a wrong password; delete a
  measurement.

None needs a server: they use `FakeTerminatorServer`, an in-memory stand-in for the backend.
The UI tests launch the app with `-ui-testing`, which does the same. You can too (Edit Scheme
› Arguments), to try the app without a server: any email, password `password`.

### Project layout

```text
App/                    The app target: SwiftUI views, AppModel, HealthKit, push
  Views/                Login, Activities, Health, Settings (with Developer)
  Health/               HealthSyncService: anchored queries, daily totals, background delivery
  Push/                 Notification permission, categories and the APNs token
Packages/TerminatorKit/ Everything that doesn't need UIKit or HealthKit, tested on the Mac
  API/                  APIClient, endpoints, the server's JSON (DTOs)
  Auth/                 The keychain login
  Persistence/          SwiftData models, the schema, SyncStore (background writes)
  Sync/                 SyncEngine (outbox and pulls), NetworkMonitor
  Testing/              FakeTerminatorServer
AppTests/, AppUITests/  App unit tests and UI tests
Config/                 xcconfig files (team, bundle id, servers); Local.xcconfig is yours
docs/                   Architecture, running on a phone, sample push payload
project.yml             The Xcode project, for XcodeGen
```

[AGENTS.md](AGENTS.md) has the conventions, for people and coding agents alike.

## Documentation

- [Architecture](docs/architecture.md): the layers, threads and actors, and how offline mode
  works (the cache, the outbox, deletes, refused changes).
- [Running on a phone](docs/device-setup.md): signing, entitlements, push notifications and
  HealthKit.
- The backend's docs: <https://jzucker2.github.io/terminator/>, especially
  [the API](https://github.com/jzucker2/terminator/blob/master/docs/api.md),
  [Apple Health](https://github.com/jzucker2/terminator/blob/master/docs/apple-health.md) and
  [Push notifications](https://github.com/jzucker2/terminator/blob/master/docs/push-notifications.md).

## Roadmap

Roughly in order of priority within each area.

### Notifications

- [ ] **Notification Content Extension** to pick a run's shoes, or a workout's preset, from the
  notification. The choices differ per notification, so the extension builds the actions from
  the payload (`shoes`, `presets`); it needs an app group to share the keychain login with the
  app. Renaming works today.
- [ ] **Show refused notification actions** on the next launch more prominently than
  Settings › Sync.

### Activities

- [ ] **Edit gear, sport type, description, commute and trainer** (`PATCH /activities/{id}`),
  through the outbox like renames.
- [ ] **Filters and totals**: by sport, gear and date, and weekly and monthly totals
  (`/activities/totals`) with Swift Charts.
- [ ] **Gear**: shoes and bikes with their distance, retiring them, defaults.
- [ ] **Map** of an activity's route (`summary_polyline`), with Garmin's attribution.
- [ ] **Page through all activities** rather than the newest 600, fetching older ones as you
  scroll.

### Apple Health

- [ ] **Add measurements by hand** (a waist measured with a tape), queued offline like
  renames. The server takes them (`POST /apple-health/measurements`), but a retry after a lost
  answer would store a second copy: first it needs a client id the server de-duplicates on
  ([terminator#48](https://github.com/jzucker2/terminator/issues/48)).
- [ ] **Charts** of each measurement over time, and of daily totals with the step goal.
- [ ] **Write by-hand measurements to Health too**, once the app adds them, so they're in
  both places.
- [ ] **Workouts from Health** once the server keeps them (on its roadmap).
- [ ] **Choose what to send**, per kind, rather than all or nothing.

### Offline and sync

- [ ] **Preferences offline**: queue settings changes (units, notifications) in the outbox
  rather than needing the network.
- [ ] **Incremental pulls** once the server can list what changed since a time (and what was
  deleted), rather than pulling the newest N each time.
- [ ] **Retry with backoff** for changes the server keeps failing (5xx). Today one is given
  up on after five tries; waiting longer between them would spare a struggling server.

### Settings and accounts

- [ ] **Server-driven feature switches**: today they're on the phone (Settings › Developer).
  The server could send defaults (a `GET /client-config`), so a feature can be turned off for
  everyone without a release.
- [ ] **Log in with a QR code**: scan the code on the server's Settings page instead of typing
  a password (`POST /auth/device-pair`, coming in the server's 0.40.0).
- [ ] **Sign up** in the app (`POST /auth/register`, with an invite code when the server needs
  one).
- [ ] **Change password**, and the rest of Settings: units, week start, step goal, name presets.
- [ ] **Injuries and check-ins**, and the **workout rotation**.

### Metrics and logs

- [x] **OSLog** by area (`app`, `sync`, `health`, `push`), with verbose logging switchable in
  Settings › Developer. Read it in Console.app or with
  `log stream --predicate 'subsystem == "terminator"'`.
- [ ] **MetricKit**: Apple's daily reports of crashes, hangs, launch time, battery and disk
  use, from real phones, at no cost to the app. Collect them and send them with the rest.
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

- [x] **Releases** on GitHub from every merge to `master`, with notes ([Releases](#releases)).
- [ ] **TestFlight builds** for each release, from CI (fastlane or `xcodebuild archive` with an
  App Store Connect API key, signed with the team's certificate in the repo's secrets).
- [ ] **Snapshot tests** of the main screens in light, dark and large text.
- [ ] **Localization**: the strings are in English only.
- [ ] **A widget** with today's steps and the week's activities.

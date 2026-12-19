# Getting started

Building the app, running it in the simulator or on your phone, and the server it needs.

## Requirements

- macOS 26 or later with **Xcode 27 or later** (the iOS 27 SDK).
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.49.1 and
  [SwiftLint](https://github.com/realm/SwiftLint) 0.65.1, the versions CI pins: `make tools`
  (part of `make bootstrap`) puts them in `.tools/`, checked against their release checksums,
  and the Makefile uses them ahead of any others. [Homebrew](https://brew.sh), for gitleaks
  (the pre-commit hook's secret scan).
- [uv](https://docs.astral.sh/uv/), only to build this site (`make docs`).
- A terminator server, **0.73.0 or later**: [run one locally](#run-the-backend-locally), or use
  one you've deployed ([the server's docs](https://jzucker2.github.io/terminator/) say how), or
  [try the app without one](#try-it-without-a-server). The app supports the server's current
  version; older servers aren't supported, and with one older than a release needs it can't
  sync ("Unexpected answer from the server"): update the server first.

### Which server each release needs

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

## Build and run in the simulator

```bash
git clone https://github.com/jzucker2/terminator-iOS.git
cd terminator-iOS
make bootstrap     # install XcodeGen, SwiftLint and gitleaks, turn on the git hooks, generate the project
make open          # open it in Xcode, pick an iPhone simulator, and Run (⌘R)
```

The Xcode project is generated from
[`project.yml`](https://github.com/jzucker2/terminator-iOS/blob/master/project.yml) and isn't
checked in. Run `make project` after pulling changes that touch it, or after adding files.

The simulator needs no Apple developer account. HealthKit works in it with sample data you add
in the simulator's Health app. Push notifications can be tried with
`xcrun simctl push booted docs/samples/run-shoes.apns` (or `run-rename.apns`, `run-stretch.apns`,
`workout.apns`, `yoga.apns`, `sync-done.apns`, `injury-check-in.apns`).

## Try it without a server

The app has a fake server built in, the one its tests use (`FakeTerminatorServer`, with made-up
activities, measurements and gear). To use it, add `-ui-testing` to the scheme's launch
arguments (Product › Scheme › Edit Scheme › Run › Arguments) and Run: log in with any email and
the password `password`. Nothing is sent anywhere, Health and notifications are off, and what
you change is gone at the next launch.

## Run the backend locally

In a checkout of [terminator](https://github.com/jzucker2/terminator) (it needs Docker; the
server's [Quick start](https://jzucker2.github.io/terminator/quick-start/) has the details):

```bash
make env    # then add your Strava app's id and secret to .env
make up     # http://localhost:8847
```

Make an account on <http://localhost:8847/>, then log in to the app with the server
`http://localhost:8847` (the default).

## Run on your phone

Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig`, set your team id and a bundle
id prefix, then `make open` and Run on your phone. On the login screen, use your Mac's network
address (`http://192.168.1.20:8847`), not `localhost`. [Running on a phone](device-setup.md)
has the details, including push notifications from your server.

> **Note:**
> Set your team in `Config/Local.xcconfig`, not in Xcode's Signing & Capabilities tab. Xcode
> saves it in the generated project, which `make project` replaces, and so do `make open`,
> `make build`, `make test` and `make check`, which generate it first. `Local.xcconfig` is
> git-ignored, every target reads it (the notification and widget extensions too), and it stays
> put.

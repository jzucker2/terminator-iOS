# Getting started

Building the app, running it in the simulator or on your phone, the server it needs, and
getting an account on it.

## Requirements

- macOS 26 or later with **Xcode 27 or later** (the iOS 27 SDK).
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.49.1 and
  [SwiftLint](https://github.com/realm/SwiftLint) 0.65.1, the versions CI pins: `make tools`
  (part of `make bootstrap`) puts them in `.tools/`, checked against their release checksums,
  and the Makefile uses them ahead of any others. [Homebrew](https://brew.sh), for gitleaks
  (the pre-commit hook's secret scan).
- [uv](https://docs.astral.sh/uv/), only to build this site (`make docs`).
- A terminator server, **0.96.0 or later**: [run one locally](#run-the-backend-locally), or use
  one you've deployed ([the server's docs](https://jzucker2.github.io/terminator/) say how), or
  [try the app without one](#try-it-without-a-server). The app supports the server's current
  version; older servers aren't supported, and with one older than a release needs it can't
  sync ("Unexpected answer from the server"): update the server first.

### Which server each release needs

The oldest server each release of the app supports. A release not listed needs what the one
above it does.

| App | Oldest server | Why |
| --- | --- | --- |
| 0.49.0 | 0.96.0 | Exercises, workouts and routines in `GET /changes`, and pages of the first two by `next_cursor`; routines tied to the rotation's workouts (`routines` in `/rotation/rules` and `/home`), saving a workout as one (`workout_id`) (0.95.0), routines (`/routines`, 0.94.0), and workouts' totals and each exercise's progress (0.93.0) |
| 0.48.0 | 0.92.0 | Logging workouts (`/workouts`) |
| 0.47.0 | 0.91.0 | The library of exercises and yoga poses (`/exercises`) |
| 0.43.0 | 0.88.0 | Following "Look up missing" until its lookups are done (`GET /activities/conditions/lookup-missing`), with each activity's conditions summary (`conditions_summary`) always sent |
| 0.40.0 | 0.86.0 | Weather and air quality from every source (`weather_sources`, `air_quality_sources`, `look_up_open_meteo`) and which sources the server offers (`conditions` in `GET /client-config`); with crash reports counted apart (`source`) and grouped (`signature`), and Records' years (`years`) always sent |
| 0.38.0 | 0.76.0 | Invites made in the app (`link` in `POST /admin/invites`), with who may sign up (`GET /auth/signups`) and whether the server has its web app (`web_app`) always answered |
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

Log in to the app with the server `http://localhost:8847` (the default), after making an
account: on <http://localhost:8847/>, or in the app (a development server takes sign-ups from
anyone; see [Get an account](#get-an-account-signing-up-and-invites)).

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

## Get an account: signing up and invites

The app makes an account itself on a server that takes sign-ups. Who may sign up is the
server's choice, made by its admin (a superuser) on its Admin › Sign-ups page
([Turning sign-ups on or off](https://jzucker2.github.io/terminator/accounts/#turning-sign-ups-on-or-off)):

| The server's sign-ups | What the login screen shows |
| --- | --- |
| Open (a development server, `make up`) | "Create an account": an email, a password and, if you like, a name |
| By invite (a server set up from the server's deploy guide) | "Create an account", asking for an invite code |
| Closed | No sign-up: ask the admin for an account (`make create-user` on the server) |

The app asks the server which it is once you've typed its address, so pick the server first.
Once the account is made, the app logs in with it at once.

**Inviting someone.** An admin (a superuser) makes an invite in the app, on **Settings › Invite
someone** (shown only to admins), or on the server's **Admin › Invites**. Either shows a code,
the code as a link for the app (`terminator://signup?v=1&server=…&code=…`), and that link as a
QR code. In the app, **Share the invite** sends a message with the link and the code by text,
email or AirDrop; or the person can scan the QR code on your screen. The person invited can:

- scan the QR code with the iPhone's Camera app, or tap the link: the app opens sign-up with the
  server and the code filled in;
- tap "Scan the QR code" on the app's login screen (under "Or log in with a QR code"): the
  scanner reads invites as well as logins;
- or pick the server, tap "Create an account" and type the code (the sheet lets you change the
  server too).

An invite works once, and expires: after 7 days by default, which is what an invite made in the
app gets. The server shows an invite's code only when it's made: the app keeps the last one on
screen until you make another or log out, and listing invites and withdrawing one are on the
server's Admin › Invites. The code also works on the server's web sign-up page.
An invite opened while you're logged in changes nothing: the app says to log out first. The server's
[Signing up in the app](https://jzucker2.github.io/terminator/accounts/#signing-up-in-the-app)
has the details (the link's parts, and what the server refuses), and its
[Accounts and sign-ups](https://jzucker2.github.io/terminator/accounts/#accounts-and-sign-ups)
has the rest (the three modes, `POST /admin/invites`, limits). How the app does it is in
[Architecture](architecture.md#logging-in).

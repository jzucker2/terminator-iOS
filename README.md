# terminator-iOS

[![CI](https://github.com/jzucker2/terminator-iOS/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/jzucker2/terminator-iOS/actions/workflows/ci.yml?query=branch%3Amaster)
[![Docs](https://github.com/jzucker2/terminator-iOS/actions/workflows/docs.yml/badge.svg)](https://jzucker2.github.io/terminator-iOS/)
[![Latest release](https://img.shields.io/github/v/release/jzucker2/terminator-iOS)](https://github.com/jzucker2/terminator-iOS/releases/latest)
[![iOS 27+](https://img.shields.io/badge/iOS-27%2B-blue?logo=apple)](https://jzucker2.github.io/terminator-iOS/getting-started.html#requirements)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](https://github.com/jzucker2/terminator-iOS/blob/master/project.yml)
[![Xcode 27](https://img.shields.io/badge/Xcode-27-147EFB?logo=xcode&logoColor=white)](https://jzucker2.github.io/terminator-iOS/getting-started.html#requirements)
[![Server 0.96.0+](https://img.shields.io/badge/terminator_server-0.96.0%2B-6f42c1)](https://jzucker2.github.io/terminator-iOS/getting-started.html#which-server-each-release-needs)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

The iPhone and iPad app for [terminator](https://github.com/jzucker2/terminator), the server
that syncs your Strava activities and Apple Health data
([its docs](https://jzucker2.github.io/terminator/)). It shows your activities and health data,
works offline, sends Apple Health data to your server in the background, has a Home and Lock
Screen widget, and gets the server's push notifications for new activities.

<p>
  <img src="docs/images/home.png" alt="Home: today's steps, the workout rotation and this week's totals" width="240">
  <img src="docs/images/activities.png" alt="Activities: the list, with Totals, Records and the filter" width="240">
  <img src="docs/images/activity.png" alt="An activity's page: its stats, shoes and route on a map" width="240">
</p>

*The built-in fake server's made-up data (`make screenshots`).*

**Docs: <https://jzucker2.github.io/terminator-iOS/>**, with
[Features](https://jzucker2.github.io/terminator-iOS/features.html),
[Getting started](https://jzucker2.github.io/terminator-iOS/getting-started.html),
[Development](https://jzucker2.github.io/terminator-iOS/development.html),
[Architecture](https://jzucker2.github.io/terminator-iOS/architecture.html) and the
[Roadmap](https://jzucker2.github.io/terminator-iOS/roadmap.html). The same pages are in [`docs/`](docs).

## What it does

- **Home:** today's steps, this week's activities and totals per sport, what needs doing, injuries
  to check in on and the workout rotation, worked out from the cache so it opens offline.
- **Activities:** search, filter and total them; rename them, change their gear and sport, and
  get their full details (best efforts, splits, laps) from Strava. **Records** has your fastest
  efforts at each distance.
- **Health:** body measurements and daily step totals from Apple Health, charted, each against
  your goal, and sent to your server in the background. Add one by hand, too.
- **Offline first:** everything is cached; changes made offline show at once and are sent when
  the server can be reached.
- **Notifications:** new runs, workouts and yoga, with buttons to pick shoes, a preset or a name.
- **Widget**, **Profile** (injuries, gear, the rotation, workouts and routines), **Settings**, and bug reports.

[Features](https://jzucker2.github.io/terminator-iOS/features.html) has all of it.

## Quick start

You need a Mac with Xcode 27 or later and [Homebrew](https://brew.sh). To use the app for real
you need a terminator server, **0.96.0 or later**; to try it without one, the app has a fake
server built in (Getting started says how).

```bash
git clone https://github.com/jzucker2/terminator-iOS.git
cd terminator-iOS
make bootstrap     # install XcodeGen, SwiftLint and gitleaks, turn on the git hooks, generate the project
make open          # open it in Xcode, pick an iPhone simulator, and Run (⌘R)
```

[Getting started](https://jzucker2.github.io/terminator-iOS/getting-started.html) has trying it without a
server, running the server locally, and running on your phone (set your team in
`Config/Local.xcconfig`, never in Xcode). `make help` lists the commands; `make check` runs lint
and every test, as CI does.

The app supports the server's current version only.
[Which server each release needs](https://jzucker2.github.io/terminator-iOS/getting-started.html#which-server-each-release-needs)
lists the oldest server for each release.

## Contributing

Work on a branch and open a pull request; every pull request bumps the version
(`make bump part=patch`), and every merge to `master` is a release.
[AGENTS.md](AGENTS.md) has the conventions, for people and coding agents alike, and
[Development](https://jzucker2.github.io/terminator-iOS/development.html) the commands, tests and CI.

## License

MIT: see [LICENSE](LICENSE).

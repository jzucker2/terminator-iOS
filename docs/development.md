# Development

The commands, the tests, CI and releases, and where things are.

## Commands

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
| Sample the app's threads when a UI test waits on it to go idle (CI runs it beside each shard) | `scripts/watch-ui-stalls.sh <test log> <output folder>` |
| What's behind: a newer Xcode, CI's Xcode, the pinned tools | `scripts/check-current.sh` |
| Build the docs site (needs uv; warnings fail, as in CI) | `make docs`; `make docs-open` opens it |
| Check the docs' links to other sites | `make docs-linkcheck` |
| Take the docs' screenshots again, from the simulator with the fake server's made-up data | `make screenshots` |
| Lint and every test, as CI runs them (the docs aside) | `make check` |
| Bump the version (every pull request) | `make bump part=patch` (or `minor`, `major`) |

The simulator is picked by `scripts/simulator-destination.sh`, an iPhone on the newest iOS runtime
installed: set `SIMULATOR_NAME="iPhone 17 Pro"` for a particular one, or `DESTINATION=...` for
anything else.

CI
([`.github/workflows/ci.yml`](https://github.com/jzucker2/terminator-iOS/blob/master/.github/workflows/ci.yml))
runs SwiftLint, a secret scan, the package tests, and the app's build with its unit and UI tests on every push and pull request,
and checks a pull request's version (see [Releases](#releases)). A pull request skips the app's
build and tests (the longest job, about 15 minutes) when everything since its last passing
commit is docs: Markdown files and `docs/` (`scripts/ci-changes.sh`). Lint and the project use
the pinned tools (`scripts/install-tools.sh`). Its Docs job builds this site every time, docs-only
changes included, and
[`docs.yml`](https://github.com/jzucker2/terminator-iOS/blob/master/.github/workflows/docs.yml)
publishes it on each merge to `master`.

## Releases

Every merge to `master` is a release.
[`release.yml`](https://github.com/jzucker2/terminator-iOS/blob/master/.github/workflows/release.yml)
tags `v<version>` and publishes a GitHub release whose notes list the commits since the last one,
then the pull requests merged.

The version is `MARKETING_VERSION` in
[`Config/Base.xcconfig`](https://github.com/jzucker2/terminator-iOS/blob/master/Config/Base.xcconfig),
with the build number `CURRENT_PROJECT_VERSION`. So each pull request bumps them with
`make bump part=patch` (`minor` for new features, `major` for breaking changes), and CI's
Version check fails until it does: the version and build must be above both the last release's
and master's. `make release-notes` shows what the next release's notes will say.

Merges close together each get their release, whatever order their runs finish in; the
workflow's Latest job then marks the highest version latest. In the repo's settings, master's
branch protection should have "Require branches to be up to date before merging" on, so two
pull requests can't merge the same version.

## Tests

- **`Packages/TerminatorKit/Tests`** (Swift Testing, on the Mac, `make test-kit`): decoding the
  server's JSON, the API client, the offline cache and outbox (changes made offline, deletes
  both ways, refused changes undone, pulling only what changed), migrating the cache's schema,
  Health's uploads, the widget's snapshot, and the server's own test cases for names, a
  measurement's change and "Open in the app" links.
- **`AppTests`** (Swift Testing, in the simulator, `make test-unit`): the app model's flows, such
  as logging in, syncing, logging out, starting over, notification actions and the widget.
- **`AppUITests`** (XCTest, `make test-ui`): a few paths through the screens: logging in and
  out, Home, activities, Health, Profile, Settings and Preferences.

None needs a server: they use `FakeTerminatorServer`, an in-memory stand-in for the backend.
The UI tests launch the app with `-ui-testing`, which does the same. You can too, to try the
app without a server: [Getting started](getting-started.md#try-it-without-a-server) says how.

[Testing](testing.md) has how CI splits them in three, where their time goes, and the flakes
found so far.

## Project layout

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
  Health/               HealthSync: what's read from Health, watched and sent; kinds and units
  Support/              Formatting, push payloads, server presets, feature switches, the widget's snapshot
  Testing/              FakeTerminatorServer, FakeHealthSource
AppTests/, AppUITests/  App unit tests and UI tests
Config/                 xcconfig files (team, bundle id, servers); Local.xcconfig is yours
docs/                   This site's pages (Sphinx: conf.py, uv.lock), samples/ for push notifications
project.yml             The Xcode project, for XcodeGen
```

[AGENTS.md](https://github.com/jzucker2/terminator-iOS/blob/master/AGENTS.md) has the
conventions, for people and coding agents alike.

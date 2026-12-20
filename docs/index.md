# terminator-iOS

The iPhone and iPad app for [terminator](https://jzucker2.github.io/terminator/), the server
that syncs your Strava activities and Apple Health data. It shows your activities and health
data, works offline, sends Apple Health data to your server in the background, has a Home and
Lock Screen widget, and gets the server's push notifications for new activities, with buttons
to pick a run's shoes or name a workout.

**Stack:** Swift 6 (strict concurrency), SwiftUI, SwiftData, HealthKit, WidgetKit, App Intents,
APNs, Swift Testing and XCTest UI tests, XcodeGen, SwiftLint, GitHub Actions. iOS 27 and later.

Start with [Getting started](getting-started.md) to build it and run it in the simulator or on
your phone, and [Features](features.md) for what it does. [Architecture](architecture.md) is
how it works inside, above all offline. The source is on
[GitHub](https://github.com/jzucker2/terminator-iOS), and the server's docs are
[its own site](https://jzucker2.github.io/terminator/).

This site describes the app on `master`, which is always its latest release.

```{toctree}
:caption: Using the app
:maxdepth: 2

features
getting-started
device-setup
```

```{toctree}
:caption: Working on it
:maxdepth: 2

development
architecture
testing
roadmap
```

```{toctree}
:caption: The server

The server's docs <https://jzucker2.github.io/terminator/>
The API <https://jzucker2.github.io/terminator/api/>
Accounts and invites <https://jzucker2.github.io/terminator/accounts/>
Apple Health <https://jzucker2.github.io/terminator/apple-health/>
Push notifications <https://jzucker2.github.io/terminator/push-notifications/>
```

The app is MIT licensed ([LICENSE](https://github.com/jzucker2/terminator-iOS/blob/master/LICENSE)).

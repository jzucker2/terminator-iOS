# Running on a phone: signing, push and HealthKit

The simulator needs none of this: `make open` and Run. A phone needs an Apple developer team,
because push notifications and HealthKit are entitlements, and entitlements need a
provisioning profile.

## Contents

- [1. Your team and bundle id](#1-your-team-and-bundle-id)
- [2. Capabilities](#2-capabilities)
- [3. Reaching your server from the phone](#3-reaching-your-server-from-the-phone)
- [4. Push notifications from your server](#4-push-notifications-from-your-server)
- [Entitlements reference](#entitlements-reference)

## 1. Your team and bundle id

```bash
cp Config/Local.xcconfig.example Config/Local.xcconfig
```

Set `DEVELOPMENT_TEAM` (Xcode › Settings › Accounts, or developer.apple.com › Membership) and
`BUNDLE_ID_PREFIX` to one your team can register (the app's id is `<prefix>.terminator`).
`Config/Local.xcconfig` is git-ignored. Then `make open`, pick your phone and Run: Xcode's
automatic signing registers the app id and makes the profile.

Set the team there, not in Xcode's Signing & Capabilities tab: that writes it into the
generated project, and generating it again wipes it. Every `make` target that builds or tests
generates it first (`make open`, `make build`, `make test`, `make check`), not only
`make project`. `Local.xcconfig` is read by every target, the Notification Content Extension
included, so the team set there signs them all and survives.

## 2. Capabilities

Automatic signing turns on what `App/Terminator.entitlements` lists (it's generated from
`project.yml`):

- **Push Notifications**, `aps-environment`: `development` in Debug, `production` in Release
  (from `APS_ENVIRONMENT` in `Config/*.xcconfig`).
- **HealthKit**, with **Background Delivery**.
- **Background Modes**: background fetch and remote notifications (in `Info.plist`).
- **App Groups**, `group.<BUNDLE_ID_PREFIX>.terminator` (`APP_GROUP` in `Config/Base.xcconfig`),
  shared with the widget, which reads the snapshot the app writes there. Automatic signing
  registers the group with your team, from your prefix.

If Xcode says a capability isn't on for the app id, turn it on under Certificates,
Identifiers & Profiles › Identifiers.

## 3. Reaching your server from the phone

A phone can't reach your Mac as `localhost`. Run the backend with `make up`, and on the login
screen enter the Mac's address on your network, such as `http://192.168.1.20:8847` (System
Settings › Wi-Fi › Details shows it). The first time, iOS asks to allow local network access.

Plain `http` is allowed only to local addresses (`NSAllowsLocalNetworking`); a server on the
internet must use `https`. To put servers in the login screen's picker, list them in
`TERMINATOR_SERVERS` in `Config/Local.xcconfig` (the example shows the format).

## 4. Push notifications from your server

The backend sends through APNs once it has a key. Follow its
[Push notifications](https://github.com/jzucker2/terminator/blob/master/docs/push-notifications.md)
page, with:

- `APNS_TOPIC` set to this app's bundle id (`<BUNDLE_ID_PREFIX>.terminator`).
- Debug builds from Xcode get **sandbox** tokens. The app sends `push_sandbox: true` with them,
  and the server sends those to APNs' sandbox. `make apns-check sandbox=1` in the backend checks
  the key against it.

Then in the app: Settings › Notifications › New activities (iOS asks to allow them), and
**Send a test notification**.

In the simulator, try the payloads without a server:
`xcrun simctl push booted docs/samples/run-shoes.apns` (or `run-rename.apns`, `run-stretch.apns`,
`workout.apns`, `yoga.apns`, `sync-done.apns`, `injury-check-in.apns`).
Long-press a notification for its buttons.

The buttons come from a Notification Content Extension embedded in the app
(`<BUNDLE_ID_PREFIX>.terminator.notification-content`). Automatic signing registers its id with
your team; it has no entitlements or capabilities of its own, and `APNS_TOPIC` stays the app's
id.

The widget is another extension, `<BUNDLE_ID_PREFIX>.terminator.widget`, with the app group as
its one entitlement (`Widget/TerminatorWidget.entitlements`, generated). A build signed without
the group still runs: the app writes no snapshot, and the widget asks to open the app.

## Entitlements reference

| Entitlement | Value | Why |
| --- | --- | --- |
| `aps-environment` | `development` / `production` | Push notifications |
| `com.apple.developer.healthkit` | `true` | Reading Apple Health |
| `com.apple.developer.healthkit.access` | `[]` | No clinical records |
| `com.apple.developer.healthkit.background-delivery` | `true` | Woken when Health gets new samples |
| `com.apple.security.application-groups` | `group.<prefix>.terminator` | The widget's snapshot (app and widget) |

| Info.plist key | Why |
| --- | --- |
| `NSHealthShareUsageDescription` | Shown when asking to read Health |
| `NSLocalNetworkUsageDescription` | Shown when connecting to a server on your network |
| `NSCameraUsageDescription` | Shown before scanning the server's QR code for logging in, or an invite's for signing up |
| `CFBundleURLTypes`: `terminator` | The server's QR code link (`terminator://pair?...`), opened by the Camera app; its web app's "Open in the app" links (`terminator://open?...`, 0.31.0); and its invites to sign up (`terminator://signup?...`, 0.32.0) |
| `UIBackgroundModes`: `fetch`, `remote-notification` | Background refresh; notifications that wake the app |
| `BGTaskSchedulerPermittedIdentifiers` | The background refresh task, `<bundle id>.refresh`; and `<bundle id>.healthBackfill.*`, iOS's continued task for each backfill of older Health data (0.30.0) |
| `NSAppTransportSecurity.NSAllowsLocalNetworking` | `http` to local servers only |
| `TerminatorServers` | Servers for the login screen's picker, from `TERMINATOR_SERVERS` |
| `TerminatorAppGroup` | The app group, from `APP_GROUP`, where the app and the widget find the snapshot |

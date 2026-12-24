# Architecture

How the app is put together, and how offline mode works. For the server's side see the
[backend's docs](https://jzucker2.github.io/terminator/).

## Contents

- [Layers](#layers)
- [Threads and actors](#threads-and-actors)
- [Offline mode](#offline-mode)
  - [The cache](#the-cache)
  - [The outbox](#the-outbox)
  - [Deletes](#deletes)
  - [Pulling](#pulling)
  - [When the server refuses a change](#when-the-server-refuses-a-change)
  - [Sending again safely](#sending-again-safely)
- [Logging in](#logging-in)
- [Links from the web app](#links-from-the-web-app)
- [Apple Health](#apple-health)
- [Push notifications](#push-notifications)
- [The widget](#the-widget)
- [Crash and performance reports (MetricKit)](#crash-and-performance-reports-metrickit)
- [Feature switches](#feature-switches)
- [Testing without a server](#testing-without-a-server)

## Layers

```text
 SwiftUI views ──@Query──▶ main ModelContext ◀── merges ──┐
      │                                                   │
      ▼ actions                                           │ saves
  AppModel (@MainActor, @Observable)                      │
      │                                                   │
      ▼                                                   │
  SyncEngine (actor) ──▶ APIClient (actor) ──▶ HTTPTransport (URLSession)
      │
      ▼
  SyncStore (@ModelActor: its own background ModelContext) ┘
```

| Piece | Where | What it does |
| --- | --- | --- |
| `APIClient` | `TerminatorKit/API` | Every request to the server. Adds the bearer token, refreshes it on a `401` (one refresh shared by every request that needs it), and reports a dead login on `sessionExpired` |
| `KeychainCredentialStore` | `TerminatorKit/Auth` | The login (server, tokens, device id), in the keychain, readable after first unlock so background work can use it |
| SwiftData models | `TerminatorKit/Persistence/Models.swift` | `CachedActivity`, `CachedMeasurement`, `CachedDay`, `CachedProfile`, `PendingOperation` (the outbox), `SyncIssue` |
| `SyncStore` | `TerminatorKit/Persistence` | Every write to the cache, on a background `ModelContext` |
| `SyncEngine` | `TerminatorKit/Sync` | Sends the outbox, then pulls; one sync at a time |
| `AppModel` | `App/AppModel.swift` | The app's state (logged in or not, syncing, offline) and the actions views call |
| `HealthSync` | `TerminatorKit/Health` | Decides what's read from Apple Health, watched and sent, and uploads it, through a `HealthSource` |
| `HealthKitSource` | `App/Health` | HealthKit's calls behind `HealthSource` (`FakeHealthSource` in tests) |
| `FakeTerminatorServer` | `TerminatorKit/Testing` | An in-memory server for tests, previews and UI tests |

Everything that doesn't need UIKit or HealthKit lives in the `TerminatorKit` package, so its
tests run on the Mac in a couple of seconds (`make test-kit`), without a simulator.

## Threads and actors

The app is built with Swift 6's strict concurrency checking, so the compiler catches data
races. The main thread only draws:

- **Network calls** run on the `APIClient` actor (and `URLSession`'s own threads).
- **Cache writes** run on the `SyncStore` actor, a `@ModelActor` with its own `ModelContext`.
  It's made with `Task.detached` so its context isn't tied to the main thread. When it saves,
  SwiftData merges the changes into the main context, and `@Query` views update.
- **Only `Sendable` values cross between actors:** DTOs, ids, reports. Model objects never
  leave the context that fetched them.
- **Views read** through `@Query` on the main context, and **write** by calling `AppModel`,
  which hands the work to `SyncEngine` and returns at once. A rename, say, is saved on the
  background context, shows in the list a moment later through the merge, and is sent to the
  server after that.

## Offline mode

### The cache

Everything the app shows comes from SwiftData, never straight from a response. With no
network the app opens and shows what it had. Each cached row has a `syncState`: `synced`,
`pendingCreate`, `pendingUpdate` or `pendingDelete`. Rows that aren't `synced` show a small
"not sent yet" mark, and a banner under the list counts the changes waiting.

The schema is versioned (`Persistence/Schema.swift`). The cache could be rebuilt from the
server, but its queued changes couldn't, so a change to a stored property gets a new schema
and a migration stage rather than a wipe. A model that changed keeps its old shape, frozen,
in the old schema (`SchemaV1.CachedActivity`, before 0.3.0 added the description, commute
and trainer; `SchemaV2.CachedProfile`, before 0.5.0 added the week start;
`SchemaV7.PendingOperation`, before 0.18.0's SchemaV8 added when a failed change may be tried
again; `SchemaV8.CachedProfile`, before 0.22.0's SchemaV9 added the notification switches, the
server's preferences and a sync state; `SchemaV9.CachedProfile` and `SchemaV9.CachedActivity`,
before 0.23.0's SchemaV10 added the server's 0.68.0's two notifications' preferences and an
activity's `detailsFetchedAt`; `SchemaV10.CachedProfile` and `SchemaV10.CachedActivity`, before
0.24.0's SchemaV11 added the account's time zone and an activity's calories, temperature,
perceived exertion and full details; `SchemaV11.CachedProfile`, before 0.27.0's SchemaV12 added
measurement goals and whether the user is an admin; `SchemaV13.CachedActivity` and
`SchemaV13.CachedProfile`, before 0.40.0's SchemaV14 added an activity's weather and air quality
and the three switches that look them up; `SchemaV14.CachedActivity`, before 0.41.0's SchemaV15
added its route; `SchemaV15.CachedActivity`, before 0.42.0's SchemaV16 added its conditions
summary); the rest are shared. A schema that only adds models (SchemaV5, 0.7.0's gear, injuries
and check-ins; SchemaV6, 0.10.0's `CachedHome`; SchemaV7, 0.12.0's `CachedRotation`; SchemaV13,
0.33.0's `CachedRecords`; SchemaV17, 0.43.0's `CachedNamePresets`; SchemaV18, 0.47.0's exercises; SchemaV19, 0.48.0's `CachedWorkout`; SchemaV20, 0.49.0's `CachedRoutine`) freezes nothing. `SyncTests`, `ProfileSyncTests`, `HomeSyncTests`,
`RotationSyncTests`, `RetrySyncTests`, `PreferencesSyncTests`, `RecordsStoreTests`,
`ConditionsStoreTests`, `RouteStoreTests`, `ConditionsSummaryStoreTests` and `NamePresetSyncTests` migrate
stores of each older shape on disk.

A store that can't be opened leaves the app with a container in memory
(`TerminatorStore.makeAppContainer`), and the file as it is, until one of the cases below
replaces it. SwiftData throws the same error whatever went wrong, so the app reads the file's
metadata to tell them apart (`TerminatorStore.StoreProblem`):

- **It matches no schema version** (saved by a build whose models changed without a new
  version): no launch of this app can open it. An alert says so and offers **Start Over**
  (`AppModel.startOverWithNewSavedData`, `TerminatorStore.startOver`): the store's files are
  moved aside as `Terminator.unreadable.store` (one copy, replacing any earlier one, kept for a
  developer and never put in a bug report, since it holds health data), a new store is made in
  their place, the sync engine is made again on it, and a sync refills it. What was queued in
  the old store is lost, but nothing could read it. Until the user taps it, nothing is kept
  between launches, and the alert comes back at each launch. It runs once at a time: on iPad
  two windows can each show the alert.
- **Its file can't be read**, as when the app launches in the background before the first
  unlock after a restart and the file is still locked. `AppModel.start()` waits for the
  phone's protected data (`ProtectedData`, iOS's `protectedDataDidBecomeAvailableNotification`;
  at once if it's available) before it makes the engine, then opens the store again, so nothing
  runs from memory meanwhile and nothing done then is lost. What awaits `start()` (a
  notification's action) waits too. It always tries again rather than
  first asking whether the phone is locked, which would race an unlock during the open.
- **It still can't be read on that second try** (a damaged file): the app runs from memory that
  launch, without an alert, as a later launch may open it.

**Testing Start Over on a phone** (0.35.0). No phone's store matches no version by itself, so
Settings › Developer has **Break saved data**: after asking, it records a flag
(`TerminatorStore.askToBreak`), and the next launch, before opening the store
(`AppConfiguration.openStore`), replaces it with one saved in a shape no version has
(`breakIfAsked`, the tests' `ShapeNoVersionHas`) and forgets the flag, so it happens once. From
there nothing is faked: the open fails, the store is found to match no version, and the real
alert shows. It's refused while changes wait to be sent, since starting over would lose them,
and asked again at the launch, since one can be queued after asking (offline): then the store
is left as it is and the request forgotten. The cache it replaces comes back from the server.
If the files can't be written (the phone still locked), the flag stays, and the store's open
after the unlock (`AppModel.start`, through the same `openStore`) makes it, in that launch. It
can't test the wait for the unlock itself, which needs iOS's own file protection.

The screens read the model's current container (`RootView`), and are made again when it's
replaced (`containerGeneration`). The alerts stay outside what's made again: an `.id` on the
view that presents an alert at launch stops it showing, as an early version of this did. Bug
reports say which case applies ("Saved data") and whether a copy is set aside.

A background refresh before the first unlock never gets as far as that wait: the login is in
the keychain readable only after the first unlock, so it finds none and does nothing.

A schema version never changes once any phone may have saved with it: that's how a store comes
to match no version. `SchemaFreezeTests` holds each version's shape as Core Data hashes it, and
fails when one changes (AGENTS.md, "SwiftData schema").

Home works only from the cache (`HomeSummary`): today's steps, this week's activities and
their totals per sport (runs of every kind as one "Running", `SportGroup`), each sport against
last week and the main sports over the last 8 weeks (`HomeSummary+Weeks`, since 0.28.0; the
server's `GET /home` has the same sums in `recent_weeks`, which the app doesn't read, so they
too show offline and with queued changes), the changes waiting or refused, and when the last sync and Health
upload were. So it opens at once and offline, with no request of its own. What only the server
knows, the workout rotation and when it last heard from Strava, comes from `GET /home`, which
each pull fetches last and saves as one `CachedHome` row, replaced each time (nothing changes it
here, so there's no outbox to respect). Records (0.33.0, the server's 0.77.0) is kept the same way:
each `GET /activities/records` answer is one `CachedRecords` row for its period (all time, or a
year), replacing that period's last one, and Records shows the row, offline too, with when the
server said it when the read fails. The phone can't work records out itself: they come from the
server's table of every run's best efforts, while the cache holds only the newest activities, and
best efforts only for those whose full details it fetched. It's read when Records opens or its
period changes, not on each pull, since nothing else shows it. An activity's weather and air
quality (0.40.0, the server's 0.84.0) are kept the same way, on the activity
(`CachedActivity.conditionsData`, SchemaV14): `GET /changes` doesn't send them, and the server
looks them up after the activity syncs, so its page reads `GET /activities/{id}/conditions` each
time it opens (indoor ones too, so one marked indoor since shows what the server kept), and the
answer replaces what's kept, which the page shows
offline. Going with the activity, they go when it does. The three switches that look them up are
preferences like the others, queued offline. The list of runs without full
details (`details=false`) isn't kept: it's a list to act on, read when it opens. The rest of that answer (its totals, lists and what
needs doing) the app doesn't read: Home works those out from the cached activities, where
unsent changes already show, rather than drawing from two sources. It's asked with the
phone's time zone (`tz`), so the rotation's days are the phone's (the server's `docs/api.md`
says so since its 0.59.0): without it they'd be the server's `TIMEZONE`'s, and near midnight the server's today could be the phone's yesterday or
tomorrow. Home names them from the phone's today (`HomeSummary.rotationDays`) and shows only
yesterday to tomorrow, so an answer kept from yesterday still reads right. A zone the server
doesn't know (a `422`) is asked again without one, so the rotation still shows, perhaps a day
off. When today has
nothing from a source, Home says why, the first reason that applies (`TodayNote`): for Health,
none on the device, not connected, sync switched off, the last upload failed, or it found
nothing all week (HealthKit answers a refused read as no data, so that's the only hint the app
can give); for activities, Strava not linked, not heard from in a day, or no webhook (from
`CachedHome`); and a failed sync, which the "Up to date" row shows with a tap to retry. The
upload and sync results are this launch's, kept in memory (`AppModel.lastHealthUpload`,
`lastReport`), so a new launch shows the plain line until the first of each. Its week starts on
the user's `week_start`, in the phone's calendar and time zone (the server's web app uses the
account's, or the server's until one is picked in Settings, so the two can differ near midnight
when the zones are far apart). What each activity
is missing (shoes, a name, a preset) is the server's to say, not the app's to copy: it sends
`missing` with each activity (its 0.47.0), kept as `CachedActivity.missingRaw`. A rename made
here clears what it gives at once (`CachedActivity.applyRename`), as the server will, both when
it's made and over a pull while it's queued, so Home stops asking without waiting. Shoes don't:
the default ones still count as missing, and only the server knows which those are, so they
clear with its answer to the edit.
Home lists those from the last week.

The Profile tab is the cache's too: the user's gear (`CachedGear`), injuries (`CachedInjury`) and
their check-ins (`CachedCheckIn`), changed through the outbox like activities. Gear comes from
Strava, so the app only changes the user's own settings for it (in use, for runs, their
default); a new default replaces any other of its kind at once (`SyncStore.showQueuedGear`
works each kind's default out as the server does). Each row keeps the server's values for
those settings beside the shown ones, and what's shown is always worked out again from them
with the queue on top, so a change replaced or refused before it's sent leaves nothing behind
(a default taken back gives the old one back). Injuries and check-ins can be made offline:
each row has a local id, and its server id (`remoteID`) once its add has been sent. Queued
operations name them by local id, and the engine looks the server ids up as it sends each one,
so a check-in made offline on an injury made offline is sent after it, with its new id. Each
add sends its local id as its `client_id` (the server's 0.49.0), so an add whose answer was
lost (a timeout) and is sent again gets back the one stored the first time, and a pull that
sees such a row before then takes it as the one made here (`client_id` matching its local id)
rather than showing it twice. A change to an injury not sent yet is queued after its add, never
folded into it: the server answers a repeated add with what was first stored, whatever it says
now. A newer change to an injury replaces the one queued where it is, keeping its turn (unless
that one is being sent), with no failed tries: a check-in queued after it may only be valid
with it (a start moved earlier), so it must still go first. The engine sends each operation as
it is when its turn comes (`SyncStore.beginSending` returns it), not as it was when the queue
was read. A refused delete takes back
what was dropped with it (check-ins made here go, ones deleted here come back). Injuries are health information: a refusal's `SyncIssue` and a bug report's
outbox lines say what kind of change it was, never what it was about. An injury's course
(`GET /injuries/{id}/course`, 0.20.0) is read from the server as its screen shows it and isn't
cached: its activities can reach back further than the cached ones. One made here and not sent
yet has none to read.

Exercises and yoga poses (`CachedExercise`, 0.47.0) come with each sync since 0.49.0 (the server's
0.96.0 has them in `GET /changes`), but for the library, about 860 KB, which is read the first time
something needs it (`SyncEngine.readExerciseLibraryIfMissing`): most syncs, and people who never open
it, do without. From then on `/changes` brings what the user added or changed, one of the library's
whose changes were undone, and what they deleted, and says when the library itself changed
(`refetch_exercises`), which reads it again. A full pull reads it again only when `GET /version`
answers another version than the one kept (`CachedExerciseLibrary`), else what the user added or
changed (`source=own` and `customized`), and by its id any changed one no longer there. What a row shows
is always the server's with the queue on top (`SyncStore.showQueued`): the server's is kept
beside it only while something is queued (`serverData`), so a refused change goes back without the
network, and the library's own is kept under the user's version of it (`libraryData`), so "Undo my
changes" shows it at once. When it isn't known (changed on the web before the library was
read here, or kept from an older server's library), the row waits for the server's answer, and can't be changed until then. A change
sends only the fields edited in the form (`ExerciseChange`), so one made on the web to another
field stays, and only those are checked, since a newer server may allow what this version
doesn't. Changes queued for the same one are merged, the newest winning, but never across an undo. The search and its order are the
server's (`ExerciseFilter`).

Workouts (`CachedWorkout`, 0.48.0) come with each sync since 0.49.0 too. A full pull reads the latest
100, then on past the oldest one kept here that hasn't been read again (`SyncEngine.pullWorkoutsAgain`),
since a `reset` doesn't say what was deleted. One that isn't where it was may have moved to an earlier
day rather than gone, so each is asked for by its id; when more than 20 are missing, the rest of the
list is read instead. `/changes` then brings those logged, changed or deleted, whatever their day, also when only
an exercise's name in them changed. Older ones are read as Workouts scrolls, going back by day
(`last=`), a day of several pages to its end. How far back that has got is kept beside the
`/changes` cursor (`WorkoutsRead`): an older one that a sync brings doesn't move it, since others
around it may not have been read. When more than 100 changed (`refetch_workouts`: an exercise done
every week was renamed), they're read again in the same way. An activity's page asks for its
own (`activity_id=`) only while there are older ones to read.

**Pages of exercises and workouts** go by `next_cursor`. One that moves in the list as its pages are
read can come twice (the later is kept, `keepingLast`) or not at all, but the next `/changes`
has it, as its cursor is from before the read. So a read that leaves a row out may delete it here
until then. What a screen asks for is read inside a sync, after the queue is sent, so an answer read
before a change was sent can't undo it, and its error is the screen's to show
(`SyncEngine.startRead`). Screens read only what no sync has brought yet, and everything again on
pull to refresh.

A row shows the
server's with the queue on top, and an edit sends only the fields changed, its exercises and
sets always whole, as the server replaces them. A workout names its exercises by their local ids,
swapped for the server's as it's sent (`SyncStore.workoutToSend`): one made offline and used at once
was sent before it. Once its own delete is sent nothing ties the two ids any more, so before an
exercise's row goes, what's still queued or shown unsent gets the server's (`SyncStore.forget`), and
it's marked as deleted in the workouts and routines here, as the server marks it, and in what a form opened
before then saves (`SyncStore.markingDeleted`). The server takes a deleted exercise only in what had it already, or a
copy of that, so anything else with one isn't saved: the form stays open and names it (`SyncStore.checkNoneDeleted`). A
deletion the server's workouts or routines tell of first counts at once, and is
kept with everything else that names the exercise (`SyncStore.learnDeleted`). Starting a workout from a past one leaves
out those marked and those whose delete waits, never one only missing here: the exercises may have been read before the
workout was (`WorkoutLastTime`, which reads on a context of its own, off the main thread: each workout is JSON to decode). Weights are kilograms everywhere but on screen, and one left as it was in the form goes
back exactly as it came, not as the rounded pounds shown (`WorkoutSetDraft`).

An activity has one workout at most, so the order in which workouts are attached and detached
matters: taken off one and given to another offline, the first must reach the server first. So an
edit that changes the activity is queued on its own, never merged, which also means that a refusal
of it undoes nothing else; a delete leaves
the first of them, only to detach, and goes last itself (`SyncStore.keepNeeded`), since a routine copied
from the workout may need it there. While such a routine is still to be sent, the delete also leaves the
workout's add and the changes of its exercises made before the copy, since the server copies what it has;
and likewise a deleted routine's, for a workout copied from it. The form offers the
day's activities without a workout, as far as the phone knows (`WorkoutActivityChoice`); one
taken on the web meanwhile is refused, and undone with a `SyncIssue`.

The day can't be
after today in the account's time zone, as the server has it. For an account without one that's the
server's own, which `GET /home` without a `tz` answers in: it's read with the workouts and kept
beside the `/changes` cursor (`SyncEngine.serverTimeZone`), though a refusal, which forgets the cursor, leaves it, and until it's known the phone's is used.

**A workout the server refuses to add is kept**, unlike other refused changes: it may be all there
is of an hour's sets. It stays on the phone with why (`CachedWorkout.refusal`), nothing queued, and
saving it again sends it again. Logging out, resetting and "Break saved data" count it among what
would be lost (`SyncStore.unsentCount`). One given up on after errors may be on the server all the
same, so what was sent is kept beside it (`serverData`): when a read finds it there, what was
changed here since is queued as an edit rather than lost to the server's older copy. One answered
`422` wasn't stored, so it isn't kept. Given up on twice, either may be the one stored, so everything
shown here is sent.

Routines (`CachedRoutine`, 0.49.0) come whole (at most 100 of the user's and a few built in) whenever
one changed. They're changed as workouts are, but a refused one is undone like other changes.

A workout started from a routine is sent as it was saved on the phone (`entries`), not as
`routine_id`, which would log the routine as the server has it by then. The exception is an exercise
the user has deleted: the server takes one only as part of the routine that has it. So when there is
one (`SyncStore.hasDeletedExercise`), the add names the routine and an edit queued right after it
makes the workout what was saved here. "Save as a routine" does the same the other way, with
`workout_id`; the server checks the whole workout as it copies it, so one too long for a routine is
said at once (`RoutineRules.checkCanCopy`). If the edit is refused (the exercise was taken out of the
routine meanwhile, say), the workout isn't undone to the routine's sets: it's kept as logged, like one
whose add is refused, and saving it again changes the copy on the server. It keeps the routine it
came from until the server has it as saved (`WorkoutFields.startedFrom`), for that next try too.

What workouts add up to (`GET /workouts/totals`) and an exercise's progress
(`GET /exercises/{id}/progress`) are read as they show and not kept, like activities' totals: the
phone has only the workouts scrolled to. Progress is left out quietly when it can't be read.

Activities' filter (`ActivityFilter`, 0.21.0: sports, gear, a date range) narrows the cached
activities as the server's filters would match them (`unknown` for no sport, `none` for no
gear), so it works offline. Its totals (`GET /activities/totals`) send the same filter and are
read from the server as the Totals screen shows them, not cached: they add up every activity,
and the cache holds only the newest 600 and those older ones the list has scrolled to. So the
list and the totals can differ for a date range reaching back past the cache.

The workout rotation's rules (`GET`/`PUT /rotation/rules`: its days, the workouts paused, and
whether Home shows it) are one row, `CachedRotation`, kept as JSON (lists of lists, only shown
and replaced whole). Each pull fetches them before `/home`; a server without them (a `404`)
leaves no row, and Profile shows no rotation. A change is the whole rules, so a newer one
replaces any queued before it (`setRotation`, keyed `rotation:rules`), except one being sent,
which the newer waits beside. The row keeps the server's rules beside the shown ones, and shows
the newest queued change, or else the server's (`SyncStore.showQueuedRotation`), so a refused
change gives the server's back. Before a change is queued it's checked as the server checks it
(`RotationRulesCheck`: two to 7 days, at most 10 workouts a day, each in one day); whether each
workout is a name preset is the server's to say, since the cached presets may be behind its. Home's
rotation still comes from `/home`, so it shows the old rules until the change is sent and the
same sync pulls Home again.

The rules also say which routine each name preset has (`routines`, 0.49.0). They're sent only when they were
changed: left out, the server keeps its own, so a change to the days can't undo one made on the web
(`SyncStore.setRotation`). One added offline is tied by its local id, swapped for the server's as
the rules are sent; for one that's gone by then (its add refused), the workout keeps the
routine it had (`SyncStore.rotationToSend`). The editor holds only what was picked in it, over the
rules as they are when it's saved, so a sync while it's open isn't undone. The server ties them by the preset's name, so renaming a preset loses
its routine: the app says so and asks for it to be picked again. It doesn't move it, since the rules
naming the new preset would be refused if the rename were.

### The outbox

A change made in the app is two writes in one save, on `SyncStore`:

1. the cached row changes at once (renamed, edited, or marked `pendingDelete`), and
2. a `PendingOperation` is queued, holding the request to make (`OutboxOperation`, as JSON).

`SyncEngine` sends queued operations **oldest first**, and stops at the first one that fails
in a way that may pass (offline, a timeout, a `5xx`, a `429`), so changes reach the server in
the order they were made. The next sync starts there again. Being offline doesn't count
against a change, but one that fails five times otherwise (a `5xx` the server keeps giving for
it) is given up on and reported, so it can't hold up the rest. An add the user has deleted since is
set aside instead (`SetAside`, 0.49.0): the server may have stored it, and giving up on it would take
its delete along. Both stay queued, tried every 2 hours or on pull to refresh, and the others
are sent past them, except what needs them (0.50.0): later changes to the same thing; for a
workout, others given an activity, which it may still have on the server; what's copied from it or uses it;
and deletes of what something waiting needs (its exercises, the routine it's copied from). A failed send doesn't stop the
pull after it: a pull never overwrites a change still queued.

A change that failed waits before its next try, so a struggling server isn't asked again at
every sync: 1 minute after the first failure, then 5 minutes, 30 minutes and 2 hours (0.18.0,
`SyncEngine.Limits.retryWaits`), so it's given up on about 2.5 hours after it first failed.
When it may be tried again is stored on its row (`PendingOperation.nextAttemptAt`, SchemaV8),
so a restart doesn't ask at once. Until then a sync stops at it, and the changes after it wait
behind it, in order; while the app runs, the engine syncs again when the wait ends, with a
pull (0.49.0). Pull to
refresh is the user asking to try now: it sends a waiting change at once. A newer change to the
same thing replaces it and is tried at once. The banner at the bottom of the tabs says when the
next try is. The server sends `Retry-After` only from its login and bug report routes, never
the ones the outbox sends to, so the waits don't read it.

One sync runs at a time. Callers that arrive while one runs share a single follow-up sync,
which pulls the most any of them asked for (nothing, what changed, or everything). So a change queued after a sync started is always sent,
and ten callers at once (each Health observer firing, say) cost two syncs, not ten. Syncs run:

- right after each change (without the caller waiting),
- when the app comes to the foreground, and on pull to refresh,
- when the network comes back (`NetworkMonitor`),
- in a background refresh (`BGAppRefreshTask`, about hourly as iOS allows),
- after a Health upload, and from a notification's Rename action.

A new name is tidied as the server tidies it (`services/names.tidy`: single spaces, no line
breaks, control characters or padding, and nothing invisible at the ends) before it's queued, and a blank or too long one is refused there (`ActivityName`, in
`SyncStore.renameActivity`), whichever screen or notification it came from: the outbox never
holds a rename the server would refuse. It works on Unicode scalars, as the server's Python
works on code points: Swift's characters would join a zero-width joiner or a flag's tag
characters onto the letter before them, and those must be kept or trimmed as the server does.

A rename or edit is queued even for an activity that isn't cached yet: a notification's
Rename action usually arrives before the app has pulled the new activity. The pull that
brings it shows the queued changes. And when an activity's answer arrives (a rename's or an
edit's), whatever is still queued for it (a newer rename, an edit) is shown again on top of
it, and the row stays `pendingUpdate` until that's sent too.

Operations on the same thing are merged: each has an `entityKey`
(`activity:<id>:rename`, `activity:<id>:edit`, `measurement:<id>`, `gear:<id>:<setting>`,
`injury:<id>:update`), and a new one replaces any queued for that key, so two renames made offline send only the last. Edits are the
exception: each changes only some fields (sport type, gear, description, commute, trainer),
so a new one is merged into the one queued (`ActivityEdit.merged(with:)`), and changing the
sport and then the gear offline sends both in one `PATCH`. A workout's or routine's edit is merged only
with the change queued last of all (`SyncStore.newestOperation`, 0.50.0): merged with an earlier one it
would move that one behind what came in between, the delete of an exercise in it, say, and be refused.

The operation being sent is never replaced or merged into (`SyncStore.beginSending` marks it):
a change made meanwhile is queued beside it, so its answer, or its refusal, still finds it, and
a refusal doesn't take the newer change with it. An operation replaced after the engine read
the queue but before its turn is skipped.

### Deletes

- **Deleted here, on something the server has:** the row is marked `pendingDelete` (hidden
  by the views' `visible` predicates) and a delete is queued. When the server confirms (a `404`
  counts: it's gone either way), the row is removed.
- **Deleted here, never sent** (an injury or check-in made offline): the row goes, with what's
  queued for it (an injury's check-ins too: their keys start with `injury:<id>:`), and nothing
  is sent. If its add is being sent right then, the delete is queued after it instead.
- **Deleted on the server** (or in another app): a pull of what changed lists it in `deleted`,
  and the row goes unless a change is still queued for it. Such a change is sent and refused as
  gone (a `404`), says so, and that removes the row (a delete of it counts as done), since the
  deletion isn't listed again; the change is in the outbox, so this holds across a restart. A pull of everything is the server's
  newest N rows: any cached row in the range it covers that the server didn't send, and that
  has no change queued, is deleted, and when it was the whole list, every such row is.
- **Deleted in Apple Health:** the anchored query reports it and the upload sends its id in
  `deleted`; the next pull removes it here.

### Pulling

A pull fetches the profile, then what changed since the last pull (`GET /changes?since=`, the
server's 0.55.0, its `docs/changes.md`), then the rotation and Home, which `/changes` doesn't
cover. The answer has the activities, measurements and days changed since, whole, and those
deleted; `SyncStore.applyChanges` removes the deleted first (a day deleted and sent again since
is in both) and stores the rest by id, in one save, touching nothing else. Gear and injuries
come whole when anything in them changed, and replace the cached lists. Check-ins come as
changes (the server's 0.66.0; 0.19.0): those added since, each with its injury's id, stored by
id under it after the injuries (`SyncStore.applyCheckInChanges`), and those deleted since, in
`deleted` with the rest. One deleted with its injury isn't listed: the injury leaving the list
takes it. So no injury's check-ins are fetched again. `refetch_activities` (a change to the name presets, the default gear or the
post-run stretch, which change every activity's `missing`) pulls activities again.

The answer's `cursor` is sent as `since` next time. It's kept (`ChangesCursors`, in
UserDefaults, by server and account) only once everything the sync pulls is stored: a sync that
fails or is cancelled partway asks again from the last one, and what comes twice is stored by id
again. Log out forgets it. It isn't in the cache, so it needs no schema version, and losing it
costs one full pull. 0.19.0 kept it under a new key, so its first pull was a full one: a cursor
from before may be older than the server's recording of check-ins' deletions. 0.23.0 did again,
so every cached activity gets its `details_fetched_at`: changes alone would bring it only for
those changed since, and the rest would offer to get details the server already has. 0.24.0 did
again, so every cached activity gets its calories, temperature and perceived exertion, and
0.41.0 again, so every cached activity gets its route (`summary_polyline`, SchemaV15): of the
newest 600 at once, and of older ones as the list reads them again. 0.42.0 did again, likewise
for its conditions summary (`conditions_summary`, SchemaV16), which the server's 0.87.0 sends on
every activity and sends again through `/changes` whenever the activity's readings are looked
up or replaced, so a row that showed none gets one once they are. 0.49.0 did again, since a cursor
from before is newer than changes to exercises, workouts and routines the app never looked at.

**Everything** is pulled (`SyncEngine.Pull.everything`, or the server's `reset`):

- the first time, with no cursor (after logging in), and when the server answers `reset` (a
  cursor over 30 days old or another server's, or more than 1,000 of a kind changed, as after a
  full Strava sync). Then `/changes` is asked without `since`, and its `reset` answer's cursor,
  taken before the full pull, is kept after it, so nothing changed meanwhile is missed;
- when the cache is new (no profile for the user: started over, or Reset local data) while a
  cursor is still kept, since changes alone would leave it empty;
- after the server refuses a change (see below): nothing changed on the server, so `/changes`
  wouldn't bring back its values. A refusal forgets the kept cursor at once, so the next pull,
  in the same sync or after a restart, is a `reset`;
- on pull to refresh, as the way to put right anything the cache has wrong.

A full pull also reads exercises, workouts and routines as described above, and fetches the newest activities (pages of 200, up to 600), measurements (500), daily
totals (366 days), all the gear and all the injuries, and applies each with `SyncStore.apply…`.
Activities' pages go by `next_cursor` (the server's 0.73.0, sent back as `cursor`), which starts
right after the last page's last activity, so one added or deleted meanwhile never makes another
come twice or go missing, as an offset would.

### Older than a pull brings

What's older than a full pull is read as the screens ask for it and kept in the cache like the
rest (`SyncEngine+History`, `SyncStore+History`), so it shows offline afterwards; reading it
needs the network. It stays until the user frees up space (below).

- **Activities**, as the list scrolls: its last row reads the next page of 200 while it's on
  screen. It goes on from the cursor the pull's last page gave, kept beside the `/changes`
  cursor (`ChangesCursors`, name `olderActivities`) with the activity it starts after. That
  holds only while that activity is cached: once the cache has started over, the list reads
  from the newest again, past the pages already cached. An ordinary pull doesn't move a cursor
  that older pages have taken further back; a `reset` does (a full Strava sync may have brought
  older ones), and the list then goes on past the pages it has. An older page checks only the
  stretch strictly inside it for activities deleted on the server (`applyOlderActivities`), and
  the last also those as old or older, so storing one never touches newer rows, nor one sharing
  the page's first or last start time, which may sit on the page beside it. For the same reason
  a pull's window leaves alone a row as old as its oldest. `/changes` keeps them all up to date
  as it does the rest.
- **A Health chart's "All"** reads that chart's whole history once a launch: every measurement
  of its kind, following `GET /apple-health/measurements`' `Link` header to the end (a cursor
  that loses none of several measured at the same moment, as asking again with `before` would),
  or every day's totals, a page of days at a time back with `until`. They replace that kind's,
  or every day's, cached rows. `APIClient.sendPage` follows a `Link` only on the logged-in
  server's own host, so the token never goes anywhere else.

- **Freeing up space** (Settings › Sync › Saved data, 0.46.0; `SyncEngine.freeUpSpace`,
  `SyncStore+SavedData`) drops what's older than a full pull brings, by hand only: all but the
  newest 600 activities, 500 measurements (and the newest 60 of each kind, so daily weights don't
  crowd out a waist taken now and then) and 366 days. A row with a change queued stays, and
  injuries, check-ins and gear aren't touched. First it stops any history read and forgets where
  older pages went on from and which charts were read whole: a page stored after those before it
  were dropped, or a cursor whose activity stayed for its queued change, would leave a gap in the
  list. The list then reads from the newest again, past what it has, also when a filter or
  search matches nothing cached: a match may be among what was dropped. A filter's dates stop it
  once the pages read go back past them (`AppModel.olderActivities(for:)`), checked after each
  page, and judged by when the last page's last activity started as it was read, kept with the cursor:
  not by the oldest activity cached, which may be there on its own, nor by that activity's time
  now, which a change can move. SQLite gives the space back
  at once, so the size shown goes down.

Both kinds of read check for deleted rows only among those cached before they asked, so what a
sync stores meanwhile is never taken for deleted. They run as tasks `cancelSyncs` stops and waits
for, as it does a sync, and none starts while it runs (it ends cancelled), so a read cut off by
logging out or resetting stores nothing after. After each sync the list asks the engine again
whether older activities remain, so one that had reached the end goes on after a `reset`.
`GET /injuries` has each injury's latest check-in only, so the rest come one injury at a time,
for current ones and any whose latest check-in isn't the one cached
(`SyncStore.injuriesNeedingCheckIns`); one without check-ins needs none.

A row with a change queued keeps it until the change is sent, however it was pulled. Activities do it by taking the server's values
and then showing every change still queued for them on top (`SyncStore.show`): so when one of
two queued changes is refused, the next pull puts the server's value back for it while the
other stays on show.

### When the server refuses a change

A `4xx` other than `401`, `408` or `429` won't work on a retry (a `422`, or a `403` for a rename
or edit on Strava without write permission, or for removing gear while the server doesn't allow
it). The operation is dropped, its change is undone here (a rename or edit is reverted by the
next pull, which pulls everything after a refusal; a deleted measurement comes back), and a
`SyncIssue` is stored. Settings › Sync lists them until dismissed, and Home has a count that
opens it.

**Shown more prominently (0.30.0).** A change made from a notification's button is sent at once,
usually with the app in the background; refused then, a local notification says so with the
server's reason (`RefusedChangeNotice`), and a tap opens the activity. It names only that
activity's refusals (`SyncStore.refusals(of:since:)`, kept in memory), not other queued changes
refused in the same sync. Home also shows a banner at
the top listing the changes refused since it was last dismissed (`refusalsSeenUntil`, kept in
`UserDefaults` rather than on `SyncIssue`, so the cache's schema doesn't change), with "Show in
Settings" and "Dismiss"; dismissing it leaves them listed in Settings.

### Sending again safely

A request can reach the server and its answer be lost (a timeout, the connection dropping), and
the app then sends it again. So every request that stores something new on the server, one
change or a batch, carries an id the server finds it again by: the client's own (`client_id`,
the row's local id) or one it already has (a Health sample's UUID). Requests that set a value
(a rename, a gear setting, a PATCH) are already safe to repeat.

One added here and deleted before its answer came may be on the server too, and a pull would bring
it back. So a delete drops the queued add only when no try can have reached the server; otherwise
the add is sent again, which answers with the one stored, and the delete follows with its id
(`SyncStore.dropQueued(_:butAdd:)`, 0.49.0). `PendingOperation.lastError` tells: it's set as a try starts,
so also when the app is stopped before an answer, and put back when the try certainly never arrived
(`APIError.neverArrived`: no connection, but not a timeout or a dropped one, `noAnswer`). Once a
pull has found one by its `client_id`, its add is dropped (`SyncStore.dropStoredAdds`): tried again and
given up on, it would take the changes and the delete behind it along, or make another if that one
was deleted elsewhere since. So the automatic retries pull too. A workout given
up on is added again in the same way before it's deleted.

The same id keeps a second tap on Save from adding a second one: a form makes it once, as it opens, and
the store ignores an add with an id it already has (every kind of add since 0.49.1).

Audited for 0.7.0, against the server's 0.49.0:

| Request | Sent again |
| --- | --- |
| `POST /apple-health/samples` (batches, and a backfill's older days, 0.30.0) | Safe: each sample by its UUID in Health, each daily total by its day, a delete by the sample's UUID |
| `POST /apple-health/measurements` (0.46.0) | Safe: each sends its local id as `client_id` (the server's 0.41.0), and is answered with the one stored (`200`). A pull that brings it before then matches it by the same id. |
| `POST /injuries`, `POST /injuries/{id}/check-ins` | Safe: each sends its local id as `client_id` (the server's 0.49.0) |
| `POST /exercises` (0.47.0) | Safe: each sends its local id as `client_id` (the server's 0.91.0); a refresh that brings it before its answer matches it by the same id |
| `PATCH /exercises/{id}`, `DELETE /exercises/{id}` | Safe: they set the fields given, or delete what may be gone. Undoing changes then reads the library's again (`GET`), and both are sent again if that answer is lost |
| `POST /workouts` (0.48.0) | Safe: each sends its local id as `client_id`; a refresh that brings it before its answer matches it by the same id. One refused or given up on and then changed is sent again with that id, followed by the change, since the server answers an id it knows with the one it stored |
| `PATCH /workouts/{id}`, `DELETE /workouts/{id}` | Safe: they set the fields given (exercises and sets all together), or delete what may be gone |
| `POST /routines` (0.49.0) | Safe: each sends its local id as `client_id` (the server's 0.94.0); a refresh that brings it before its answer matches it by the same id |
| `PATCH /routines/{id}`, `DELETE /routines/{id}` | Safe: they set the fields given (exercises and sets all together), or delete what may be gone |
| `POST /auth/register` | Safe: the email is its key, so it takes no `client_id` (the server's 0.76.0). A lost answer is sent once more at once; a `409` then means the first made the account, and logging in with the same email and password finishes it. A `409` whose login is refused means the email had an account already, and says so (0.32.0) |
| `POST /admin/invites` (0.38.0) | Safe: each invite sends its own `client_id` (a new one for each invite made, kept while it's tried again). A lost answer is sent once more at once, and within 10 minutes the server answers the same invite and code (`200`); later it answers `409`, which the app shows, and the next try makes a new invite. |
| `POST /auth/device-login`, `/auth/device-pair` | Safe: the device sends the install's id (`identifierForVendor`) as `client_id` (the server's 0.49.0) |
| `POST /activities/{id}/rename`, `PATCH /gear/{id}`, `PATCH /injuries/…`, deletes | Safe: they set a value, or delete what's already gone (a `404` counts as done) |
| `PUT /rotation/rules` | Safe: it replaces the rules whole, so a second try stores the same (0.12.0) |
| `PATCH /users/me/preferences` | Safe: it sets values, one setting per queued change, so a second try sets the same (queued since 0.22.0) |
| `PUT /users/me/name-presets/{sport_type}`, `DELETE /users/me/name-presets[/{sport_type}]` | Safe: a sport's names are replaced whole, and a removal or a reset of what's already gone changes nothing (0.19.0). Queued in the outbox since 0.43.0, one per sport; a reset stays online |
| `POST /bug-reports` (the server's 0.54.0, older than the oldest supported, so nothing checks for it) | Safe: the bug report screen gives its report one `client_id`, the same on every tap of Send while the report is unchanged, and a new one once it's edited, so an edit isn't taken for the copy already stored (the server's 0.54.0; 0.12.0) |
| `POST /bug-reports` from "Send crash reports" | Safe: each crash or hang's `client_id` is `metrickit-` and a digest of iOS's report, the same on every try, and it's marked sent only once the server has answered (a `200` for one stored before counts), so one whose answer was lost is stored once (0.39.0) |
| `POST /gear/{id}/refresh` | Safe: answers `already_queued` |
| `POST /strava/sync?full=true` | Safe: while one sync is queued or running the server answers with it again (`already_queued`), so a second try follows the same job (online, on a tap in Settings; built in 0.26.0, shown to admins once the server says who they are) |
| `POST /devices/current/test-push` | Sends another notification (rate-limited, online, on a tap): nothing stored |
| `POST /users/me/password` | Never sent again: it isn't safe to (a lost answer may mean the password changed and the old tokens are dead). Online only, on a tap, never queued; with no answer the app says the password may have changed, and to log in with the new one if asked (0.18.0, the server's 0.65.0) |
| `POST /activities/{id}/notify` | Sends its notifications again (online, on a tap): nothing stored, and one still waiting is answered `already_queued` rather than sent twice (0.14.0) |
| `POST /activities/{id}/fetch-details` | Safe: it creates nothing; a second try fetches the same details again, one more Strava call (online, on a tap; 0.23.0, the server's 0.68.0) |
| `POST /activities/{id}/details-job` | Safe: one still waiting for the activity is answered `already_queued` rather than queued twice (0.23.0) |
| `POST /activities/conditions/lookup-missing` | Safe: one job per user at a time, so a second try while it waits gets the same job (`already_queued`), and one after it ran finds only what's still missing (online, on a tap in Settings; 0.40.0, the server's 0.84.0). Settings then follows the job (`GET /jobs/{id}`, 0.43.0) and says what its `result` queued, then the lookups (`GET /activities/conditions/lookup-missing`, the server's 0.88.0) until they're done |

## Logging in

The app logs in with `POST /auth/device-login`, which makes a **device** on the server for this
phone and returns tokens tied to it, plus its push token if it has one. The device carries the
install's id (`client_id`, Apple's `identifierForVendor`), so a login retried after a lost
answer, or a later login from the same install, gets the same device back rather than another. Access tokens last 30
minutes and refresh tokens 14 days; `APIClient` refreshes as needed. If the refresh is refused
(the device was removed, "log out everywhere", a password change elsewhere), the login is
cleared and the app returns to the login screen saying why.

Changing the password in Settings › Account (`POST /users/me/password`, the server's 0.65.0)
asks for the current one too. The server ends every other login and answers this one's new
tokens, which replace the old ones in the keychain: this phone stays logged in, with the same
device, so its notifications keep coming. It's sent once, online only (see the table above). A request
refused while the change is under way (its old token just ended) waits for the answer's
tokens and goes again with them, rather than ending the login. A request belongs to the login
it started under (`APIClient`'s `session`, counting logins and their ends): refused after a log
out, or a new login, it fails, and never goes again with a later login's tokens or ends it.

Or it logs in with a **QR code** from the server's Settings › Logins, following the server's
[Logging in with a QR code](https://jzucker2.github.io/terminator/accounts/#logging-in-with-a-qr-code).
The code holds a link, `terminator://pair?v=1&server=…&code=…`, which the app reads with
`PairingLink` (refusing a link version it doesn't know, asking for an update). It gets there
three ways: the Camera app opens the link in the app (it registers the `terminator` scheme; see
`AppModel.open`), the login screen's scanner (VisionKit's `DataScannerViewController`), or the
code typed in beside the server's address. The app sends the code with its device to
`POST /auth/device-pair` and gets the same device tokens as a password login. A code works once,
for 5 minutes. Opened while logged in, a link changes nothing: the app says to log out first.
The phone never holds an API key: the server keeps those for machines.

Or it **signs up** first (0.32.0), following the server's
[Signing up in the app](https://jzucker2.github.io/terminator/accounts/#signing-up-in-the-app)
(its 0.76.0). The login screen asks `GET /auth/signups` (no login) for the server typed, once
the address stops changing: `closed` hides "Create an account" and says to ask the admin,
`invite` asks for an invite code, `open` asks for none. A server that can't be reached can't
tell: sign-up is offered with an optional code, and `POST /auth/register` says what it allows. The sign-up
sends `POST /auth/register` (`APIClient.signUp`), which answers the user and no tokens, then
logs in with the same email and password as a password login does. Its refusals show the
server's words (a closed server, a missing or used code, too many sign-ups); the email already
taken is told apart from a lost answer as the table above says. An invite from the server's
Admin, `terminator://signup?v=1&server=…&code=…` (`SignupLink`), opens sign-up with its server
and code filled in, from the Camera app or the login screen's scanner; opened while logged in,
it changes nothing and says to log out first. The password field is marked as a new password,
so iOS offers a strong one and saves it, except under `-ui-testing`, where that offer would come
up over the field while a UI test types.

The server's admins can also **make an invite** in the app (0.38.0): Settings › Invite someone,
shown when `GET /users/me`'s `is_superuser` says so (`InviteView`). It sends
`POST /admin/invites` with only its own `client_id` (see "Sending again safely"), for the
server's defaults (7 days, no note), and shows the answer as Admin › Invites does: the link (`link`, the server's 0.76.0) as a QR code (Core
Image's generator), a Share button, and the code. Share sends a message with the link and the
code, and the server's web sign-up page when it has its web app, since a `terminator://` link
isn't tappable in every app. The invite is kept on `AppModel` (`makeInvite`), not the screen,
so one whose answer comes after the admin has left still shows when they come back, and a second
tap while one is being made does nothing; it's that login's only, and never saved. The server
shows a code only once, and listing and withdrawing invites stay on its Admin. It needs the
network, as Devices does.

Log out calls `DELETE /devices/current` (so the phone stops getting notifications), clears the
keychain, stops any sync under way (`SyncEngine.cancelSyncs`, so a pull can't write the old
account's data back), wipes the cache, and forgets the Health anchors (after stopping an upload
under way, which would save its own). It works offline too: the login is forgotten either way.
The first thing it does is end the session (`AppModel.sessionNumber`, 0.31.0): a read still on
its way checks it before storing what it got, so one that answers while the log out is under way
(after the wipe, say) is dropped rather than stored into the emptied cache, and an error from it
isn't shown on the login screen.
Settings › Developer › Reset local data does the same, but stays logged in and pulls again.

## Links from the web app

Since the server's 0.75.0 its web app's pages link to the same thing in the app: **Open in the
app**, `terminator://open?v=1&server=…&page=…`, following the server's
[Open in the app](https://jzucker2.github.io/terminator/ios-app/#open-in-the-app) (0.31.0).
`page` is the web app page's own path, the one `ServerPage` builds for "Open on the server", so
`AppLink` reads it back with `ServerPage(path:)`, and `AppModel.show` opens the screen:

| Page | Opens |
| --- | --- |
| `activities/<id>` | The activity on Activities |
| `injuries/<id>` | The injury's page on Profile |
| `gear/<Strava id>` | The gear's page on Profile |
| `measurements` | Health |
| `rotation` | Home, where the rotation shows |
| `totals` | Totals, over Activities |
| `records` | Records, over every tab (0.33.0; the server's link since its 0.78.0) |

- A link opens only for the server the app is logged in to (`AppLink.isFor`: the same scheme,
  host, port and path, whatever the host's case or a trailing `/`). The address is the one the
  browser used, so another address of the same server (its public domain, its address at home)
  can't be told from another server: the app says which it's logged in to, and opens nothing.
- A link version it doesn't know asks for an update, and a page without a screen (or an id
  that isn't one) says so; logged out, it says to log in first. A link holds ids and the
  server's address only, never a token.
- An activity older than the cache is read with `GET /activities/{id}` and stored, then opens
  as a cached one does (`AppModel.openActivity`, which a notification's Open and an injury's
  course use too). Its page shows "Opening the activity…" meanwhile; one the server no longer
  has says so. Logged out, it does nothing: a notification left from before opens nothing.
  Stored like that, it stays in the cache: a pull drops only what's within its
  window, and the next older page brings it again in its place.
- The server's `tests/app_link_cases.json` writes the format down case by case, and
  `ServerAppLinkTests` checks `AppLink` against a copy of it, as it is.

The widget's tap opens `terminator://home`: Home, whatever tab was open (0.34.0).

**Without the web app.** `GET /client-config` says whether the server has its web app
(`web_app`, its 0.75.0; `WEB_ENABLED`). Without one every page is a 404, so "Open on the server"
is hidden. The answer is remembered on the phone, and forgotten at log out; until the first,
the links show.

## Apple Health

`HealthSync` sends what the backend's [Apple Health page](https://github.com/jzucker2/terminator/blob/master/docs/apple-health.md)
asks for:

- **Measurements** (weight, waist, body fat, lean body mass, BMI, height), with an
  `HKAnchoredObjectQuery` per type: each upload has only what's new, plus the ids of samples
  deleted in Health. Values go in the kind's stored unit, with `source_name`.
- **Daily totals** (steps, walking and running distance, flights, active energy) for the last
  seven days, from `HKStatisticsCollectionQuery` with `.cumulativeSum`, plus running steps (the
  steps inside each running workout), `0` on days without a run.

**Days are Gregorian.** Every `yyyy-MM-dd` the server sends or takes (a daily total's day, an
injury's dates, a check-in, Home's days, the course, totals' periods) goes through `DayKey`,
which reads and writes it in a Gregorian calendar, taking only the time zone from the calendar
it's given, so a phone set to a Buddhist, Japanese or Hebrew calendar sends and reads the same
days as any other; only what's shown is in the phone's own calendar. A cached day's `date` is
worked out again from its key on every pull (`SyncStore.upsertDays`), since a day the server
hasn't changed isn't sent again: one saved under the old reading, or in another time zone, is
put right. Days a phone on another calendar uploaded before 0.25.0 are stored on the server
under that calendar's year; cleaning them up is the server's (roadmap, "Days uploaded under
another calendar").

Uploads are split into batches of 1000. The anchors are saved only after every batch is
taken, so an upload that fails offline is simply made again next time: Health is the queue.
Observer queries with background delivery (hourly) wake the app when Health gets new data.

**Where it's decided (0.27.0).** `HealthSync` (in the package) decides everything: what's
watched, which upload runs, when anchors are kept. It reaches Health only through
`HealthSource`, whose calls are HealthKit's and nothing more (`HealthKitSource` in the app), so
its tests run on the Mac against `FakeHealthSource` (`HealthSyncTests`), and the app's against it
too (`AppModelTests+Health`). Calls overlap only at its waits, and each is safe there:

- Observers start and stop at once, with no wait; background delivery then follows what's
  watched a type at a time, looking again after each wait, so a switch changed meanwhile never
  leaves delivery on for a type nobody watches. At launch each type is told once, whatever an
  earlier launch left. A type HealthKit refuses is asked again the next time observers start
  (a launch or a switch changed), also when that call comes while a pass is under way.
- An upload asked for while one runs shares it if that one sends every group switched on, and
  otherwise waits for it to end and then sends what's switched on then (as saved, not as it
  was when asked). One waiting across a log out or reset sends nothing.
- A group's or kind's switch remembers the last choice asked for, so a permission answer that
  comes late can't switch it back on after it was turned off.

**What the user switches on (0.27.0).** Settings › Apple Health shows "Connect Apple Health"
until Health has been asked, then "Sync with Apple Health" and a switch each for body
measurements and daily totals (`HealthSyncChoices`, kept in `UserDefaults` on the phone, like
the anchors). Only the groups on are asked permission for, read, watched and sent: turning one
off stops its observer queries and their background delivery (`disableBackgroundDelivery`), and
turning it on asks Health about its types (Health asks only about types not asked about before),
then watches and sends it. A group off keeps its anchors, so turning it back on carries on from
where it stopped, nothing sent twice or missed; daily totals send the last week again anyway.
With the sync off, nothing is read and "Send now" is hidden. Health never says whether reading
was refused, so when an upload brings nothing and nothing has ever come from Health on this
phone, Settings says so and links to iOS's Settings. These are the user's choices, apart from
the `healthSync` feature switch (whether the feature is there at all).

**A switch per kind, and when uploads happen (0.30.0).** Under the groups, "Choose kinds" has a
switch for each kind (`HealthSyncKind`: weight but not body fat), kept as the kinds off, so a kind
added later starts on. A kind off is treated as a group off: not asked for, read, watched or sent,
its anchor kept. Running steps are counted from steps inside running workouts, so they're sent
only with steps; steps switched back on ask Health about workouts too. Two more switches:

- **Upload automatically** (on by default): new data sent on its own, from Health's observers,
  a background refresh and a switch turned on. Off, nothing is watched, and only "Send now",
  pulling to refresh on Health and a backfill send (`uploadHealth(automatically:)`).
- **Upload in the background**, shown under it: whether HealthKit may wake the app
  (`startObserving(_:wakesApp:)` turns background delivery off for every type, the observers
  staying), and whether a background refresh sends Health data. Off, uploads still happen while
  the app runs. So background is a choice within automatic, never on its own.

**Sending older days (0.30.0).** Every upload sends the last week of daily totals; measurements
need no backfill, as each kind's first read has no anchor and so sends everything. "Send older
daily totals" (6 months, 1 year, 2 years or everything) sends the daily totals switched on
further back (`HealthSync.startBackfill` and `backfill`):

- Oldest first, 200 days a step (the server's 1000 entries an upload, for five kinds), with a
  second's pause between steps. Everything starts at Health's oldest day for those kinds, never
  before 1990, which the server refuses.
- Its progress (`HealthBackfillProgress`) is saved after each step, so one stopped (by the user,
  iOS, going offline, the app quitting) carries on from the oldest day not yet sent with
  "Continue". Sending a day again is safe: the server replaces a day's totals. A daily total
  switched off meanwhile isn't sent.
- It's one task from its start (`healthBackfillWork`), so Stop stops it while it still reads
  Health's oldest day. A log out or a reset of local data stops it and forgets it, and moves
  `healthBackfillGeneration` on: anything it hears back after that (the start's answer, a step's
  progress) is dropped, so neither can bring it back.
- One at a time. The server doesn't rate-limit Health uploads (its `docs/apple-health.md` has no
  limit), so nothing here waits for a `Retry-After`: a `429`, like any failure, stops it with its
  progress kept.
- It runs inside iOS 26's continued processing task (`HealthBackfillTask`,
  `BGContinuedProcessingTask`, identifiers `<bundle id>.healthBackfill.*` in Info.plist), asked
  for when the user starts it, so it goes on after they leave the app, its progress shown by iOS;
  iOS stopping it (the user cancels it there) stops it as "Stop" does. When iOS won't run one now
  (submitted with `.fail`), it runs while the app is open instead. It's never started again by
  itself: iOS allows these only for something the user started.

**Measurement goals (0.27.0).** A measurement's change since the one before follows the
server's rule (its `docs/apple-health.md`, "Goals"), so the app and the web app agree: worked
out from the stored values; too small to show at one decimal reads "No change"; "the one before"
is the next in the server's order (newest first, then by its id). With a goal (`GET /users/me`'s
`measurement_goals`, cached on the profile, SchemaV12) it's green toward it and red away from it,
said in words too; `keep` counts a change within the kind's `keep_within` (`GET
/apple-health/kinds`, read once per launch and kept in `UserDefaults`) as kept, and isn't
coloured until the server has said. Goals change offline like the other preferences, a kind at a
time (`PreferencesUpdate.measurementGoal`, keyed `preferences:measurement_goals.<kind>`).

**Over a week and a month (0.29.0).** Beside the change since the one before, each measurement
shows its change against the last one on or before the day 7 and 30 days back
(`MeasurementChange.over`), saying how many days it covers after a gap, and nothing further
back than 10 and 45 days. The rule is the server's (its 0.74.0, "Against a week and a month ago"
in its `docs/apple-health.md`), worked out here from the cache so it shows offline and with
changes queued; `ServerMeasurementChangeTests` checks it against the server's
`tests/measurement_change_cases.json`, copied as it is.

- **Days are the phone's, not the account's.** The server counts the days in the account's time
  zone (or its own `TIMEZONE` until one is picked); the app counts them in the phone's, the zone
  the list shows each measurement's date in, so the days it counts are the days you see. When the
  two zones differ, a measurement near midnight falls on another day for each, so the app and the
  web app can compare it with different earlier ones, or one shows a change and the other none
  (just inside 7 days back for one, just outside for the other). Home's week does the same (see
  "The cache"). The user's decision (0.29.0); counting in the account's zone instead would mean
  passing it to `DayKey(date:calendar:)` for both the row and the ones before it.
- Days are counted by the date alone (`DayKey`), so a clock change between the two never makes
  one more or less.

## Push notifications

The server's [push notifications](https://jzucker2.github.io/terminator/push-notifications/)
page is the contract; the app reads payload version 2 only (`PushPayload.supportedVersion`), and
ignores any other. At launch the app registers its categories (`terminator.run.shoes`,
`.run.rename`, `.workout`, `.yoga`, `.test`) and, if notifications are allowed, registers with
APNs. The token goes to the server with the
login, and again with `PATCH /devices/current` whenever iOS hands one out, with
`push_sandbox: true` in Debug builds. Both say `push_payload_version` (2), so the server
holds a newer payload version back from this phone rather than sending what it would ignore.

A run gets two notifications, its shoes (`terminator.run.shoes`) and its name
(`terminator.run.rename`), because iOS shows one kind of action well on a notification: a text
field would swallow the list of shoes. A run's name notification and yoga's have one Rename
text action, the same every time, registered with their categories. The other buttons differ
for each notification (a run's shoes, a workout's name presets), so the **Notification Content
Extension** (`NotificationContent/`, for `terminator.run.shoes` and `terminator.workout`)
builds them from the payload (`PushPayload.choices`) and sets them on
`extensionContext.notificationActions`. The identifiers are the server's: `shoes:<id>`,
`preset:<index>` and `rename`. While the "Notification actions" switch is off, the app
also registers a `terminator.actions-off` category, which the server never sends: the extension
can't read the app's settings, so it looks for that category and then adds no buttons.

The extension only shows buttons. A tap wakes the app in the background (no `.foreground`
option), and `AppModel.handleNotification` reads it (`PushAction`): shoes become an edit
(`gear_id`), a preset a rename with `preset: true`, typed text a rename. Each goes through the
outbox and syncs at once, without opening the app; a refused one shows in Settings › Sync on
the next launch. So the extension never calls the server and needs no login: no app group and
no shared keychain. Tapping the notification itself opens its activity.

The notification center's delegate methods are the completion-handler forms, not the async
ones: an async one can finish on a background thread, and UIKit asserts when its answer
arrives there. They answer on the main thread and do the work on the main actor.

A **sample** (Settings › Notifications › Send a sample: `POST /devices/current/test-push` with
`kind`) is a real activity's notifications with `sample: true` in `terminator`. Its buttons
change nothing (`SampleTry`). The app sends the button's real request with `?dry_run=true`, so
the server runs every check and answers with the activity as it would be, or refuses as it
would. It doesn't go through the outbox, since nothing is to be kept. A local notification then
says what came back.

Each kind of notification has its own switch on the server (`notify_run_shoes`,
`notify_run_rename`, `notify_workout`, `notify_yoga`, with when one of each was last sent), and
"For every run" (`notify_run_always`, the server's 0.61.0) goes with them.

**Preferences offline (0.22.0).** Every preference kept on the server changes from the cache and
through the outbox, like gear's settings: units, the week's first day and the daily step goal
(Settings › Preferences), the notification switches and the post-run stretch. The profile
(`CachedProfile`, SchemaV9) holds them all, when each kind was last sent, and the server's
preferences as last pulled or answered (`serverPreferences`, JSON of `Preferences`), so Settings
works offline and from the first draw. A change (`SyncStore.changePreferences`) is queued a
setting at a time (`OutboxOperation.updatePreferences`, keyed `preferences:<field>`, split by
`PreferencesUpdate.parts`), so a newer change to the same setting replaces it and a refused one
undoes only itself. What's shown is always the server's copy with every queued change on top,
oldest first (`SyncStore.showQueuedPreferences`), worked out again after a pull, an answer or a
refusal: a pull never loses a change still queued, and a refusal shows the server's value again
without the network and says so in the sync banner. While a change waits, the profile's
`syncState` is `pendingUpdate`, and each section of Settings with one of its own preferences in
the outbox says it hasn't been sent (`PreferenceGroup.waits`, from the queued operations' keys,
so it shows before the first pull too), as gear's settings do. A sync follows each change, so
its pull brings what the change affects (Home's week and goal, which runs miss a stretch).
Before the first pull after updating to 0.22.0 the switches and the server's copy are nil (a
lightweight migration adds them empty): Settings shows the switches once that pull has run, and
a change made before it goes on what's shown. 0.23.0 (SchemaV10) adds the server's 0.68.0's in
the same way: "A Strava sync finishing", "Checking in on an injury" and the reminder's hour,
with when each was last sent. They're optional in `Preferences` too, so a server copy stored by
0.22.0, without them, still reads, and shows them once a pull fills them in. 0.24.0 (SchemaV11)
adds the account's time zone (the server's 0.69.0's `time_zone`) the same way: `""` while the
account uses the server's, which is what Settings sends to go back to it. The app still sends
the phone's zone (`tz`) on Home and the rotation, so they follow the phone's days wherever it is;
the account's is for what the server works out alone (Totals, injuries' days, the check-in
reminder's hour). 0.27.0 (SchemaV12) adds the server's 0.71.0's measurement goals (as JSON) and
whether the user is one of its admins (`is_superuser`, never queued) the same way.

**Notifications about no activity (0.23.0).** A sync finishing and a check-in reminder carry no
`activity_id` and offer no buttons. A tap opens what they're about
(`AppModel.openFromNotification`): Activities for a sync, and for a reminder the injury's page
on Profile (`openedInjuryID`, by its server id), or Profile's list when it names several.

**An activity's full details (0.23.0).** A sync stores Strava's summary; the activity's page
offers to get the rest until the server has them (`details_fetched_at`). It's online only, on a
tap, like sending notifications again: `POST /activities/{id}/fetch-details`, whose answer is
stored as it is (`SyncStore.storeActivity`, with any queued change shown on top), and on a `429`
(Strava's limit used up) `POST /activities/{id}/details-job`, whose result a later sync brings.
Once it has them the page offers to get them again (an activity changed on Strava since).

What they bring is kept with the activity (0.24.0, SchemaV11), so it shows offline: calories,
temperature and perceived exertion come on every activity, in a page and in `/changes`; laps,
splits and best efforts only in the activity's own answers (`GET /activities/{id}` and
`fetch-details`), as Strava's own payload (`raw`). The app reads those leniently
(`ActivityDetails`: a part of another shape is left empty, never failing the activity) and
stores them as JSON (`detailsData`) with the `details_fetched_at` they came with. When a sync
says the server has newer ones than that (fetched on its own, in the background, or from another
phone), the page reads them from `GET /activities/{id}` as it opens
(`CachedActivity.needsDetails`, `AppModel.loadDetails`): quietly, online only, and again next
time it opens if that failed. One asked for while a read is on its way is read once that ends,
and an answer older than what's stored (an earlier `details_fetched_at`, which the server only
moves on) is dropped, so a slow one can't put back what a later fetch or sync replaced.

The name presets (`GET /users/me/name-presets`, 0.43.0) are one row, `CachedNamePresets`, kept
as JSON like the rotation's rules, and each pull fetches them after the rotation, so renaming,
the context menu, the rotation's editor and an injury's course offer them offline. A change is
one sport type's names (`NamePresetChange`, cleaned and checked as the server's `presets.py`
checks them), queued one per sport (`changeNamePresets`, keyed `namePresets:<sport>`), so a
newer change to a sport replaces one queued before, except one being sent; it's sent as `PUT
/users/me/name-presets/{sport}`, or `DELETE` for no names. The row keeps the server's presets
beside the shown ones, and shows every queued change on top of the server's, oldest first
(`SyncStore.showQueuedNamePresets`), so a refused one gives that sport's back and the others
stay. Going back to the defaults (`DELETE /users/me/name-presets`) is online only, since only
the server knows them (its `DEFAULT_PRESETS`, which no endpoint sends), and is refused while a
change waits, which would land on top; its answer is stored as the server's
(`SyncEngine.resetNamePresets`). A change to them changes which activities miss a name, so the
sync after it's sent pulls activities again (`refetch_activities`).

The **post-run stretch** (the server's 0.56.0) has a section of its own in Settings, cached and
changed offline like the other preferences (`stretch_reminders`, `stretch_window_h`, `run_stretch_notified_at`): its
switch also decides whether a run is missing a stretch at all, so it isn't greyed out with the
notifications. A change to either changes which runs miss one, old ones too, so the pull after
it's sent brings them. A run missing one shows "Needs a stretch" (`ActivityGap.stretch`, stored in
`missingRaw` like the rest, so no schema change); since a stretch is another activity (a
workout named with "stretch"), a tap on it in Home opens the run rather than Rename or Edit,
unless the run is missing something it can fix. Its reminder (`terminator.run.stretch`) has no
buttons, and a tap opens the run.

Acting on one of a run's two leaves the other, which still asks for its part. When a name or
shoes are given some other way (in the app, or from the other notification), `AppModel` removes
the delivered notification that asked for them, by the collapse id the server gives it
(`DeliveredNotification`): `<activity id>:rename` or `:shoes` for a run's, the activity's id
for a workout's or yoga's.

To try a notification in the simulator without a server:

```bash
xcrun simctl push booted docs/samples/run-shoes.apns   # or run-rename.apns, run-stretch.apns, workout.apns, yoga.apns, sync-done.apns, injury-check-in.apns
```

## The widget

The Home and Lock Screen widget (`Widget/`, 0.34.0) shows today's steps toward the goal and this
week's activities. It's a process of its own and can't open the app's store (SwiftData would
then have two writers) or use its login, so the app hands it a snapshot instead:

- `SyncStore.widgetSnapshot` works it out from the cache as Home does (`HomeSummary`: the week
  from the account's week start, runs of every kind as one, changes still queued on top, a day
  waiting to be deleted not counted), off the main thread.
- `AppModel.updateWidget` writes it as `WidgetSnapshot.json` in the app group's container, after
  each sync and as the app goes to the background (for changes made since), and reloads the
  widget only when what it shows changed: iOS limits how often a widget reloads from the
  background. A log out deletes the file, and the widget asks to open the app.
- The widget never calls the server. Its timeline has an entry for now and one for when the
  snapshot goes out of date by itself: at midnight its steps are yesterday's and show as none,
  and once the week has ended its totals show as none, until the app syncs again.
- **Which sports** (0.35.0): Edit Widget's "Sports" (`ChooseSportsIntent`, an App Intent the
  widget reads, the app not involved) chooses some. None chosen, it shows the week and its
  sports as Home does; with some, only those, in the order chosen, each even with nothing this
  week, and the week's count and sums only theirs (`WidgetSnapshot.shown`). So the snapshot
  keeps every sport of the week, and every sport in the cache (`sportsDone`) for the choices:
  Running (runs of every kind as one), the common sports, then any other done.
- Steps are a health value, so the file stays in the app group's container on the phone,
  protected until the first unlock after a restart (as the store is), so the Lock Screen's
  widget can read it on a locked phone. UI tests' fake server writes no snapshot, so a test run
  never replaces the phone's widget.

## Crash and performance reports (MetricKit)

iOS reports on the app itself through MetricKit (0.39.0): a crash, a hang, too much CPU or disk
writing, a slow launch, as soon as it has them (usually at the next launch), and each day's
figures (launch time, hangs, peak memory, crashes and terminations, time in the foreground).
The app uses iOS 27's `MetricManager`, whose `diagnosticReports` and `metricReports` are async
streams of Sendable values; the older `MXMetricManager` and its subscriber are deprecated.

- `MetricKitReceiver` (`App/Diagnostics/`) listens from launch (not under `-ui-testing`) and
  turns each report into the package's records, `AppDiagnostic` and `DailyMetrics`
  (`Support/AppDiagnostic.swift`), so everything after it is tested on the Mac, where MetricKit's
  types can't be made. A diagnostic keeps its facts and each thread's frames (binary, offset
  into it, address), the thread it's about first and cut to a few hundred frames. An
  Objective-C exception's message is left out: code can put anything in it.
- `DiagnosticsStore` (an actor) keeps them in one JSON file in Application Support, apart from
  the cache: they're about the app, not the account, so logging out keeps them. The newest 20
  diagnostics and 14 days of figures; which have been sent; and Settings' switch. Each
  diagnostic's id is a digest of what's in it, so one iOS hands over twice is kept once. The file
  is protected until the first unlock after a restart, and iOS can launch the app in the
  background before that: then nothing is written over the file it couldn't read, and what came
  meanwhile is merged into it once it can be read.
  `AppConfiguration.diagnostics` is the phone's, or a new one in a folder of its own for the
  fake server, so a test never sees the phone's.
- **Every bug report** gets a section, "Crashes and performance (from iOS)", and the latest
  crash's whole report (or else the latest hang's) after the facts, before the logs
  (`MetricKitReport`, `BugReport.appendix`).
- **"Send crash reports"** (Settings, off until turned on): each new crash or hang is sent as a
  bug report, through the same `POST /bug-reports`, with `source: "crash_report"`
  (`AppModel.sendCrashReports`, `AutomaticCrashReport`). It needs a login and the network, as a bug report the user sends
  does, so not the outbox: each sync ends by sending what's waiting (so logging in, returning to
  the app and pulling to refresh do), once it knows whether the server answers, and a report
  that comes while others are being sent goes once they're done, unless that send failed (then
  the next sync tries). Turning the switch off is saved at once, and stops a send under way
  before its next report. Without logs, which would be
  of a later launch; only reports of the last 7 days; and a `429` or `409` stops it until the
  next try. A `422` (too big) marks it as never to send.
- **What the server does with them.** `source` (the server's 0.85.0) marks them as crash
  reports on Admin and in its metrics, and they have limits of their own (10 a day, 20 stored),
  so they can't use up a person's. The app sends at most the server's 10 a day (3 before 0.40.0,
  when it still supported servers that counted them as a person's). Somewhere for the daily
  figures is still to come ([terminator#120](https://github.com/jzucker2/terminator/issues/120)).
- **Which crash it is** (`signature`, the server's 0.86.0, which shows repeats as one on Admin):
  `v1:` and a digest of the kind, the exception and signal, the binary it stopped in (by name),
  and the first 5 frames in the app's own binary (by offset), the same on any day and phone
  (`AppDiagnostic.signature(appBinary:)`). Not the `client_id`, which is the report's and differs
  each time. Load addresses and system offsets are left out (they change each launch and each
  iOS version); a new build moves the app's offsets, so it starts a new group.

## Feature switches

Each `FeatureFlag` takes the first value it finds: the phone's (set in Settings › Developer),
the server's (`GET /client-config`), then the app's default. Both are kept in `UserDefaults`,
under separate keys, so the code checking a switch (`isEnabled()`) needn't know where it came
from. The server's are read beside each sync (`AppModel.loadClientConfig`), and the answer
replaces the last: a switch it leaves out goes back to the default, and features the app
doesn't know are ignored. Offline or failing, what it said last stays; logging out forgets it,
since the next server may differ. An answer that arrives after its session ended is dropped
(`AppModel.sessionNumber`), so it can't bring back what logging out forgot. After each change, what's running is made to match: the
notification categories are registered again when they no longer match the actions switch
(`PushRegistrar.registerCategoriesIfChanged`), and Health's observers are started if Health
sync is on. Background refresh is read only at launch, so a change to it from the server takes
effect at the next one.

## Testing without a server

`FakeTerminatorServer` implements the endpoints the app uses, in memory, with the server's
status codes. It's an `HTTPTransport`, so `APIClient` runs unchanged against it. It can go
offline (`isOffline`), expire tokens, or answer every request with a status
(`forcedStatus`). The package tests use it with an in-memory SwiftData store. The UI tests
launch the app with `-ui-testing`, which uses it too (any email, password `password`).

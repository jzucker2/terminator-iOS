# Features

What the app does, by screen and by what runs behind it. The screenshots show the built-in fake
server's made-up data (`make screenshots`).

<img src="images/home.png" alt="Home: today's steps, the workout rotation and this week's totals" width="240">
<img src="images/activities.png" alt="Activities: the list, with Totals, Records and the filter" width="240">

- **Sign up** in the app, on a server that takes sign-ups (with an invite code when it asks for
  one), and log in at once. An invite link or QR code from the server's Admin opens sign-up with
  the server and code filled in ([Signing up and invites](getting-started.md#get-an-account-signing-up-and-invites),
  and the server's [Signing up in the app](https://jzucker2.github.io/terminator/accounts/#signing-up-in-the-app)).
- **Invite someone** (the server's admins): Settings › Invite someone makes an invite, shown as a
  QR code to scan and the code, with a Share button that texts or emails the link and code.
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
  Touch and hold one in the list to rename it with a preset, pick its shoes (a run, walk or hike)
  or bike (a ride), or send its notifications again, without opening it; a workout or yoga has no
  gear to pick there, though Edit still offers all of it. Filter the list by sport (or "Running, every kind"),
  gear and date, which it remembers between launches, and see
  totals of what the filter matches per week, month or year, charted by sport or by name preset
  (0.41.0; only activities named with a preset count there), which need the network. An activity's page can have the server get its full details from Strava, which a
  sync leaves out (the description, laps, splits and best efforts among them), or in the
  background when Strava is busy, and get them again once it has them. They're kept with the
  activity, so they show offline, with its calories, temperature and perceived exertion.
  A sync keeps the newest 600; scrolling past them reads older ones from the server, and keeps
  them too. Settings › Sync › Saved data shows how much is saved and how big it is, and frees up space by removing the older part, once you confirm (it then doesn't show offline until it's read again). An activity's page shows its best efforts (with Strava's PR rank), splits and laps,
  as the server's web app does.
- **Route** (0.41.0): an activity recorded with GPS shows its route on Apple's map, or as its
  outline alone, north up, as the server's web app draws it, with its start and finish, and the
  Garmin device it was recorded on, as Garmin asks. Kept with the activity: offline, the
  outline shows, since the map needs the network. The map's tiles come from Apple, which sees
  the area shown; the outline sends nothing anywhere.

  <img src="images/activity.png" alt="An activity's route on a map" width="240">
  <img src="images/activity-shape.png" alt="The same route as its outline, north up" width="240">
- **Weather and air quality** (0.40.0): an outdoor activity's page shows the conditions at its
  start, as the server looked them up from each source you turned on in Settings: the weather
  from the National Weather Service and the air quality from AirNow (the US only), and both from
  Open-Meteo's models (anywhere), side by side, in your units, with the AQI in words and its
  colour, and each source's credit. Kept with the activity, so they show offline. Each source is
  off until you turn it on, since it sends the start's location to that service; Settings shows
  only those the server has set up, and **Look up missing** asks the server for activities
  without them, then says what it queued: how many activities were missing some, the lookups
  queued, and the older ones left for a later hour; then how far the lookups have got and,
  once they've all run, what they found (0.43.0). Opening Settings picks up lookups still
  under way from before the app opened. Since 0.42.0 the rows in Activities and Home's week show a few of them too: the
  temperature and the weather in words, and the AQI with its category and colour, from the
  source the server picks (observations first), with that source's credit under them in the
  server's words. They come with each sync (the server's 0.87.0 and later), so the rows need no
  request of their own, and show offline.

  <img src="images/activity-conditions.png" alt="Conditions at the start: the weather and air quality from each source, with their credits" width="240">
- **Records:** your fastest three efforts at each distance (400m, 1K, 1 mile, 5K and so on), all
  time or in a year, from Activities or Profile; each opens its run. It says how many runs have
  no full details yet, so their best efforts may be missing, and lists them. The last answer is
  kept, so it shows offline.
- **Health:** body measurements and daily step totals from Apple Health, each with a chart over
  a month, three months, a year or all of it (steps with your goal): "All" reads the rest of
  the history from the server once, and keeps it. Each measurement
  shows its change since the one before, green toward your goal for it and red away (goals are
  picked in Settings, lose, gain or keep), and its change over about a week and a month, as the
  server's web app has them, for daily weigh-ins. Add one by hand with + (a waist measured with
  a tape), offline too. Swipe to delete.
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
  check-ins beside each day's activities, narrowed to sports or presets (needs the network). A
  current injury's page offers to pause workouts in your rotation that would make it worse
  (0.43.0). Set up the workout rotation: a day for each of your name presets,
  workouts paused for a while, a routine for any of them (0.49.0), and whether Home shows it.
  See each pair of shoes' or bike's distance and use, whose default it is (Strava's or your
  own), make it your default, retire it, or mark it for runs. All of it works offline.
- **Exercises:** the server's library of 897 exercises and 290 yoga poses (0.47.0), opened from
  Profile. Search by name (a pose's Sanskrit name too) and filter by kind, muscle, equipment,
  category and level. Each has a page: what it works, how it's done, and for a pose its cues,
  easier ways and when to avoid it, with the credit its licence asks for. Once you've logged it, its
  page has your best sets and a chart of how it's going (0.49.0; needs the network). Add your own, or change
  one of the library's (your notes, how long you hold it), which only you see and can undo. The
  library is saved on the phone the first time it's opened; after that it all works offline.

  <img src="images/exercises.png" alt="Exercises: the library, with search, the filter and +" width="240">
  <img src="images/exercise.png" alt="A yoga pose's page: its names, what it works and how it's done" width="240">
- **Workouts:** log what you did (0.48.0): exercises and poses from the library, each with its sets
  (reps, weight in your units, seconds) and a note, on any day up to today. Log one from an activity's
  page, which then shows it, or on its own from Profile › Workouts, which lists them all. One logged
  on its own can be attached to one of that day's activities, then or later (0.50.0), also from the
  activity's page. Start one from last time, or do an old one again, and it's filled in with what you did;
  an exercise you add offers its last sets (0.51.0). It works
  offline, and those logged on the web come with each sync (0.49.0). If the server refuses one, it stays on your phone with the reason, to put right and
  save again.

  <img src="images/workout.png" alt="A workout: its exercises, each with its sets" width="240">
  <img src="images/workout-edit.png" alt="Editing a workout: each exercise's sets, with reps, weight and seconds" width="240">
- **Workout totals** (0.49.0): from Workouts, what they add up to by week, month or year: volume,
  sets, reps, time or workouts, for any dates and muscle, with each muscle's and each exercise's
  share. The server adds them up, so it needs the network.

  <img src="images/workout-totals.png" alt="Workout totals: volume by week, and by muscle" width="240">
- **Routines** (0.49.0): exercises in order with the sets to aim for, from Profile › Routines. A few
  are built in; add your own, copy a built-in one to change it, or save a workout as one. Start a
  workout from a routine and it's filled in, to change what went differently. Tie one to a name preset
  in your workout rotation, and Home offers to start today's; logging exercises for an activity with
  that name fills it in too. It all works offline.

  <img src="images/routine.png" alt="A routine: its exercises, each with the sets to aim for" width="240">
- **Offline mode:** everything is cached in SwiftData. Changes made offline (renames,
  edits, deletes, gear settings, injuries and check-ins, exercises, workouts, routines, the rotation, preferences, name presets
  and notification switches) show at once, are queued, and are sent in order when the server can be
  reached. Deletes go both ways. Each sync pulls only what changed since the last (pull to
  refresh pulls everything). See [Architecture](architecture.md#offline-mode).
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
  remove a sport, or go back to the defaults). Units, the week, the time zone, the goal and the
  name presets change offline, like the notification and stretch settings; going back to the
  presets' defaults needs the network, since only the server knows them.
- **Get everything from Strava again:** for the server's admins, Settings › Sync has the server
  pull every activity from Strava again, follows it while the app is open, then pulls what it
  brought. When an ordinary update was already under way, it says so, follows that, and asks
  for everything once it's done.
- **Developer settings:** feature switches (the server's defaults, which the phone can
  override), refreshing the login tokens, resetting local data, breaking the saved data on
  purpose to test Start Over on a phone, and links to this app's docs and the server's.
- **About and Report a bug:** Settings › About has the app's version, build and commit, the
  server's version, and both time zones, the one the server uses for you and the phone's (with what follows
  which when they differ), and links to what's new in this version, the roadmap (on the docs site)
  and the source code. Report a bug (in Settings, and on the login screen) is what you write, plus
  the versions, sync state, settings and recent logs, shown in full and shared as a text file
  through the share sheet. Logged in, it can also be sent to the server, for its admins to read
  on Admin › Bug reports.
- **Crash and performance reports** (0.39.0): what iOS reports about the app (MetricKit), its
  crashes and hangs with where in the app they happened, and each day's launch time, hangs,
  memory and crashes, goes in every bug report. With **Send crash reports** on (Settings, off
  until you turn it on), each new crash or hang is also sent to the server's admins as a crash
  report, at most 10 a day (the server's limit for them, 0.40.0; 3 before), with no logs or
  health data. The server shows them as crash reports, counts them apart from the bug reports
  you write, and shows repeats of the same crash as one, with a count.

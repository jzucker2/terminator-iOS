# Testing, and keeping the tests fast

How the tests are run, where their time goes, and every attempt to make them faster: what
worked, what didn't, and why. Read it before changing how the tests run (the Makefile's test
targets, `.github/workflows/ci.yml`) or adding UI tests, and add to it when you try something.
AGENTS.md has the rules ("Tests", "CI splits the app's tests in three", "Keep the tests fast",
"UI tests must not be flaky"); this page is the record behind them.

## The tests

| Tests | Framework | Where | Command |
| --- | --- | --- | --- |
| Package (`Packages/TerminatorKit/Tests`) | Swift Testing | the Mac, no simulator | `make test-kit` |
| App unit tests (`AppTests/`) | Swift Testing, hosted in the app | simulator | `make test-unit` |
| UI tests (`AppUITests/`) | XCTest, the app launched with `-ui-testing` | simulator | `make test-ui` |

The UI tests run the app against the fake server built into it (`-ui-testing`), never a real
one. Those not about logging in launch logged in (`-ui-testing-logged-in`, through the same
login code), so only `LoginUITests` types a login. Animations are off in UI tests. A class whose
tests need the fake server set up otherwise adds its own arguments (`extraLaunchArguments`):
`QuietDayUITests` launches with `-ui-testing-quiet-day`, which takes today's activity and steps
away, to see what Home says on an empty day. Arguments apply to a whole class, since the app
launches in `setUp`.

To send the running app a link (`terminator://open?...`) in a UI test, use
`XCUIDevice.shared.system.open(url)`, which opens it as the system would. `app.open(url)`
delivered nothing in 0.33.0's tries. `xcrun simctl openurl` does deliver it, but behind an "Open
in Terminator?" prompt that stays on the simulator until something taps it, and a later test
can tap it and open the wrong link. (0.33.0 used this to check that a link opening Records while
Totals is open, or the other way round, works: SwiftUI closes the first sheet before opening the
second, so the app needs nothing for it.)

## How CI runs them

- **SwiftLint, the package tests and the secrets scan** each run in their own job. A run uses
  5 macOS jobs (SwiftLint, the package tests, three shards), GitHub's limit at once for the
  account; the secrets scan and the small jobs run on Linux.
- **The app's tests** run on three macOS runners at once, as `make test-shard SHARD=1`, `2` and
  `3`, the same commands as on a Mac. Shards 1 and 2 are the UI test classes in the Makefile's
  `SHARD_1_CLASSES` and `SHARD_2_CLASSES`; shard 3 is everything else, the unit tests included,
  so a new test can't be left out. A shard fails if it ran no tests, and `make test-shard`
  fails if a class is listed twice or a list names a
  class that doesn't exist. `ScreenshotUITests` is in shard 3 too, as a skip: it throws
  `XCTSkip` before launching the app unless `make screenshots` runs it (with `SCREENSHOTS_DIR`),
  so it costs no time there. Its one fixed pause, for the map's tiles, runs only then.
- **A shard builds, warms up the simulator, then tests** (`build-for-testing`,
  `scripts/warm-up-simulator.sh`, `test-without-building`). The warm-up boots the simulator and
  launches the app with `simctl` until a launch takes under 15 seconds (at most 6 launches), so
  the slow first launch on a fresh runner happens where nothing times out ("Known flakes"). CI
  builds unsigned and without Xcode's code index.
- **A test that failed only because the simulator didn't launch the app runs once more**
  (`scripts/retry-launch-failures.sh`), in a second `xcodebuild` of just those tests; any other
  failure fails the shard with no retry ("Known flakes", and AGENTS.md's rule).
- **A stall is sampled as it happens** (`scripts/watch-ui-stalls.sh`, from 0.44.0): beside the
  tests, a watcher samples the app's threads when XCTest has waited 15 seconds for it to go idle,
  and the shard's results, log and samples are kept as `test-results-<shard>` then, as when it
  fails. It costs nothing until a stall: one look at the log's last line every 5 seconds.
- **"App build, unit and UI tests"** passes only when every shard passed (or all were skipped
  because only docs changed, `scripts/ci-changes.sh`). It's the check to require on master.
- **Runs are cancelled** when a newer commit is pushed to the same branch (`concurrency`).

## Where the time goes

On GitHub's `xcode-27` runners (0.8.1 to 0.8.3), per shard:

| Phase | Minutes |
| --- | --- |
| Setup: checkout, Xcode, the pinned tools | under 1 |
| Building the app and the tests | 0.8 to 1.8 |
| The simulator's first boot and the app's install | 2.4 to 6.2, on identical runners |
| Testing | with two shards 3.8 to 6; with three about 2.5 to 4 |
| **The shard's job** | **6 to 12.5** |

- Each UI test costs 15 to 45 seconds on CI (about 7 seconds of it launching the app), and a
  unit test a fraction of one. The slowest UI tests are about a minute.
- The package tests take about 1.5 minutes; locally, `make test-ui` takes about 4.5.
- **The runners vary.** The same commit's times swing by a few minutes between runs, depending
  on the machine GitHub hands out (it sometimes posts a notice that macOS runners are short).
  Compare phases, not just totals, and run again on the same commit before calling a
  difference of a minute or two real.
- **The build and the boot are paid by every shard**, about 5 minutes each. Only the testing
  is divided between shards, and the run waits for its slowest shard, so **the boot's spread
  (2.4 to 6.2 minutes) is now bigger than what another shard can save.** One run's total says
  little; compare the testing phase, and the totals over a few runs.

## Balancing the shards

The run takes as long as its slowest shard, so the shards' testing should be about even, and
they drift: tests get added (to the last shard, which takes anything not listed), and some get
slower. Rebalance when they do, in the change that made them drift if you can.

- **Measure:** `scripts/shard-times.sh` (the latest run on the branch) or `scripts/shard-times.sh
  <run id>` prints each shard's build, boot and testing, and the seconds each UI test class
  took, plus the rest (the unit tests and the overhead between tests).
- **Judge by the testing phase**, not the job's total: the simulator's boot varies from about
  2.4 to 6.2 minutes between identical runners, which would make a balanced split look off.
- **When:** one shard's testing is more than about a minute longer than another's, on two runs
  (one run can be a slow runner); any shard's testing passes about 5 minutes; or a change adds
  UI tests (check the last shard).
- **How:** move a whole class between `SHARD_1_CLASSES`, `SHARD_2_CLASSES` and the last shard,
  never single tests. Aim for each shard's testing within about 30 seconds of the others'. When
  one class is too long for any shard (Settings is the longest, at about 3.7 minutes), split it
  into two classes by what they test, each standing alone.
- **Afterwards:** check every test still runs once (the shards' "Shard N ran X tests" lines add
  up to the total), and add the rebalance below with the times before and after.

| Release | Split (shard 1; shard 2; the rest) | Testing, minutes | Why |
| --- | --- | --- | --- |
| 0.49.1 | Not changed | Eight full runs of 0.49.0 (#91 and master), medians: 6.4, 6.3, 6.1 (from 5.6 to 11.8, 5.2 to 9.1, and 4.7 to 8.3). With Exercise (53 to 94 seconds) in shard 3, from the same runs' class times: 6.4, 5.1, 7.4, and the slowest shard 8.9 minutes on average against 8.5 | Moving `ExerciseUITests` to shard 3 was planned from one run, where shard 3 had been the quickest (4.7). Over all eight it would have made shard 3 the long one. All three are over 5 minutes, so moving a class can't help: what's left is the stalls (below), and the unit tests in shard 3, which took about 150 seconds instead of 60 on three of the eight |
| 0.45.0 | Settings, Home; Login, Preferences, Injury, QuietDay; Profile, Activity, unit tests | Before, 0.44.0's three runs (#79): 5.7, 4.8, 4.9; 4.5, 4.2, 5.7; and 4.3, 4.9, 6.9 (the class times in 0.44.0's row). After, from those class times: about 5.7, 5.0, 4.7; 4.5, 4.6, 5.3; and 4.3, 5.5, 6.3 (4.5 without the unit tests' slow run). Its first run (#80): 4.7, 5.0, 4.8 (Settings 214, Home 67; Login 180, Injury 51, Preferences 40, QuietDay 27; Activity 141, Profile 95 and the rest 53), with the 174 tests all run once | Shard 3 passed 5 minutes on two of the three runs, and was 2.6 minutes longer than shard 1 on the last. Most of that last run was the unit tests taking 145 seconds, on a runner slow for those two minutes only (its UI classes ran at their usual speed), but shard 3 is also where new tests land, so QuietDay (14 to 34 seconds) moved to shard 2, the lowest on average (4.6 minutes). Profile (48 to 109) would have made shard 2 the long one, and shard 1 has the Settings stall to absorb |
| 0.44.0 | Settings, Home; Login, Preferences, Injury; Profile, Activity, QuietDay, unit tests | Before, 0.43.0's three full runs (#77): 6.6, 5.5, 4.3 (Settings 392 seconds, one stall opening it; Login 164, Home 72, Injury 49, Preferences 45; Activity 125, Profile 66); 3.5, 6.8, 5.2 (Settings 211; Login 176, Preferences 103, Home 71, Injury 54; Activity 160, Profile 76); and 3.9, 6.6, 4.9 (Settings 230; Login 198, Home 78, Preferences 67, Injury 55; Activity 134, Profile 71). After, from the last two runs' class times: about 4.8 to 5.1, 5.3 to 5.6, and 4.9 to 5.2. Its first two runs (#79): 5.7, 4.8, 4.9 (Settings 291, its runner slow throughout but no stall; Login 184, Injury 61, Preferences 43; Activity 138, Profile 48) and 4.5, 4.2, 5.7 (Settings 207, Home 60; Login 164; Activity 158, Profile 109, against 48 on the run before). Shard 2 is under 5 minutes on both; to judge again on the next runs, since each of the others passed 5 once on a slow runner. Its last run (#79): 4.3, 4.9, 6.9 (Settings 193, Home 64; Login 189, Injury 59, Preferences 44; Activity 127, Profile 82, QuietDay 34, and the unit tests 145 seconds against 27 to 50 on the eight runs before) | Shard 2 passed 5 minutes on all three runs, about 6.6 to 6.8 on the last two, while shard 1 took 3.5 to 3.9 without a stall. Home (71 to 78 seconds) evens them best; Injury (about 50) would have left shard 2 near 5.8. A stall opening Settings ("Settings keeps the app busy as it opens") now costs shard 1 a little more |
| 0.47.0 | Settings, Home, Profile; Login, Preferences, Injury, QuietDay, Exercise; Activity, unit tests | Before, three of #82's runs: 4.8, 4.7, 4.0; 3.4, 5.5, 6.2; 4.6, 4.6, 7.0 (the last: Settings 211 seconds, Home 64; Login 167, Injury 46, Preferences 40, QuietDay 17; Activity 184, Profile 54). After, from the last one's class times: about 5.5, 4.6, 6.1. Its first run (#85): 5.2, 5.8, 5.8 (Settings 185, Home 68, Profile 56; Login 158, Exercise 78, Injury 46, Preferences 45, QuietDay 16; Activity 277, against 184 the run before, and the rest 73). Even, but all over 5 minutes. Its second: 7.0, 6.1, 3.1 (Settings 281, Home 72, Profile 66; Login 158, Exercise 70, Injury 50, Preferences 42, QuietDay 36; Activity 132, and the rest 55). Activity took half as long as the run before and Settings half as long again, so the two runs disagree on which shard is long. Its third: 7.7, 5.8, 3.5 (Settings 322, with two 16-second stalls, Home 71, Profile 67; Login 159, Exercise 77, Injury 51, Preferences 42, QuietDay 17; Activity 146, and the rest 64). Shard 1 is the long one on two runs of three, and shard 3 the shortest on the last two | Shard 3 passed 5 minutes on two runs and was more than a minute longer than another on both. Part was slow runners (a 51-second stall launching the app; the edit test 76 seconds against about 50), part 0.46.0's new measurement test, about 40 seconds in Activity. 0.47.0's new `ExerciseUITests` (one test) goes in shard 2, the shortest |
| 0.41.1 | Settings; Login, Home, Preferences, Injury; Profile, Activity, QuietDay, unit tests | Before, three runs: 6.5, 4.1, 4.1 (0.41.0's master run before it: Settings 359 seconds); 5.3, 4.3, 4.9 and 5.3, 8.9, 4.5 (#75's two runs: Settings 215 and 279, Injury 41 and 33; Login 169 and 178, Home 47 and 83, Preferences 38 and 265; Activity 197 and 120, Profile 49 and 61). Shard 2's 8.9 and master's 6.5 were each one stall opening Settings ("Known flakes"). After, from those class times without the stalls: about 4.7, 4.9, 4.5. Measured: 3.1, 5.5, 4.2 (#76's run: Settings 185 seconds with no stall, Login 196) and 4.5, 4.8, 5.8 (master after it: Settings 261, Profile 169, its rotation test 138 of them finding a menu's "Day 1" on a slow runner). A different shard passed 5 minutes on each, from one slow class each time, so nothing was moved again | Shard 1 passed 5 minutes on three runs in a row, Settings alone 3.6 to 6 minutes. Injury, its only other class, moved to shard 2 |
| 0.40.1 | Settings, Injury; Login, Home, Preferences; Profile, Activity, QuietDay, unit tests | Before: 3.8, 4.9, 6.0 (0.40.0's last run: Settings 228 seconds; Login 179, Home 58, Preferences 55; Activity 146, Profile 141, QuietDay 16 and the rest 55). After, from those class times: about 4.9, 4.9, 4.9. Its first run: 3.7, 6.1, 4.6 (Settings 181, Injury 39; Login 198, Preferences 96, Home 72; Activity 138, Profile 66, QuietDay 24 and the rest 47), with the 167 tests all run once. Shard 2's classes didn't change, but its runner was slow throughout (its first launch 97 seconds against 30, the name presets test 96 against 55, with a 19-second wait for the app to idle), and shards 1 and 3 ran faster than their class times. To judge again on the next runs: shard 2 over 5 minutes a second time means rebalancing it | Shard 3 passed 5 minutes, grown over the releases since 0.19.0. No whole class evened it (QuietDay to shard 1 still left 5.7), so Profile's injury check-in (65 seconds, its longest) became a class of its own, `InjuryUITests`, in shard 1 |
| 0.19.0 | Settings; Login, Home, Preferences; Profile, Activity, QuietDay, unit tests | Before: 4.6, 3.2, 4.4 and 7.0, 3.9, 3.8 (0.19.0's first two runs with the new name presets test in Settings; master had 3.9, 3.8, 3.6). After, from the first run's class times: about 3.3, 4.3, 4.4 | 0.19.0's name presets UI test (72 and 82 seconds on CI, about 20 of them the simulator's first keyboard) made shard 1 more than a minute longer than another on two runs. Shard 1 is one class, so the test moved to a class of its own, `PreferencesUITests`, in shard 2, the fastest. The second run's 7.0 was partly a slow runner: `testReportABug` took 185 seconds against 76 the run before |
| 0.8.5 | Settings; Login, Home; Profile, Activity, unit tests | Before: 3.7, 2.0, 4.0 (0.8.4's last run; 2.6 against 4.0 the run before). After: 3.8, 3.2, 3.2 (Settings 224 seconds; Login 136 and Home 58; Activity 79, Profile 77 and the rest 37) | Shard 2 finished more than a minute before shard 3 on two runs. By class time Home (58 seconds) evens them best: 221, 179 and 181 seconds, where Activity (72) would leave 221, 193, 167 |
| 0.8.3 | Settings; Login; Profile, Home, Activity, unit tests | 3.9, about 2.2, 3.2 (shard 2's 4.8 held a 2.6-minute launch timeout, "Known flakes") | Login ran slower (178 seconds, from 126), leaving shard 2 at 3.9 and shard 3 at 2.4 |
| 0.8.3 | Settings; Login, Profile; Home, Activity, unit tests | 3.7, 3.9, 2.4 | The first three-way split, from the two-shard run's class times |
| 0.8.1 | Settings, Activity, Profile; the rest | 5.9, 5.1 | Shard 2 had 6.1 minutes against shard 1's 4.5 |
| 0.8.1 | Settings, Activity; the rest | 4.5, 6.1 | The first split |

## Known flakes

- **"the new weight isn't listed"** (`ActivityUITests.testAddAndDeleteAMeasurement`, on 2026-12-23 in #93's
  run for `f1cbc02`, CI only; it had passed in the six before). The screen saved after it still had the sheet open, with "73" typed,
  Save on and no error, and the tap was in the middle of Save, 0.7 seconds after the typing. In the recording
  Save turns on within half a second of the number showing. So most likely the tap came while Save was
  still off, though the recording can't show the tap itself. Fixed with `UITestCase.save(with:)`, now used
  for every form: it waits until Save can be tapped, taps, and checks that the form closed, tapping once more if it didn't.
- **A tap on a row behind the tab bar opened Home** (`SettingsUITests.testLogOutEverywhereCanBeCancelled`,
  "XCTAssertTrue failed" at the alert, on 2026-12-23 in #93's third push, CI only). `scrollTo` stopped once the
  button could be tapped, with part of it still behind the tab bar. XCTest then doesn't tap a row's
  middle but another point of it that shows: here (60, 872.9), with the bar starting at 873. The saved
  screen after it is Home, whose tab is just there. Not a lost tap, so trying again wouldn't have
  helped. Not reproduced on an iPhone 18 Pro's simulator, where the tap still reached the button at each height tried; CI's
  is 440 points wide. Fixed in `scrollTo` for every test: a row partly behind the tab bar is
  scrolled clear of it first (`UITestCase.liftOffTabBar`).
- **Five minutes closing the app after a test that passed** (`HomeUITests.testARunWithoutShoesOpensEdit`, on
  2026-12-23, in master's run after #91, CI only). Its last step was at 34 seconds, then "Tear Down", and the test was over at
  336. Nothing in between is logged, and it passed, so CI kept no samples. The cause isn't known; seen once.
- **Settings keeping the app busy for minutes as it opens: what the samples showed**
  (`SettingsUITests.testReportABug`, 388 seconds, on 2026-12-23 in #91's last run; the entry on it is
  further down). The first stall caught by `scripts/watch-ui-stalls.sh`: in all 12 samples over 10 seconds
  the main thread was inside one layout of one SwiftUI screen, at different points of the same loop
  (updating it, updating its list, setting its root view, updating it again). So a screen being
  drawn over and over, not one slow drawing. Measured on a Mac by counting each body: Settings was drawn twice as it opened, the
  second time for "@self changed"; with a filtered query on it (0.48.0's bug) 185 times in five
  seconds and still going; behind a view that holds nothing, once, with that query or not. Fixed that
  way in 0.49.1 (`OpenedScreens.swift`). The stall itself never happened on a Mac, not even with
  the app held to a fraction of its speed, so only the next runs on CI can confirm it was this.

- **"Expectation failed: try gear("g1002")?.running == false"**
  (`ProfileSyncTests.aGearSettingTheServerRefusesIsUndoneByThePull`, on 2026-12-22, locally, with the
  app's tests running beside it). `SyncEngine`'s changes start a sync of their own, and on a busy Mac
  its refusal undid the change before the test's next line looked at it, as the app should. A half
  second's delay there failed it every time. Fixed in 0.46.0: the request is held at the fake
  server (`server.gate`) until the change has been checked, there and in the refused check-in's test,
  which had the same race.
- **"XCTAssertTrue failed" waiting 10 seconds for the week's run**
  (`HomeUITests.testHomeShowsTheWeekAndOpensAnActivity`, on 2026-12-22, a Tuesday, locally). The
  day again (the entry below is the same test on a Monday), not a flake: with two activities in the
  week, "vs last week" is at the foot of the screen as Home opens, so scrolling to it does nothing,
  and the list hasn't made the run's row just under it. Fixed in 0.46.0: `scrollUntilMade` drags a
  third of a screen at a time until the row is there, which can't go past it as a whole swipe did
  on the Monday.
- **"Test crashed with signal term" in a unit test** (locally, 0.46.0): two `xcodebuild`s at once
  on the same simulator, the unit tests and the UI tests with `PARALLEL=1`, whose clones need the
  simulator shut down. Run them one after the other, or give each a simulator of its own.

- **"XCTAssertTrue failed - no comparison with last week"**
  (`HomeUITests.testHomeShowsTheWeekAndOpensAnActivity`, on 2026-12-21 just after midnight, a
  Monday, locally; master failed it the same way, so not 0.43.0's). Not a flake but a failure
  that depended on the day: on a Monday the week holds only today's run, so its card is short.
  `scrollTo(Morning Run)` swipes a whole screen at a time until the first "Morning Run" can be
  tapped; one swipe put the week's run under the navigation bar, the next dropped it from the
  list, leaving only Needs doing's "Morning Run", and the comparison above the week's run was
  gone with it (the recording's last frame showed the bottom of Home). Fixed in 0.43.0: the
  test scrolls to the comparison itself, then taps the week's run by its own identifier
  (`home.week.activity`), since a tap scrolls a row the list has made into view, and Needs
  doing's row opens Edit, not the activity's page.

- **"Failed to tap "Delete" Button: Timed out while evaluating UI query"**
  (`ActivityUITests.testDeleteAMeasurement`, 328 seconds, on 2026-12-20 in #68, CI only, shard 3;
  master's run just before passed it, and #68 changes only an Info.plist key nothing reads at
  run time). The swipe on the weight row went through and the app went idle, but each look for
  the Delete button (`app.buttons["Delete"]`, a query of the whole app) timed out after about 31
  seconds, three times, and the test failed after 5.5 minutes. The spindump XCTest took during
  the stall (in the result bundle's attachments) shows where the time went: the app's main
  thread was running XCTest's own query code, not the app's, and in 232 of its 271 samples
  that code was blocked in the kernel, writing its own log line (`_XCTASLog`, from
  `-[XCElementSnapshot elementType]`) to the app's console, a character device, while its
  reader didn't keep up. The app's CPU time was 0.19 seconds in 5. So the query was slow
  because each element it looked at waited on a log write, not because the app was busy; who
  stopped reading the console isn't known (shard 3's log shows only about 320 lines from the
  app, so it wasn't the app's own logging filling it). Nothing fixed: it passed on the next run,
  in 29 seconds. If it happens again, check the spindump for the same blocked write; a fix to
  try is launching the app with `OS_ACTIVITY_DT_MODE` off in `UITestCase`, so its log isn't
  copied to the console, and asking only the swiped row for its Delete button, so the query
  looks at fewer elements.

- **XCTAssertTrue failed on the Commute switch's value** (`ActivityUITests.testEditAnActivity`,
  63 seconds, on 2026-12-20 in #66, CI only, shard 3; the same test passed on the commit before).
  The log shows the first tap worked: the test's second look found the switch already on. But on
  that slow runner each look at the switch took about 4 seconds, so the 5-second wait for it to
  read on ran out first, and the test's "try once more" tapped it again, turning it back off.
  Fixed in 0.38.0 with `UITestCase.turnOn`: it waits 15 seconds, and taps again only if the
  switch still reads off when looked at once more.

- **A slow test, with "App event loop idle notification not received"**
  (`PreferencesUITests.testANamePresetIsAdded`, 318 seconds, on 2026-12-19 in #62; it passed).
  Its runs before took 37 to 50 seconds. After the tap that opens Settings, the app didn't go
  idle for 60 seconds, and the tap took 170 more to return; `ProfileUITests` in another shard
  was slower too (235 seconds, against 99 to 156 before). #62 added the widget extension, but
  its code does nothing under `-ui-testing` (no snapshot URL), and the test run three times
  locally with it took 27 to 30 seconds each, as before. So most likely a slow runner, not the
  change. Nothing fixed; if it's slow again on another run, look at what the simulator does
  with the embedded widget extension at install (WidgetKit reading it) before blaming the runner.
  **It came back on 2026-12-21, twice in a day**, on the same tap each time: in master's run
  after #73 (`SettingsUITests`, 359 seconds for the class, shard 1 at 6.5 minutes) and in #75's
  second run (`testANamePresetIsAdded`, 265 seconds against 38 on the run before, shard 2 at 8.9);
  0.40.1's first run had a 19-second version. The app didn't go idle for 60 seconds after
  `profile.settings` was tapped, and the next step came 87 seconds after that. Four runs make it
  the app's, not the runner's: something keeps the main thread busy when Settings opens on a slow
  simulator. Not fixed yet; on the roadmap ("Settings keeps the app busy as it opens").
  **A fifth, in #77's first run (0.43.0)**: `SettingsUITests.testLogOutEverywhereCanBeCancelled`,
  the class's third test, on shard 1. The app was slow before Settings too (4 to 6 seconds a look
  at Profile's bar, against under 1), then didn't go idle for 60 seconds after the tap, and the
  next step came 84 seconds after that. That run passed, so CI kept nothing of it.
  **Profiled in 0.44.0** (Instruments' Time Profiler, the app launched with `-ui-testing
  -ui-testing-logged-in` and a throwaway UI test opening Settings three times; on an M-series Mac,
  so far faster than a runner): Settings took 1.5 to 1.8 seconds to show each time, with a hang
  of 0.3 to 0.7 seconds on the main thread each time, and the second and third opens cost more
  than the first. About 45% of the main thread in those hangs was the Swift runtime looking up a
  protocol conformance (`swift_conformsToProtocolMaybeInstantiateSuperclasses`), most of it for
  SwiftUI reading the views' properties (`DynamicPropertyCache.fields(of:)`) and some for
  Foundation's attributed strings (`AttributeScope.scopeDescription`); the rest was SwiftUI making
  and sizing Settings' list, and about 15% XCTest reading the screen. A Release build was the same
  (1.5 to 1.6 seconds, the same 45%), so it isn't the debug build. A cost, then, that a runner
  several times slower makes seconds long, but nothing that would take a minute: the minute is
  still unexplained. So from 0.44.0 CI watches for it: `scripts/watch-ui-stalls.sh` runs beside
  each shard's tests, and when XCTest's "Wait for … to idle" has been the log's last line for 15
  seconds it samples the app's threads for 10 seconds (at most once a minute, three times a run),
  with a warning in the log; the shard's result bundle, log and samples are then kept as
  `test-results-<shard>` even when it passes. The next stall's samples say what the main thread
  is doing.

- **"the edit sheet didn't grow to full height"** (`ActivityUITests.testEditAnActivity`, 112
  seconds, on 2026-12-19 in #61's first run, CI only; it passed on master's run before, also in 112
  seconds). The screen recording shows the sheet did grow, with Commute mid-screen. Cause: the
  wait for it gave 10 seconds, and on that slow runner the one look it got, a query for the switch
  taken while the sheet moved, took 9 seconds and then retried, so the wait ran out before a
  second look. Fixed in 0.33.0: the wait is 30 seconds, as the test's other waits already allow
  for slow checks. Most of the test's time (24 seconds opening Activities on master) was the
  helpers' loops that kept looking after they'd found it, also fixed in 0.33.0 ("What's been
  tried").

- **"Failed to get matching snapshots: Timed out while evaluating UI query" while scrolling
  Settings** (`LoginUITests.testLogInSeeActivitiesAndLogOut`, 5 minutes, on 2026-12-19 in #59;
  it passed on the re-run). Cause: the test scrolled to Log out with its own loop, asking
  `isHittable` of a row the form hadn't made yet; that query retries, reading the whole Settings
  form each time, and on a slow runner one read timed out. `UITestCase.scrollTo` checks `exists`
  first for this reason, and every other test used it. Fixed in 0.32.0: the test uses
  `scrollTo`. AGENTS.md now asks for every flaky failure to be investigated like this, even
  once a re-run has passed.

- **A test hangs after tapping a text field, then fails with "Timed out while evaluating UI
  query"** (`LoginUITests.testLogInWithATypedCode`, 11 minutes, on 2026-12-16). Cause found:
  CI tested on the **iOS 27.0** simulator while building with Xcode 27.2, and on that runner
  27.0's keyboard process (`InputUI`) crashed at every launch ("Library not loaded:
  SpringBoardUIServices.framework", 31 crash reports in the result bundle), so the app's main
  thread waited on the keyboard forever. `scripts/simulator-destination.sh` took the first iPhone
  `simctl` listed, which is the oldest runtime, though the runner also had an iPhone 18 Pro on
  27.2. Fixed in 0.8.3: it picks an iPhone on the newest runtime. Check a result bundle's
  `DiagnosticReports` for crashing system processes when a test hangs.

- **"Timed out while launching application via Xcode"**, on the first UI test to launch the app
  in a shard, on a fresh runner: the launch waits about 2.5 minutes, the test fails, and the
  shard's other tests pass. Not in the 60 runs before 2026-12-16, then twice that day: on
  `ci-early-boot` (with the boot waited for separately) and on `ci-third-shard` (a plain
  `xcodebuild test`). Both runs built without the code index (`COMPILER_INDEX_STORE_ENABLE=NO`,
  new that day), and GitHub's macOS runners were short that day (simulator boots of 2.4 to 6.2
  minutes). Since 0.8.4 a shard retries it once (see the next entry but one).
- **What the failed shard's result bundle showed** (its diagnostics, spindump and the
  simulator's log): the runner is a virtual Mac with 3 CPUs and 7 GB. On the freshly booted
  simulator, iOS's own services were still at their first-boot work (`fitnesscoachingd` on a
  full CPU, the push service `apsd` logging up to 2,000 lines a second), with the runner at
  about 97% of its CPU. Xcode took 80 seconds to start the app; the app ran for 10 seconds and
  then waited, silent, for XCTest's handshake, which didn't come before the launch timeout
  (fixed by XCTest, not settable by a test). Relaunched a minute later, it answered in 8
  seconds. So whichever test launches the app first on a fresh runner is exposed, which is why
  it was a different test each time.
- **The fix (0.8.3):** `scripts/warm-up-simulator.sh` launches the app before the tests, until
  a launch is quick. On its first CI run there was no timeout; the simulator's first-boot work
  showed up instead in installing the app (about 4 minutes) and the first launches (up to 68
  seconds), where nothing times out. On iOS 27.2 (the runtime fix below) the first launch was
  still slow (43 to 64 seconds, then 2), so the warm-up stays: the wait is the fresh simulator's,
  not 27.0's. Being confirmed over more runs: the "warm-up:" lines in
  each shard's log (and `scripts/shard-times.sh`) say how long it took to settle. Locally it
  settles in under a minute from a shut-down simulator.
- **The test runner losing the app's launch (0.8.4's first run, not yet fixed).** After the
  warm-up had settled (368 seconds), shard 3's first UI test (`testDeleteAMeasurement`) failed
  in `app.launch()`: "Application 'com.jzucker2.terminator' does not have a process ID", after
  171 seconds, and the test runner then exited (code 75) and restarted. The session log shows
  the app did launch (pid 6557, 08:08:52) and Xcode confirmed it at once, but the test runner
  only learned its pid 69 seconds later (08:10:01), and the launch failed anyway. The machine
  wasn't busy (the spindump: about 14 CPU-seconds in 5 seconds of 3 CPUs, mostly the spindump
  itself), so this isn't the starved first boot the warm-up fixes, but something between the
  test runner and the simulator on 27.2. First seen once in about 10 shard runs on 27.2; the
  next step is to see whether it recurs, and on which test (always a shard's first?).
- **"Failed to terminate com.jzucker2.terminator" (0.22.0's CI, 2026-12-17, not yet fixed).**
  Shard 1, `SettingsUITests.testLogOutEverywhereCanBeCancelled`, in `app.launch()` in `setUp`,
  before the test's own code: XCTest kills the previous test's app before launching. The result
  bundle's session log shows the simulator did kill it (Xcode got its "death notice", signal 15,
  29 seconds after the test runner asked), but the test runner never learned it: it waited 60
  seconds for the app to stop, still saw it "Running Foreground", failed, and exited (code 75).
  The next test's launch (`testReportABug`) then failed with "does not have a process ID". The
  runner was starved: the test runner's clock ran about 22 seconds behind Xcode's, the test before
  (`testDeleteAccountAsksOnceMore`) took 177 seconds against 80 on the run before, and iOS's own
  `intelligencetasksd` crashed every few seconds (its reports in `DiagnosticReports`), with none
  from the app. The run before, on the commit before, passed shard 1. So it's the
  same loss of the app's process as the entry above, from the other end, and the retry now
  counts it as a launch failure: before that, it failed the shard with no retry of either test.
- **"The test runner crashed while preparing to run tests … `handleStalledWait`" (0.23.0's CI,
  2026-12-18, not retried).** Shard 3, after its 72 unit tests passed: the UI test runner
  started ("Running tests..."), printed nothing for about four minutes, and was killed by
  XCTest's stall handler. No UI test started and the app never launched. Its crash report
  (`DiagnosticReports/TerminatorUITests-Runner-….ips`) has the runner's main thread in
  `XCUIInitializeForUITesting` → `-[XCAXClient_iOS loadAccessibility:]`, waiting while
  accessibility bundles loaded (`_accessibilityInit`, `dlopen`), so the stall was XCTest setting
  up UI automation on the simulator, before any test's code. Shards 1 and 2 passed on the same
  commit, and the same app code passed `make check` locally. The retry script didn't retry it,
  since it isn't one of its launch messages. Seen once; if it comes back, it qualifies for
  `LAUNCH_FAILURES` (it happens before the test's own code), with this as the evidence.
- **One retry for the app failing to launch (0.8.4).** Both launch failures above happen before
  the test's own code runs, are the simulator's, and can't be fixed in the app or the test. So
  when every failure in a shard is a launch failure, `scripts/retry-launch-failures.sh` runs
  just those tests once more, in a second `xcodebuild` (its results in `…-retry.xcresult`); any
  other failure fails the shard with no retry (AGENTS.md, "UI tests must not be flaky"). A retry
  costs its failed attempt (about 3 minutes for a launch timeout) and the rerun.
  - **xcodebuild's own retry doesn't work for this.** The first try used
    `-retry-tests-on-failure -test-iterations 2`, with a check afterwards that only launch
    failures had been forgiven. On CI, a failure restarted the test runner ("Restarting after
    unexpected exit"), and xcodebuild then never ran the failed test's second iteration. The
    launch failure above restarted the runner the same way (exit code 75), so it wouldn't have
    been retried either. Hence the second run.
  - Tried locally with a throwaway test failing once: with the launch message it was rerun
    alone and passed (exit 0); with another message the run failed at once (exit 65).
- **Typing before the field had the keyboard's focus** (`SettingsUITests.testDeleteAccountAsksOnceMore`,
  0.8.4's second CI run): the test tapped the password field and typed at once, and on CI the
  focus hadn't arrived: "Failed to synthesize event: Neither element nor any descendant has
  keyboard focus", at `typeText`. The test's fault, not the simulator's. Fixed: every test types
  through `UITestCase.type(_:into:)`, which taps until the field has the focus (up to three
  taps), then types.

## How to measure

- **Per shard:** `scripts/shard-times.sh [run id]` does what follows for each shard.
- **From CI's log.** Every shard runs `xcodebuild` without `-quiet`, so the log has each step's
  timestamp. The phases: from `Run make test-shard` to the last link step (`Ld`) is the build;
  from there to `Test Suite 'All tests' started` is the simulator's boot and the app's install;
  from there to `** TEST SUCCEEDED **` is the testing. Each test's time is on its `Test Case ...
  passed (N seconds)` line. Fetch a job's log with `gh api
  repos/<owner>/<repo>/actions/jobs/<job id>/logs` (it starts with a byte-order mark).
- **From the result bundle.** A failed shard keeps its `.xcresult` as an artifact
  (`test-results-1`, `test-results-2`); `xcrun xcresulttool get test-results tests --path ...`
  lists each test's duration.
- **Locally.** `time make test-ui`; `make test-shard SHARD=1 RESULT=build/Shard1.xcresult`
  runs exactly what CI's shard 1 runs.
- **Before and after.** Compare with the last run on master, phase by phase. For anything
  slower by more than about a minute, find out why before going on (AGENTS.md).

## What's been tried

Newest first. "Kept" means it's in place now.

| Release | Tried | Result | Kept? |
| --- | --- | --- | --- |
| 0.33.0 | The helpers that look before acting (`scrollTo`, `scrollBackTo`, `type`, and `tap(_:until:)` in place of `openTab`'s, `openSettings`' and Gear's own loops) stop looking once it's there: they were `for _ in 0..<8 where !isOnScreen(element)`, and a `where` skips an iteration but doesn't end the loop, so each call looked every time, 16 queries for `scrollTo` with the row on screen from the start | Found from master's run for 0.32.0, where `testReportABugBeforeLoggingIn` took 118.5 seconds (25 to 30 before): with the bug report's long preview on screen each query took 1 to 6 seconds, so `scrollTo` spent 40 seconds looking at a row already there. Locally that test went from about 25 seconds to 15. CI after: see 0.33.0's pull request | Yes |
| 0.8.3 | Testing on the newest iOS runtime installed, not the oldest (`scripts/simulator-destination.sh`) | Not a speed-up but a fix: the oldest (27.0) simulator's keyboard crashed at launch under Xcode 27.2, hanging a test for 11 minutes ("Known flakes"). First run on 27.2: every shard passed, testing 3.2, 2.8 and 3.6 minutes, the run 12.4 minutes; the first warm-up launch still 43 to 64 seconds, so the warm-up stays. CI's log now names the simulator and its iOS version (0.8.4) | Yes |
| 0.8.3 | Warming up the simulator before the tests (`scripts/warm-up-simulator.sh`: launch the app until a launch is quick), against the first-launch timeout ("Known flakes") | First run: no launch timeout, and testing even (3.3, 3.4, 3.5 minutes). The wait moved rather than vanished: boot 79 to 103 seconds, then `simctl install` about 4 minutes (it waits out the simulator's first-boot work), then launches of 25 to 68 seconds, then 2 to 19, then quick; the tests started about 12 seconds after. Each shard's test step 11.3 to 12.2 minutes, against 5.7 to 14.8 before: about the same on average, much steadier. To confirm over more runs that the timeout has stopped | Yes, being confirmed |
| 0.8.3 | A third shard of the app's tests (Settings; Login and Profile; everything else) | The longest testing phase went from 5.3 minutes to 3.9 (testing 3.7, 3.9 and 2.4). The run as a whole took 12.8 minutes against 10.8, because one shard's simulator boot took 6.2 minutes (another's 2.4, on the same setup): the boot's spread swamps the saving in a single run. Rebalanced (Profile moved to shard 3, for about 3.7, 3.0 and 3.4 minutes of testing), to be judged over a few runs | Yes |
| 0.8.3 | SwiftLint on Linux (`ubuntu-latest`), to free a macOS runner for the third shard: the pinned version's Linux build that uses SourceKit, run in Swift's image (`swift:6.2.4`) | It worked: the same report as the Mac (six planted violations listed alike, exit 2 on both; on CI the same 97 files, no rule skipped), in 0.7 minutes against about 6 seconds on the Mac, off the critical path either way. Dropped as not worth its parts (a Docker image, two more pinned downloads, a Linux install path): one run's 5 macOS jobs fit GitHub's limit of 5 without it, and two runs at once queue either way (10 jobs or 8). Worth it only if macOS runners' queues become the bottleneck | No |
| 0.8.3 | SwiftLint's static Linux build (`swiftlint-static`), which needs no Swift toolchain | Skips `statement_position` ("requires SourceKit and SourceKit access is prohibited"), so CI would pass code the Mac's `make lint` fails | No |
| 0.8.2 | Building without Xcode's code index (`COMPILER_INDEX_STORE_ENABLE=NO`) in CI | No measurable change: the build took 1.1 to 1.4 minutes over two runs, against 1.3 to 1.8. Kept, since it costs nothing and skips work nothing reads | Yes |
| 0.8.2 | Building (`build-for-testing`), waiting for the boot (`simctl bootstatus -b`), then testing (`test-without-building`), as three steps | Slower, and a test failed. `bootstatus` called the simulator ready after 1.5 minutes, but the first launch took 3.9 and 5.2 more, so from the build's end to the first test took 5.4 and 6.6 minutes, against 3.7 to 4.8 with one `xcodebuild test`. One shard's first UI test also timed out launching the app, but that happened later without these steps too (see "Known flakes"), so it isn't theirs | No |
| 0.8.2 | Booting the simulator early, in the background before the tools and the build | Much slower. On the runner's few cores everything else crawled: Xcode took 5.3 minutes to open the project (normally seconds), single compile steps 1 to 2 minutes. Both shards ran past 17 minutes without finishing, against about 12 | No |
| 0.8.1 | Splitting the app's tests across two runners (`make test-shard`) | The app's tests took 12 minutes instead of 17 to 19 | Yes |
| 0.8.1 | Evening out the shards (`ProfileUITests` moved to shard 1) | Testing 5.9 and 5.1 minutes, instead of 4.5 and 6.1 | Yes |
| 0.8.1 | Launching logged in, except in `LoginUITests` | About 6 seconds less per UI test (no typing a login) | Yes |
| 0.8.1 | Animations off in UI tests (`UIView.setAnimationsEnabled(false)` behind `-ui-testing`) | Locally, with logging in: 360 to 285 seconds for the UI tests | Yes |
| 0.8.1 | Scrolling a form checks that a row exists before asking whether it can be tapped | Locally 285 to 270 seconds (asking a missing row searched the whole form) | Yes |
| 0.8.1 | The CI actions on their Node 24 versions, kept current by Dependabot | No change in speed; no deprecation warnings | Yes |
| 0.4.0 | Booting the simulator early, beside the build | Slower: the boot slowed the build and the tool installs as much as it saved (generating the project went from 0 to 76 seconds) | No |
| 0.4.0 | The UI tests on two simulator clones on one runner (`-parallel-testing-enabled`) | Slower: 17 minutes instead of 7.5, each clone booting fresh on few cores. Faster on a Mac, so kept as `make test-ui PARALLEL=1` | Locally only |
| 0.3.0 | Skipping the app's tests when only docs changed since the last passing commit (`scripts/ci-changes.sh`) | A docs-only pull request skips about 12 minutes | Yes |

**The lesson of the two early boots:** GitHub's standard macOS runners have few cores, so
anything run beside the build or the tests competes with them rather than overlapping. Don't
try running things side by side on one runner again (an early boot, clones) without a bigger
runner; spread the work across runners instead. And leave booting to `xcodebuild test`: the
simulator being "booted" (`simctl bootstatus`) isn't the same as it being ready to launch an
app, and taking the boot out of `xcodebuild`'s hands made it slower.

**The lesson of the loop that didn't stop:** in Swift, `for _ in 0..<n where condition` runs
the condition on every iteration and only skips the body; it never ends the loop early. A
UI test's look at the screen is a query that can take seconds on CI, so a helper that waits or
scrolls stops as soon as it has what it wants (`if done { return }`), never with a `where`.

## Still to try

In this order, one at a time, each measured against the run before it (the roadmap's "Faster
app tests in CI" items):

1. **Caching the build between runs** (DerivedData, keyed on `project.yml`, the package's
   sources and the Xcode version). At most about 1.5 minutes a shard, less the cache's download.
2. **Fewer, longer UI tests**, one launch walking several screens, and launch arguments that
   open a screen directly (Settings, an activity), saving about 7 seconds a launch. Keep them
   stable and standing alone (AGENTS.md).

## Decided against

- **Building once and sharing it with the shards** (`build-for-testing` in one job, the
  products as an artifact, `test-without-building` in the others): the build is only about
  1.5 minutes, and uploading and downloading it would cost most of that, plus a job in series.
- **A smoke suite on pull requests and the full suite only on merge**: changes would merge
  without every test having run on them.
- **`paths-ignore` for docs**: it skips the whole workflow, so a required check never reports
  and the pull request waits forever. `scripts/ci-changes.sh` skips only the app's tests.
- **A fourth shard**: GitHub runs at most 5 macOS jobs at once for the account (Free and Pro
  plans), and a run uses all 5 (SwiftLint, the package tests, three shards), so a sixth job
  would wait for a runner, and the build and boot it pays again (about 5 minutes) would leave
  it saving little. The package tests use SwiftData, so they stay on macOS.
- **Splitting by test method rather than class**: a typo could leave a test out of both shards.
- **Larger (paid) runners**: more cores would make clones and an early boot worth trying
  again, but they cost money; the repo uses the free standard runners.

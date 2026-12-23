import XCTest

/// Starting today's routine from Home, copying a built-in one, and the workouts' totals. (Their
/// rules and syncing are the package's unit tests.)
final class RoutineUITests: UITestCase {
    func testStartTodaysRoutineThenSeeTheTotalsAndCopyARoutine() throws {
        waitForHome()
        let start = app.buttons["home.startRoutine"]
        // Near the top, but only once the first sync has brought the rotation.
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        let started = app.descendants(matching: .any)["workout.startedFrom"]
        tap(start, until: started)
        XCTAssertTrue(started.exists, "The routine wasn't filled in")
        app.buttons["workout.save"].tap()
        XCTAssertTrue(started.waitForNonExistence(timeout: 10))

        openTab("Profile")
        let workouts = app.buttons["profile.workouts"]
        scrollTo(workouts)
        let totals = app.buttons["workouts.totals"]
        tap(workouts, until: totals)
        let logged = app.buttons.matching(NSPredicate(format: "identifier == 'workouts.row' AND label CONTAINS 'Push day'")).firstMatch
        XCTAssertTrue(logged.waitForExistence(timeout: 15))
        let chart = app.descendants(matching: .any)["workoutTotals.chart"]
        tap(totals, until: chart)
        XCTAssertTrue(chart.waitForExistence(timeout: 15))
        // The exercise with the most volume, and how it's gone.
        let exercise = app.buttons["workoutTotals.exercise"].firstMatch
        scrollUntilMade(exercise)
        let squat = app.navigationBars["Barbell Squat"]
        tap(exercise, until: squat)
        XCTAssertTrue(app.descendants(matching: .any)["exercise.best"].firstMatch.waitForExistence(timeout: 15))
        squat.buttons.element(boundBy: 0).tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(totals.waitForExistence(timeout: 10))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let routines = app.buttons["profile.routines"]
        XCTAssertTrue(routines.waitForExistence(timeout: 10))
        tap(routines, until: app.navigationBars["Routines"])
        let legs = app.buttons.matching(NSPredicate(format: "identifier == 'routines.row' AND label CONTAINS 'Leg day'"))
        XCTAssertTrue(legs.firstMatch.waitForExistence(timeout: 15))
        let copy = app.buttons["routine.copy"]
        tap(legs.firstMatch, until: copy)
        scrollTo(copy)
        let save = app.buttons["routine.save"]
        tap(copy, until: save)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(legs.element(boundBy: 1).waitForExistence(timeout: 10), "The copy isn't listed beside the built-in one")
    }
}

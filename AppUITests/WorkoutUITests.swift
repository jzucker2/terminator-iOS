import XCTest

/// Logging a workout from an activity's page. (Its rules, units and syncing are the package's
/// unit tests.)
final class WorkoutUITests: UITestCase {
    func testLogAWorkoutForAnActivityThenDeleteIt() throws {
        waitForHome()
        openTab("Activities")
        let activity = app.staticTexts["Morning Run"]
        XCTAssertTrue(activity.waitForExistence(timeout: 15))
        let log = app.buttons["activity.logWorkout"]
        tap(activity, until: app.buttons["activity.edit"])
        scrollTo(log)
        let addExercises = app.buttons["workout.addExercises"]
        tap(log, until: addExercises)
        let choice = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'workout.activityChoice' AND (label CONTAINS 'Morning Run' OR value CONTAINS 'Morning Run')")
        ).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5))

        let add = app.buttons["picker.add"]
        tap(addExercises, until: add)
        let squat = app.buttons.matching(NSPredicate(format: "identifier == 'picker.row' AND label CONTAINS 'Barbell Squat'")).firstMatch
        XCTAssertTrue(squat.waitForExistence(timeout: 15))
        squat.tap()
        XCTAssertTrue(waitForEnabled(add))
        let reps = app.textFields["workout.reps"]
        tap(add, until: reps)
        // The sample's last workout has squats.
        let fillIn = app.buttons["workout.fillIn"]
        XCTAssertTrue(fillIn.waitForExistence(timeout: 15))
        type("5", into: reps)
        XCTAssertTrue(fillIn.waitForNonExistence(timeout: 5))
        save(with: app.buttons["workout.save"])

        let entry = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS 'Barbell Squat' AND label CONTAINS '5 reps'")
        ).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        let delete = app.buttons["workout.delete"]
        tap(app.buttons["activity.workout"], until: delete)
        let confirm = app.alerts.buttons["Delete"]
        tap(delete, until: confirm)
        confirm.tap()
        XCTAssertTrue(log.waitForExistence(timeout: 10))

        // Another, from last time's, on its own; then the activity's page offers it.
        let lastTime = app.buttons["workout.past"]
        tap(log, until: lastTime)
        let legs = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Leg day'")).firstMatch
        tap(lastTime, until: legs)
        legs.tap()
        XCTAssertTrue(app.descendants(matching: .any)["workout.startedAgain"].firstMatch.waitForExistence(timeout: 10))
        let none = app.buttons["None"]
        tap(choice, until: none)
        none.tap()
        save(with: app.buttons["workout.save"])
        let attach = app.buttons["activity.attachWorkout"]
        XCTAssertTrue(attach.waitForExistence(timeout: 10), "the activity's page doesn't offer that day's workout")
        tap(attach, until: legs)
        legs.tap()
        XCTAssertTrue(app.buttons["activity.workout"].waitForExistence(timeout: 10), "it wasn't attached")
    }

    private func waitForEnabled(_ button: XCUIElement) -> Bool {
        button.wait(for: \.isEnabled, toEqual: true, timeout: 5)
    }
}

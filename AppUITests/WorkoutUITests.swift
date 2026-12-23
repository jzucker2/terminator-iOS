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
        type("5", into: reps)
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
    }

    private func waitForEnabled(_ button: XCUIElement) -> Bool {
        button.wait(for: \.isEnabled, toEqual: true, timeout: 5)
    }
}

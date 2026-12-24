import XCTest

/// The exercise library: found, added to and deleted from. (Its rules, search and syncing are the
/// package's unit tests.)
final class ExerciseUITests: UITestCase {
    func testFindAPoseThenAddAndDeleteAnExercise() throws {
        waitForHome()
        openTab("Profile")
        let row = app.buttons["profile.exercises"]
        scrollTo(row)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        let title = app.navigationBars["Exercises"]
        tap(row, until: title)
        XCTAssertTrue(title.exists, "Exercises didn't open")

        // A pose, with the credit its licence asks for.
        let tree = app.buttons.matching(NSPredicate(format: "identifier == 'exercises.row' AND label CONTAINS 'Tree Pose'")).firstMatch
        XCTAssertTrue(tree.waitForExistence(timeout: 15))
        tap(tree, until: app.navigationBars["Tree Pose"])
        let credit = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Open Yoga Poses'")).firstMatch
        scrollTo(credit)
        XCTAssertTrue(credit.waitForExistence(timeout: 10))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(title.waitForExistence(timeout: 10))

        let name = app.textFields["exercise.name"]
        tap(app.buttons["exercises.add"], until: name)
        type("Aerial row", into: name)
        save(with: app.buttons["exercise.save"])
        let added = app.buttons.matching(NSPredicate(format: "identifier == 'exercises.row' AND label CONTAINS 'Aerial row'")).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 10))
        XCTAssertTrue(added.label.contains("Yours"), added.label)

        tap(added, until: app.navigationBars["Aerial row"])
        let delete = app.buttons["exercise.delete"]
        scrollTo(delete)
        let confirm = app.alerts.buttons["Delete"]
        tap(delete, until: confirm)
        confirm.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertTrue(added.waitForNonExistence(timeout: 10))
    }
}

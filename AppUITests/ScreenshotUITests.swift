import XCTest

/// The docs' screenshots (`make screenshots`), of the fake server's made-up data: never a real
/// account's. Skipped unless `scripts/screenshots.sh` asks for them (`SCREENSHOTS_DIR`), so CI's
/// shard runs it as a skip, before the app launches.
final class ScreenshotUITests: UITestCase {
    private var folder: URL?

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["SCREENSHOTS_DIR"], !path.isEmpty else {
            throw XCTSkip("Only for make screenshots")
        }
        folder = URL(filePath: path, directoryHint: .isDirectory)
        try await super.setUp()
    }

    func testTakeTheDocsScreenshots() throws {
        waitForHome()
        save("home")

        openTab("Activities")
        let run = app.staticTexts["Morning Run"]
        XCTAssertTrue(run.waitForExistence(timeout: 15))
        save("activities")

        run.tap()
        let route = app.descendants(matching: .any)["activity.route"]
        XCTAssertTrue(route.waitForExistence(timeout: 15))
        // Up by a third of the screen, without a swipe's momentum, so the map isn't under the
        // tab bar and the stats stay in view.
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        from.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
        // The map's tiles come from Apple after the page shows, and nothing says when they're
        // drawn: a pause only here, which never runs in CI's tests.
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "map tiles")], timeout: 4)
        save("activity")

        // The same route as its shape, then back to the map, since the choice is kept.
        let style = app.segmentedControls["activity.routeStyle"]
        if style.exists {
            style.buttons["Shape"].tap()
            save("activity-shape")
            style.buttons["Map"].tap()
        }

        let conditions = app.descendants(matching: .any)["activity.conditions"]
        if conditions.waitForExistence(timeout: 10) {
            // Down to the weather and air quality, under the route.
            from.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)))
            save("activity-conditions")
        }

        openTab("Profile")
        let exercises = app.buttons["profile.exercises"]
        scrollTo(exercises)
        tap(exercises, until: app.navigationBars["Exercises"])
        let tree = app.staticTexts["Tree Pose"]
        XCTAssertTrue(tree.waitForExistence(timeout: 15))
        save("exercises")
        tap(tree, until: app.navigationBars["Tree Pose"])
        save("exercise")

        openTab("Profile")
        let workouts = app.buttons["profile.workouts"]
        for _ in 0..<2 where !workouts.exists { app.navigationBars.buttons.element(boundBy: 0).tap() }
        scrollTo(workouts)
        tap(workouts, until: app.navigationBars["Workouts"])
        let row = app.buttons["workouts.row"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        tap(row, until: app.buttons["workout.edit"])
        save("workout")
        tap(app.buttons["workout.edit"], until: app.buttons["workout.save"])
        save("workout-edit")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["workout.edit"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tap(app.buttons["workouts.totals"], until: app.descendants(matching: .any)["workoutTotals.chart"])
        save("workout-totals")
        app.buttons["Done"].tap()

        XCTAssertTrue(app.buttons["workouts.totals"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let routines = app.buttons["profile.routines"]
        XCTAssertTrue(routines.waitForExistence(timeout: 10))
        tap(routines, until: app.navigationBars["Routines"])
        let legs = app.buttons.matching(NSPredicate(format: "identifier == 'routines.row' AND label CONTAINS 'Leg day'")).firstMatch
        XCTAssertTrue(legs.waitForExistence(timeout: 15))
        tap(legs, until: app.buttons["routine.start"])
        save("routine")
    }

    private func save(_ name: String) {
        guard let folder else { return }
        let file = folder.appending(path: "\(name).png")
        do {
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
        } catch {
            XCTFail("Couldn't save \(file.path): \(error)")
        }
    }
}

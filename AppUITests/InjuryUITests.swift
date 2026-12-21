import XCTest

/// The Profile tab's injuries: checking in on one, and its course. Apart from `ProfileUITests` so
/// it can run in another shard (docs/testing.md, "Balancing the shards").
final class InjuryUITests: UITestCase {
    func testCheckingInOnAnInjuryShowsTheCheckIn() throws {
        waitForHome()
        openTab("Profile")
        // The fake server's current injury, a sore calf.
        let calf = app.buttons.matching(NSPredicate(format: "identifier == 'profile.injury' AND label CONTAINS 'Sore calf'")).firstMatch
        XCTAssertTrue(calf.waitForExistence(timeout: 15))
        calf.tap()
        let checkIn = app.buttons["injury.checkIn"]
        XCTAssertTrue(checkIn.waitForExistence(timeout: 10))
        checkIn.tap()
        let save = app.buttons["checkIn.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertTrue(save.isEnabled)  // a pain score is on to start with
        save.tap()
        // Today's check-in, at the top of the list (the sample's is from two days ago), with which
        // day of the injury it is.
        let today = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Today · day '")).firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: 10))
        // The header shows today's pain, and with two days of pain, the chart shows.
        XCTAssertTrue(app.descendants(matching: .any)["injury.latestPain"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["injury.painChart"].waitForExistence(timeout: 10))

        // Its course, from the server: the calf's days with what was done on them.
        let course = app.buttons["injury.course"]
        scrollTo(course)
        course.tap()
        XCTAssertTrue(app.navigationBars["Course"].waitForExistence(timeout: 10))
        let legDay = app.staticTexts["Leg Day"]
        XCTAssertTrue(legDay.waitForExistence(timeout: 15), "the course wasn't read")
        // Narrowed to runs, the weights session goes.
        app.buttons["course.filter"].tap()
        let runs = app.buttons["Run"]
        XCTAssertTrue(runs.waitForExistence(timeout: 5))
        runs.tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: legDay)
        wait(for: [gone], timeout: 15)
        XCTAssertTrue(app.staticTexts["Tempo Tuesday"].exists)
    }
}

import XCTest

/// The Profile tab: gear, injuries and the workout rotation, each opening where it's changed.
final class ProfileUITests: UITestCase {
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

    func testMakingShoesTheDefault() throws {
        waitForHome()
        openTab("Profile")
        // Gear is a screen of its own, opened from Profile's Gear row.
        let gearRow = app.buttons["profile.gear"]
        scrollTo(gearRow)
        XCTAssertTrue(gearRow.waitForExistence(timeout: 10))
        let title = app.navigationBars["Gear"]
        for _ in 0..<3 where !title.exists {
            gearRow.tap()
            _ = title.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(title.exists, "Gear didn't open")
        let flats = app.buttons.matching(NSPredicate(format: "identifier == 'gear.row' AND label CONTAINS 'Race flats'")).firstMatch
        XCTAssertTrue(flats.waitForExistence(timeout: 15))
        flats.tap()
        let makeDefault = app.buttons["gear.makeDefault"]
        XCTAssertTrue(makeDefault.waitForExistence(timeout: 10))
        makeDefault.tap()
        XCTAssertTrue(app.staticTexts["gear.isDefault"].waitForExistence(timeout: 10)
            || app.otherElements["gear.isDefault"].waitForExistence(timeout: 2))

        // Back on the list, each says whose default it is: the flats yours, the trainers Strava's.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let yours = app.buttons.matching(NSPredicate(format: "identifier == 'gear.row' AND label CONTAINS 'Race flats'")).firstMatch
        XCTAssertTrue(yours.waitForExistence(timeout: 10))
        XCTAssertTrue(yours.label.contains("Local default"), yours.label)
        let stravas = app.buttons.matching(NSPredicate(format: "identifier == 'gear.row' AND label CONTAINS 'Daily trainers'")).firstMatch
        XCTAssertTrue(stravas.waitForExistence(timeout: 10))
        XCTAssertTrue(stravas.label.contains("Strava default"), stravas.label)
    }

    func testMovingAWorkoutToAnotherDayOfTheRotation() throws {
        waitForHome()
        openTab("Profile")
        // The fake server's rotation: a day each for Leg day, Upper body and Full body.
        let row = app.buttons["profile.rotation"]
        scrollTo(row)
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        XCTAssertTrue(row.label.contains("3 days"), row.label)
        row.tap()
        let fullBody = app.buttons["rotation.day.Full body"]
        XCTAssertTrue(fullBody.waitForExistence(timeout: 10))
        let save = app.buttons["rotation.save"]
        XCTAssertFalse(save.isEnabled)  // nothing changed yet
        fullBody.tap()
        let dayOne = app.buttons["Day 1"]
        XCTAssertTrue(dayOne.waitForExistence(timeout: 10))
        dayOne.tap()
        expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: save)
        waitForExpectations(timeout: 10)  // the pick took
        save.tap()
        // Leg day and Full body on day 1, Upper body on day 2.
        let twoDays = NSPredicate(format: "label CONTAINS '2 days'")
        expectation(for: twoDays, evaluatedWith: row)
        waitForExpectations(timeout: 10)
    }
}

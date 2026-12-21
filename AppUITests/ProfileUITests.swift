import XCTest

/// The Profile tab: gear and the workout rotation, each opening where it's changed. Injuries are
/// `InjuryUITests`, a class of their own so the shards can be balanced (docs/testing.md).
final class ProfileUITests: UITestCase {
    func testMakingShoesTheDefault() throws {
        waitForHome()
        openTab("Profile")
        // Gear is a screen of its own, opened from Profile's Gear row.
        let gearRow = app.buttons["profile.gear"]
        scrollTo(gearRow)
        XCTAssertTrue(gearRow.waitForExistence(timeout: 10))
        let title = app.navigationBars["Gear"]
        tap(gearRow, until: title)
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

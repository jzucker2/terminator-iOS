import XCTest

/// The Profile tab: gear and injuries, each opening where it's changed.
final class ProfileUITests: UITestCase {
    func testCheckingInOnAnInjuryShowsTheCheckIn() throws {
        logIn()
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
        // Today's check-in, at the top of the list (the sample's is from two days ago).
        XCTAssertTrue(app.staticTexts["Today"].waitForExistence(timeout: 10))
    }

    func testMakingShoesTheDefault() throws {
        logIn()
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
    }
}

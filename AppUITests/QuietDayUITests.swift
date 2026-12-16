import XCTest

/// Home on a day with nothing yet: it says why, rather than showing empty sections. The fake
/// server has no activity or steps today (`-ui-testing-quiet-day`), and UI tests run without
/// HealthKit.
final class QuietDayUITests: UITestCase {
    override var extraLaunchArguments: [String] { ["-ui-testing-quiet-day"] }

    func testHomeSaysWhyTodayHasNothing() throws {
        waitForHome()
        let today = app.buttons["home.today"]
        XCTAssertTrue(today.waitForExistence(timeout: 10))
        XCTAssertTrue(today.label.contains("Apple Health isn't available"), today.label)
        // The rest of the week comes with the first pull; the note with it (the fake server's
        // Strava has a webhook and was heard from lately, so nothing's wrong).
        let note = app.staticTexts["home.activityNote"]
        scrollTo(note)
        XCTAssertTrue(note.waitForExistence(timeout: 15))
        XCTAssertEqual(note.label, "No activity today yet")
    }
}

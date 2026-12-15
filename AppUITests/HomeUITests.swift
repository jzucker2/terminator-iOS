import XCTest

/// Home: the week's activities, and one opening on the Activities tab.
final class HomeUITests: UITestCase {
    func testHomeShowsTheWeekAndOpensAnActivity() throws {
        logIn()
        waitForHome()
        XCTAssertTrue(app.buttons["home.today"].waitForExistence(timeout: 10))
        // The fake server's newest run is today's, so it's always in this week.
        let run = app.staticTexts["Morning Run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        run.tap()
        XCTAssertTrue(app.buttons["activity.edit"].firstMatch.waitForExistence(timeout: 10))
    }
}

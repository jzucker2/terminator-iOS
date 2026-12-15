import XCTest

/// Home: the week's activities, what needs doing, and each opening where it's changed.
final class HomeUITests: UITestCase {
    func testHomeShowsTheWeekAndOpensAnActivity() throws {
        logIn()
        waitForHome()
        XCTAssertTrue(app.buttons["home.today"].waitForExistence(timeout: 10))
        // The fake server's newest run is today's, so it's always in this week. It's also under
        // Needs doing, further down: the first is the week's.
        let run = app.staticTexts["Morning Run"].firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        run.tap()
        XCTAssertTrue(app.buttons["activity.edit"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.links["activity.strava"].firstMatch.waitForExistence(timeout: 5))
    }

    func testARunWithoutShoesOpensEdit() throws {
        logIn()
        waitForHome()
        // The fake server's "Tempo Tuesday" has no shoes: picking them is in Edit. Its row is
        // below the fold (after the week and the injuries), and a list makes only the rows on
        // screen: wait for the pull (today's run, in the week), then scroll to it.
        XCTAssertTrue(app.staticTexts["Morning Run"].firstMatch.waitForExistence(timeout: 15))
        let needs = app.buttons.matching(
            NSPredicate(format: "identifier == 'home.needs' AND label CONTAINS 'Tempo Tuesday'")
        ).firstMatch
        scrollTo(needs)
        XCTAssertTrue(needs.waitForExistence(timeout: 5))
        needs.tap()
        XCTAssertTrue(app.switches["edit.commute"].waitForExistence(timeout: 10))
    }
}

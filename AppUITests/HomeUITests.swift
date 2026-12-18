import XCTest

/// Home: the week's activities, what needs doing, and each opening where it's changed.
final class HomeUITests: UITestCase {
    func testHomeShowsTheWeekAndOpensAnActivity() throws {
        waitForHome()
        waitForThePull()
        // The fake server's newest run is today's, so it's always in this week, below the week's
        // totals and each sport's against last week. It's also under Needs doing, further down:
        // the first is the week's.
        let run = app.staticTexts["Morning Run"].firstMatch
        scrollTo(run)
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        // Each sport against last week, just above the week's activities.
        XCTAssertTrue(app.staticTexts.matching(identifier: "home.versus").firstMatch.exists, "no comparison with last week")
        run.tap()
        XCTAssertTrue(app.buttons["activity.edit"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.links["activity.strava"].firstMatch.waitForExistence(timeout: 5))
    }

    func testARunWithoutShoesOpensEdit() throws {
        waitForHome()
        // The fake server's "Tempo Tuesday" has no shoes: picking them is in Edit. Its row is
        // below the fold (after the week, its charts and the injuries), and a list makes only the
        // rows on screen: wait for the pull, then scroll to it.
        waitForThePull()
        let needs = app.buttons.matching(
            NSPredicate(format: "identifier == 'home.needs' AND label CONTAINS 'Tempo Tuesday'")
        ).firstMatch
        scrollTo(needs)
        XCTAssertTrue(needs.waitForExistence(timeout: 5))
        needs.tap()
        XCTAssertTrue(app.switches["edit.commute"].waitForExistence(timeout: 10))
    }

    /// Waits for the first pull: today's step goal, at the top, shows once its days are in (the
    /// activities come in the same pull). Home's lower rows are made only when scrolled to, so
    /// they can't be waited for themselves.
    private func waitForThePull() {
        XCTAssertTrue(app.buttons["home.today"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.progressIndicators["Step goal"].waitForExistence(timeout: 15), "the pull didn't come")
    }
}

import XCTest

/// Home: the week's activities, what needs doing, and each opening where it's changed.
final class HomeUITests: UITestCase {
    func testHomeShowsTheWeekAndOpensAnActivity() throws {
        waitForHome()
        waitForThePull()
        // Each sport against last week, just above the week's activities. Scrolled to itself, not
        // to the run below it: with only today's run in the week (a Monday), a swipe past the
        // week's run left only Needs doing's on screen, and the comparison gone with it.
        let versus = app.staticTexts.matching(identifier: "home.versus").firstMatch
        scrollTo(versus)
        XCTAssertTrue(versus.exists, "no comparison with last week")
        // The fake server's newest run is today's, so it's always in this week, just below (it's
        // also under Needs doing, which opens Edit). How far below depends on the weekday: with
        // the comparison at the foot of the screen, the list hasn't made the run's row yet.
        let run = app.buttons.matching(
            NSPredicate(format: "identifier == 'home.week.activity' AND label CONTAINS 'Morning Run'")
        ).firstMatch
        scrollUntilMade(run)
        XCTAssertTrue(run.exists, "the week doesn't list today's run")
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

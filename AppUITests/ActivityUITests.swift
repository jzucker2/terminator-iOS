import XCTest

/// Changing what the lists show: editing an activity, deleting a measurement.
final class ActivityUITests: UITestCase {
    func testEditAnActivity() throws {
        logIn()
        let run = app.staticTexts["Morning Run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        run.tap()
        app.buttons["activity.edit"].firstMatch.tap()

        let commute = app.switches["edit.commute"]
        XCTAssertTrue(commute.waitForExistence(timeout: 5))
        // The switch itself, not the row: tapping a row's middle doesn't always flip it. On a busy
        // machine a tap can still be lost, so check that it flipped, and try once more if not.
        let toggle = commute.switches.firstMatch
        toggle.tap()
        if !waitForValue("1", of: toggle) {
            toggle.tap()
        }
        XCTAssertTrue(waitForValue("1", of: toggle))
        let save = app.buttons["edit.save"]
        XCTAssertTrue(save.isEnabled)  // only once something changed
        save.tap()

        let tags = app.staticTexts["activity.tags"]
        XCTAssertTrue(tags.waitForExistence(timeout: 10))
        XCTAssertEqual(tags.label, "Commute")
    }

    func testDeleteAMeasurement() throws {
        logIn()
        XCTAssertTrue(app.staticTexts["Morning Run"].waitForExistence(timeout: 10))
        app.buttons["Health"].firstMatch.tap()
        let weight = app.staticTexts["74.8 kg"]
        XCTAssertTrue(weight.waitForExistence(timeout: 10))

        weight.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()

        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: weight)
        waitForExpectations(timeout: 10)
    }
}

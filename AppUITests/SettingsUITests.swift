import XCTest

/// Settings: About, reporting a bug, and the account's confirmations.
final class SettingsUITests: UITestCase {
    func testAboutShowsTheVersions() throws {
        logIn()
        XCTAssertTrue(app.staticTexts["Morning Run"].waitForExistence(timeout: 10))
        app.buttons["Settings"].firstMatch.tap()
        let about = app.buttons["settings.about"]
        scrollTo(about)
        about.tap()
        // The fake server's version. A form row reads as one element, its label and value together.
        let version = app.descendants(matching: .any).matching(identifier: "about.serverVersion").firstMatch
        XCTAssertTrue(version.waitForExistence(timeout: 10))
        let shown = NSPredicate { _, _ in
            version.label.contains("0.41.0") || (version.value as? String)?.contains("0.41.0") == true
                || version.staticTexts["0.41.0"].exists
        }
        expectation(for: shown, evaluatedWith: nil)
        waitForExpectations(timeout: 10)
    }

    func testReportABug() throws {
        logIn()
        XCTAssertTrue(app.staticTexts["Morning Run"].waitForExistence(timeout: 10))
        app.buttons["Settings"].firstMatch.tap()
        let report = app.buttons["settings.reportBug"]
        scrollTo(report)
        report.tap()

        expectReportCollected()  // scrolls down to the preview
        // At the top of the form: scroll back to it. Looked up by identifier whatever its kind (a
        // vertical text field can read as a text view or a text field).
        let summary = app.descendants(matching: .any).matching(identifier: "bugReport.summary").firstMatch
        scrollBackTo(summary)
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.isHittable)
        summary.tap()
        summary.typeText("The list didn't refresh.")
        XCTAssertEqual(summary.value as? String, "The list didn't refresh.")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(report.waitForExistence(timeout: 5))
    }

    func testLogOutEverywhereCanBeCancelled() throws {
        logIn()
        XCTAssertTrue(app.staticTexts["Morning Run"].waitForExistence(timeout: 10))
        app.buttons["Settings"].firstMatch.tap()
        let everywhere = app.buttons["settings.logoutEverywhere"]
        scrollTo(everywhere)
        everywhere.tap()

        let alert = app.alerts["Log out everywhere?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.buttons["Log out everywhere"].exists)
        alert.buttons["Cancel"].firstMatch.tap()

        XCTAssertFalse(alert.exists)
        XCTAssertTrue(everywhere.exists)  // still logged in
    }

    func testDeleteAccountAsksOnceMore() throws {
        logIn()
        XCTAssertTrue(app.staticTexts["Morning Run"].waitForExistence(timeout: 10))
        app.buttons["Settings"].firstMatch.tap()
        let delete = app.buttons["settings.deleteAccount"]
        scrollTo(delete)
        delete.tap()

        let password = app.secureTextFields["deleteAccount.password"]
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        password.tap()
        password.typeText("password")
        app.buttons["deleteAccount.submit"].tap()

        let alert = app.alerts["Delete your account?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(password.exists)  // nothing deleted: still on the sheet

        app.buttons["deleteAccount.submit"].tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Delete account"].firstMatch.tap()
        XCTAssertTrue(app.textFields["login.email"].waitForExistence(timeout: 10))
    }
}

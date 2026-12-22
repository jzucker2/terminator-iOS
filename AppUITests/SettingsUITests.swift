import XCTest

/// Settings: About, reporting a bug, and the account's confirmations.
final class SettingsUITests: UITestCase {
    func testAboutShowsTheVersions() throws {
        waitForHome()
        openSettings()
        let about = app.buttons["settings.about"]
        scrollTo(about)
        about.tap()
        // The fake server's version. A form row reads as one element, its label and value together.
        let version = app.descendants(matching: .any).matching(identifier: "about.serverVersion").firstMatch
        XCTAssertTrue(version.waitForExistence(timeout: 10))
        let shown = NSPredicate { _, _ in
            version.label.contains("0.91.0") || (version.value as? String)?.contains("0.91.0") == true
                || version.staticTexts["0.91.0"].exists
        }
        expectation(for: shown, evaluatedWith: nil)
        waitForExpectations(timeout: 10)
    }

    func testReportABug() throws {
        waitForHome()
        openSettings()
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
        type("The list didn't refresh.", into: summary)
        XCTAssertEqual(summary.value as? String, "The list didn't refresh.")
        // Logged in, it can be sent to the server too (the fake one stores it).
        let send = app.buttons["bugReport.send"]
        scrollTo(send)
        send.tap()
        XCTAssertTrue(app.descendants(matching: .any)["bugReport.sent"].waitForExistence(timeout: 15), "Sending didn't finish")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(report.waitForExistence(timeout: 5))
    }

    func testLogOutEverywhereCanBeCancelled() throws {
        waitForHome()
        openSettings()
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
        waitForHome()
        openSettings()
        let delete = app.buttons["settings.deleteAccount"]
        scrollTo(delete)
        delete.tap()

        let password = app.secureTextFields["deleteAccount.password"]
        type("password", into: password)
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

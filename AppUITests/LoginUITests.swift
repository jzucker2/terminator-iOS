import XCTest

/// Logging in and out: a password, a wrong one, a typed code, and a bug report from the login screen.
final class LoginUITests: UITestCase {
    override var launchesLoggedIn: Bool { false }

    func testLogInSeeActivitiesAndLogOut() throws {
        logIn()
        waitForHome()

        openSettings()
        // Log out is at the end of a long form, which makes rows as they scroll into view.
        // `scrollTo` looks for the row before asking whether it can be tapped: asking first, of a
        // row not made yet, retries over the whole form and once timed out on CI (0.32.0).
        let logOut = app.buttons["settings.logout"]
        scrollTo(logOut)
        XCTAssertTrue(logOut.waitForExistence(timeout: 5))
        logOut.tap()
        let alert = app.alerts["Log out?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Log out"].firstMatch.tap()

        XCTAssertTrue(app.textFields["login.email"].waitForExistence(timeout: 10))
    }

    func testAWrongPasswordSaysSo() throws {
        logIn(password: "wrong")
        XCTAssertTrue(app.staticTexts["login.error"].waitForExistence(timeout: 10)
            || app.otherElements["login.error"].waitForExistence(timeout: 1))
    }

    func testLogInWithATypedCode() throws {
        XCTAssertTrue(app.textFields["login.email"].waitForExistence(timeout: 10))
        let typeCode = app.buttons["login.typeCode"]
        scrollTo(typeCode)  // below the password form
        typeCode.tap()

        let code = app.textFields["pair.code"]
        type("k7q2 m9xd 4tpa", into: code)  // as typed: case and spaces don't matter
        app.buttons["pair.submit"].tap()

        waitForHome()
    }

    func testSignUpLogsIn() throws {
        XCTAssertTrue(app.textFields["login.email"].waitForExistence(timeout: 10))
        let signUp = app.buttons["login.signUp"]
        scrollTo(signUp)  // below the password form
        signUp.tap()

        // The fake server takes anyone (`open`), so no invite code is asked for.
        let email = app.textFields["signup.email"]
        type("grace@example.com", into: email)
        type("a long password", into: app.secureTextFields["signup.password"])
        let submit = app.buttons["signup.submit"]
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        XCTAssertTrue(submit.isEnabled)
        submit.tap()

        waitForHome()
    }

    func testReportABugBeforeLoggingIn() throws {
        XCTAssertTrue(app.textFields["login.email"].waitForExistence(timeout: 10))
        // At the end of the login form, below the QR code's section: scroll to it.
        let report = app.buttons["login.reportBug"]
        scrollTo(report)
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        report.tap()
        expectReportCollected()
    }
}

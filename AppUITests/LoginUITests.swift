import XCTest

/// Logging in and out: a password, a wrong one, a typed code, and a bug report from the login screen.
final class LoginUITests: UITestCase {
    func testLogInSeeActivitiesAndLogOut() throws {
        logIn()
        XCTAssertTrue(app.staticTexts["Morning Run"].waitForExistence(timeout: 10))

        app.buttons["Settings"].firstMatch.tap()
        // Log out is at the end of a long form, which loads rows as they scroll into view.
        let logOut = app.buttons["settings.logout"]
        for _ in 0..<8 where !logOut.isHittable {
            app.swipeUp()
        }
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
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        code.tap()
        code.typeText("k7q2 m9xd 4tpa")  // as typed: case and spaces don't matter
        app.buttons["pair.submit"].tap()

        XCTAssertTrue(app.staticTexts["Morning Run"].waitForExistence(timeout: 10))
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

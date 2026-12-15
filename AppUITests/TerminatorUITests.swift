import XCTest

/// Runs the app against its built-in fake server (`-ui-testing`): no backend needed.
@MainActor
final class TerminatorUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-ui-testing"]
        app.launch()
    }

    private func logIn(password: String = "password") {
        let email = app.textFields["login.email"]
        XCTAssertTrue(email.waitForExistence(timeout: 10))
        email.tap()
        email.typeText("ada@example.com")
        let passwordField = app.secureTextFields["login.password"]
        passwordField.tap()
        passwordField.typeText(password)
        app.buttons["login.submit"].tap()
    }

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

    /// Scrolls a form until the element is on screen: forms load rows as they appear.
    private func scrollTo(_ element: XCUIElement) {
        for _ in 0..<8 where !element.isHittable {
            app.swipeUp()
        }
    }

    /// Scrolls back up until the element is on screen, after checking something lower down.
    private func scrollBackTo(_ element: XCUIElement) {
        for _ in 0..<8 where !element.isHittable {
            app.swipeDown()
        }
    }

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

    /// Waits for the bug report's facts, then checks the preview shows them, before anything is
    /// typed. Share is in the toolbar, always on screen, and appears once they're collected (reading
    /// the logs can take a while on CI). The preview is lower in the form: with the keyboard up it
    /// can be off screen, and a form doesn't make rows it isn't showing.
    private func expectReportCollected() {
        XCTAssertTrue(app.buttons["bugReport.share"].waitForExistence(timeout: 30))
        let preview = app.staticTexts["bugReport.preview"]
        scrollTo(preview)
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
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

    func testAWrongPasswordSaysSo() throws {
        logIn(password: "wrong")
        XCTAssertTrue(app.staticTexts["login.error"].waitForExistence(timeout: 10)
            || app.otherElements["login.error"].waitForExistence(timeout: 1))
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

    /// Whether the element's value becomes `value` (a switch's "0" or "1") within the timeout.
    private func waitForValue(_ value: String, of element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate(format: "value == %@", value)
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)], timeout: timeout) == .completed
    }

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
}

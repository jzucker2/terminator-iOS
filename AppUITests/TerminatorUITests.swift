import XCTest

/// Runs the app against its built-in fake server (`-ui-testing`): no backend needed.
@MainActor
final class TerminatorUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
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
        app.buttons["settings.logout.confirm"].firstMatch.tap()

        XCTAssertTrue(app.textFields["login.email"].waitForExistence(timeout: 10))
    }

    func testAWrongPasswordSaysSo() throws {
        logIn(password: "wrong")
        XCTAssertTrue(app.staticTexts["login.error"].waitForExistence(timeout: 10)
            || app.otherElements["login.error"].waitForExistence(timeout: 1))
    }

    func testAddAMeasurementByHand() throws {
        logIn()
        XCTAssertTrue(app.staticTexts["Morning Run"].waitForExistence(timeout: 10))
        app.buttons["Health"].firstMatch.tap()
        let add = app.buttons["health.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()

        let value = app.textFields["add.value"]
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        value.tap()
        value.typeText("72.5")
        app.buttons["add.save"].tap()

        XCTAssertTrue(app.staticTexts["72.5 kg"].waitForExistence(timeout: 10))
    }
}

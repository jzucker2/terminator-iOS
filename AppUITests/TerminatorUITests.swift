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
        app.buttons["settings.logout.confirm"].firstMatch.tap()

        XCTAssertTrue(app.textFields["login.email"].waitForExistence(timeout: 10))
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
}

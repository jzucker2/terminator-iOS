import XCTest

/// The UI tests' shared setup and helpers. Each test runs the app against its built-in fake
/// server (`-ui-testing`): no backend needed. The tests are split into classes by area because
/// Xcode runs them in parallel a class at a time (`make test-ui PARALLEL=1`), so one class would
/// all run on one simulator. Each test must stand alone (AGENTS.md).
@MainActor
class UITestCase: XCTestCase {
    let app = XCUIApplication()

    /// Whether the app logs in at launch (`-ui-testing-logged-in`): typing the login is the
    /// slowest part of a test, so only the tests of logging in (`LoginUITests`) type it.
    var launchesLoggedIn: Bool { true }

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-ui-testing"] + (launchesLoggedIn ? ["-ui-testing-logged-in"] : [])
        app.launch()
    }

    func logIn(password: String = "password") {
        let email = app.textFields["login.email"]
        XCTAssertTrue(email.waitForExistence(timeout: 10))
        email.tap()
        email.typeText("ada@example.com")
        let passwordField = app.secureTextFields["login.password"]
        passwordField.tap()
        passwordField.typeText(password)
        app.buttons["login.submit"].tap()
    }

    /// Waits for Home, the first tab after logging in: its title is always there, whatever the
    /// cache holds.
    func waitForHome() {
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 15))
    }

    /// Opens a tab and checks it opened, by its title: a tap can be lost on a busy machine.
    func openTab(_ name: String) {
        let title = app.navigationBars[name]
        for _ in 0..<3 where !title.exists {
            app.buttons[name].firstMatch.tap()
            _ = title.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(title.exists, "the \(name) tab didn't open")
    }

    /// Opens Settings, from the Profile tab's toolbar, and checks it opened.
    func openSettings() {
        openTab("Profile")
        let title = app.navigationBars["Settings"]
        let button = app.buttons["profile.settings"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        for _ in 0..<3 where !title.exists {
            button.tap()
            _ = title.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(title.exists, "Settings didn't open")
    }

    /// Scrolls a form until the element is on screen: forms load rows as they appear.
    func scrollTo(_ element: XCUIElement) {
        for _ in 0..<8 where !isOnScreen(element) {
            app.swipeUp()
        }
    }

    /// Scrolls back up until the element is on screen, after checking something lower down.
    func scrollBackTo(_ element: XCUIElement) {
        for _ in 0..<8 where !isOnScreen(element) {
            app.swipeDown()
        }
    }

    /// Whether the element is there and can be tapped. `exists` is one look; `isHittable` on a row
    /// the form hasn't made yet retries for a couple of seconds before it says no.
    private func isOnScreen(_ element: XCUIElement) -> Bool {
        element.exists && element.isHittable
    }

    /// Waits for the bug report's facts, then checks the preview shows them, before anything is
    /// typed. Share is in the toolbar, always on screen, and appears once they're collected (reading
    /// the logs can take a while on CI). The preview is lower in the form: with the keyboard up it
    /// can be off screen, and a form doesn't make rows it isn't showing.
    func expectReportCollected() {
        XCTAssertTrue(app.buttons["bugReport.share"].waitForExistence(timeout: 30))
        let preview = app.staticTexts["bugReport.preview"]
        scrollTo(preview)
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
    }

    /// Whether the element's value becomes `value` (a switch's "0" or "1") within the timeout.
    func waitForValue(_ value: String, of element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate(format: "value == %@", value)
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)], timeout: timeout) == .completed
    }
}

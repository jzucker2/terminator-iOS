import XCTest

/// The UI tests' shared setup and helpers. Each test runs the app against its built-in fake
/// server (`-ui-testing`): no backend needed. The tests are split into classes by area because
/// Xcode runs them in parallel a class at a time (`make test-ui` and CI use two simulators), so
/// one class would all run on one. Each test must stand alone (AGENTS.md).
@MainActor
class UITestCase: XCTestCase {
    let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-ui-testing"]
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

    /// Scrolls a form until the element is on screen: forms load rows as they appear.
    func scrollTo(_ element: XCUIElement) {
        for _ in 0..<8 where !element.isHittable {
            app.swipeUp()
        }
    }

    /// Scrolls back up until the element is on screen, after checking something lower down.
    func scrollBackTo(_ element: XCUIElement) {
        for _ in 0..<8 where !element.isHittable {
            app.swipeDown()
        }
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

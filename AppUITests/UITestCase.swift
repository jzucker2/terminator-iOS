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

    /// More launch arguments, for a class whose tests need the fake server set up otherwise
    /// (`-ui-testing-quiet-day`).
    var extraLaunchArguments: [String] { [] }

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-ui-testing"] + (launchesLoggedIn ? ["-ui-testing-logged-in"] : []) + extraLaunchArguments
        app.launch()
    }

    func logIn(password: String = "password") {
        let email = app.textFields["login.email"]
        XCTAssertTrue(email.waitForExistence(timeout: 10))
        type("ada@example.com", into: email)
        type(password, into: app.secureTextFields["login.password"])
        app.buttons["login.submit"].tap()
    }

    /// Taps a field until it has the keyboard's focus, then types: on a busy machine the focus
    /// can come after the tap returns, and typing before it fails ("Neither element nor any
    /// descendant has keyboard focus").
    func type(_ text: String, into field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        for _ in 0..<3 {
            if field.value(forKey: "hasKeyboardFocus") as? Bool ?? false { break }
            field.tap()
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: field)], timeout: 5)
        }
        XCTAssertTrue(field.value(forKey: "hasKeyboardFocus") as? Bool ?? false, "the field didn't take the keyboard's focus")
        field.typeText(text)
    }

    /// Waits for Home, the first tab after logging in: its title is always there, whatever the
    /// cache holds.
    func waitForHome() {
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 15))
    }

    /// Taps `button` until `shown` is there (a screen's title, say): a tap can be lost on a busy
    /// machine. Three tries, and none once it's there. (A `for ... where` loop here kept looking
    /// after it was, which costs a query each time: on a slow runner, seconds.)
    func tap(_ button: XCUIElement, until shown: XCUIElement) {
        for _ in 0..<3 {
            if shown.exists { return }
            button.tap()
            _ = shown.waitForExistence(timeout: 5)
        }
    }

    /// Taps a form's Save once it can be tapped, and checks the form closed. Right after typing, Save may
    /// still be off for a moment, and the tap does nothing (0.50.0). A tap can be lost too, so it taps
    /// once more: every form's Save is safe to tap twice.
    func save(with button: XCUIElement) {
        let enabled = NSPredicate(format: "exists == true AND isEnabled == true")
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: enabled, object: button)], timeout: 15), .completed,
            "Save can't be tapped"
        )
        button.tap()
        if button.waitForNonExistence(timeout: 10) { return }
        button.tap()
        XCTAssertTrue(button.waitForNonExistence(timeout: 10), "the form didn't close when saved")
    }

    /// Opens a tab and checks it opened, by its title: a tap can be lost on a busy machine.
    func openTab(_ name: String) {
        let title = app.navigationBars[name]
        tap(app.buttons[name].firstMatch, until: title)
        XCTAssertTrue(title.exists, "the \(name) tab didn't open")
    }

    /// Opens Settings, from the Profile tab's toolbar, and checks it opened.
    func openSettings() {
        openTab("Profile")
        let title = app.navigationBars["Settings"]
        let button = app.buttons["profile.settings"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        tap(button, until: title)
        XCTAssertTrue(title.exists, "Settings didn't open")
    }

    /// Scrolls a form until the element is on screen: forms load rows as they appear. Stops as
    /// soon as it is: each look queries the screen, which on a slow runner with a long text on it
    /// (the bug report's preview) took seconds. (Until 0.33.0, `for ... where` here looked all 8
    /// times even once it was on screen, and one test spent 40 seconds looking.)
    func scrollTo(_ element: XCUIElement) {
        for _ in 0..<8 {
            if isOnScreen(element) { return liftOffTabBar(element) }
            app.swipeUp()
        }
    }

    /// A row partly behind the tab bar says it can be tapped, but XCTest may tap it right at the bar's
    /// edge, which opened Home instead (0.50.0). One small scroll, at most: on a sheet, or at a
    /// form's end, there may be nothing more to scroll.
    private func liftOffTabBar(_ element: XCUIElement) {
        let bar = app.tabBars.firstMatch
        guard bar.exists, element.frame.maxY > bar.frame.minY else { return }
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .default, thenHoldForDuration: 0.1)
    }

    /// Scrolls a list a third of a screen at a time until it has made the row, for one just below
    /// what's shown that a whole swipe could go past. A tap then brings the row into view.
    func scrollUntilMade(_ row: XCUIElement) {
        for _ in 0..<8 {
            if row.exists { return }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .default, thenHoldForDuration: 0.1)
        }
    }

    /// Scrolls back up until the element is on screen, after checking something lower down.
    func scrollBackTo(_ element: XCUIElement) {
        for _ in 0..<8 {
            if isOnScreen(element) { return }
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

    /// Turns a switch on, and checks it did. A tap can be lost on a busy machine, so it taps again,
    /// but only if the switch still reads off when looked at once more: a wait that ran out
    /// doesn't mean the tap was lost. (Tapping again whenever the wait ran out once turned it back
    /// off: on a slow runner the first tap had worked, but each look took 4 seconds.)
    func turnOn(_ toggle: XCUIElement) {
        toggle.tap()
        if !waitForValue("1", of: toggle, timeout: 15), toggle.value as? String == "0" {
            toggle.tap()
        }
        XCTAssertTrue(waitForValue("1", of: toggle, timeout: 15), "the switch didn't turn on")
    }

    /// Whether the element's value becomes `value` (a switch's "0" or "1") within the timeout.
    func waitForValue(_ value: String, of element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate(format: "value == %@", value)
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)], timeout: timeout) == .completed
    }
}

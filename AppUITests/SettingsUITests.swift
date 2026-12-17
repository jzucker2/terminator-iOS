import XCTest

/// Settings: About, name presets, reporting a bug, and the account's confirmations.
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
            version.label.contains("0.66.0") || (version.value as? String)?.contains("0.66.0") == true
                || version.staticTexts["0.66.0"].exists
        }
        expectation(for: shown, evaluatedWith: nil)
        waitForExpectations(timeout: 10)
    }

    /// Settings › Preferences › Name presets: a name added to a sport, and a sport added. The
    /// editing itself (rename, reorder, remove, limits) is AppModel's, tested in unit tests.
    func testANamePresetIsAdded() throws {
        waitForHome()
        openSettings()
        let presets = app.buttons["settings.namePresets"]
        scrollTo(presets)
        presets.tap()
        XCTAssertTrue(app.navigationBars["Name presets"].waitForExistence(timeout: 10))
        let workout = app.buttons["presets.sport.Workout"]
        XCTAssertTrue(workout.waitForExistence(timeout: 10), "the presets weren't read")
        workout.tap()
        XCTAssertTrue(app.navigationBars["Workout"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["presets.name.Leg day"].exists)
        app.buttons["presets.addName"].tap()
        // An alert's field and buttons don't take identifiers: found by its title and their labels.
        let adding = app.alerts["Add a name"]
        type("Core", into: adding.textFields.firstMatch)
        adding.buttons["Add"].tap()
        // The server's answer: shown once it's saved.
        XCTAssertTrue(app.buttons["presets.name.Core"].waitForExistence(timeout: 10))

        // A sport with none: picked, given its first name, and then listed.
        app.navigationBars["Workout"].buttons.firstMatch.tap()
        let addSport = app.buttons["presets.addSport"]
        XCTAssertTrue(addSport.waitForExistence(timeout: 5))
        addSport.tap()
        let run = app.buttons["presets.pick.Run"]
        XCTAssertTrue(run.waitForExistence(timeout: 5))
        run.tap()
        let first = app.alerts["A name for Run"]
        type("Tempo", into: first.textFields.firstMatch)
        first.buttons["Add"].tap()
        XCTAssertTrue(app.buttons["presets.sport.Run"].waitForExistence(timeout: 10), "the sport wasn't added")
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

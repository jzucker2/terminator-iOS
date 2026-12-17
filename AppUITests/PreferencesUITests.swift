import XCTest

/// Settings › Preferences. A class of its own, apart from `SettingsUITests`, so CI can run it in
/// another shard (docs/testing.md, "Balancing the shards").
final class PreferencesUITests: UITestCase {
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
}

import XCTest

/// Changing what the lists show: picking shoes from the list's menu and editing an activity,
/// filtering activities and their totals, deleting a measurement.
final class ActivityUITests: UITestCase {
    func testEditAnActivity() throws {
        waitForHome()
        openTab("Activities")
        let run = app.staticTexts["Morning Run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        // The run's weather and air quality on its row, from the server's summary.
        XCTAssertTrue(app.descendants(matching: .any)["activity.row.conditions"].firstMatch.waitForExistence(timeout: 10))
        // Shoes from the list's menu, without opening it.
        run.press(forDuration: 1.2)
        let shoes = app.buttons["Shoes"]
        // Long waits: on a slow CI runner each check took about 4 seconds, so 5 allowed only one.
        XCTAssertTrue(shoes.waitForExistence(timeout: 15), "the context menu didn't open")
        shoes.tap()
        let flats = app.buttons["Race flats"]
        XCTAssertTrue(flats.waitForExistence(timeout: 15))
        flats.tap()
        run.tap()
        let gear = app.descendants(matching: .any)["activity.gear"]
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        XCTAssertTrue(gear.label.contains("Race flats"), "the shoes weren't picked: \(gear.label)")
        app.buttons["activity.edit"].firstMatch.tap()

        let commute = app.switches["edit.commute"]
        XCTAssertTrue(commute.waitForExistence(timeout: 5))
        // The sheet opens at half height, with Commute on its last row beside the home indicator,
        // where a tap can be lost (on CI, both were). Pulled up to full height, it's mid-screen.
        // Dragged by its title bar, as a person would: a quick swipe scrolls the form instead.
        let window = app.windows.firstMatch
        let screenHeight = window.frame.height
        app.navigationBars["Edit"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.2, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)))
        // The switch inside the identified element: that one has no frame of its own.
        let toggle = commute.switches.firstMatch
        // A long wait: each look is a query, and on a slow CI runner one taken while the sheet
        // moved took 9 seconds and then had to retry, so 10 seconds allowed only that one look.
        let raised = NSPredicate { _, _ in toggle.frame.maxY < screenHeight * 0.75 }
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: raised, object: nil)], timeout: 30), .completed,
            "the edit sheet didn't grow to full height"
        )
        // The switch itself, not the row: tapping a row's middle doesn't always flip it.
        turnOn(toggle)
        let save = app.buttons["edit.save"]
        XCTAssertTrue(save.isEnabled)  // only once something changed
        self.save(with: save)

        let tags = app.staticTexts["activity.tags"]
        XCTAssertTrue(tags.waitForExistence(timeout: 10))
        XCTAssertEqual(tags.label, "Commute")
        // Its weather and air quality, read as the page opened: the sample has every source's.
        let conditions = app.descendants(matching: .any)["activity.conditions"]
        XCTAssertTrue(conditions.waitForExistence(timeout: 10), "the run's conditions didn't show")
        // A row's label and value read as one element: matched by what it contains.
        let aqi = conditions.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "AQI 40 Good (O3)"))
        XCTAssertTrue(aqi.firstMatch.exists, "the air quality didn't show its AQI in words")
        // Its route, above them: the sample run has one, on a map or as its shape.
        XCTAssertTrue(app.descendants(matching: .any)["activity.route"].exists, "the run's route didn't show")
        XCTAssertTrue(app.descendants(matching: .any)["activity.routeStyle"].exists)
    }

    func testFilteringActivitiesTheirTotalsAndRecords() throws {
        waitForHome()
        openTab("Activities")
        let run = app.staticTexts["Morning Run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        // Yoga only: the runs go, the yoga stays.
        app.buttons["activities.filter"].tap()
        let yoga = app.buttons["Yoga"]
        XCTAssertTrue(yoga.waitForExistence(timeout: 5), "the filter menu didn't open")
        yoga.tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: run)
        wait(for: [gone], timeout: 10)
        XCTAssertTrue(app.staticTexts["Evening Yoga"].exists)
        // The totals add up what the filter shows: the one yoga session.
        app.buttons["activities.totals"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["totals.chart"].waitForExistence(timeout: 15), "the totals weren't read")
        let summary = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '1 activity'")).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()

        // Records, beside Totals: the fake server's Tempo Tuesday has its full details, so its best
        // efforts are the records; Morning Run doesn't, so Records says so at the end of its list,
        // and lists it. It opens behind Records, which closes.
        let records = app.buttons["activities.records"]
        XCTAssertTrue(records.waitForExistence(timeout: 10), "Totals didn't close")
        records.tap()
        XCTAssertTrue(app.buttons["records.effort"].firstMatch.waitForExistence(timeout: 15), "the records weren't read")
        let missing = app.buttons["records.withoutDetails"]
        scrollTo(missing)
        XCTAssertTrue(missing.exists, "Records didn't count the run without full details")
        missing.tap()
        let listed = app.buttons["records.runWithoutDetails"].firstMatch
        XCTAssertTrue(listed.waitForExistence(timeout: 15), "the runs without full details weren't listed")
        listed.tap()
        XCTAssertTrue(app.buttons["activity.edit"].waitForExistence(timeout: 15), "the run didn't open")
        XCTAssertFalse(missing.exists)
    }

    func testAddAndDeleteAMeasurement() throws {
        waitForHome()
        openTab("Health")
        let weight = app.staticTexts["74.8 kg"]
        XCTAssertTrue(weight.waitForExistence(timeout: 10))

        // Its chart opens from the section's header, and comes back.
        app.buttons["health.chart.weight"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["health.chart"].firstMatch.waitForExistence(timeout: 10), "no chart")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(weight.waitForExistence(timeout: 10))

        weight.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()

        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: weight)
        waitForExpectations(timeout: 10)

        // One added by hand takes its place in the list.
        let value = app.textFields["addMeasurement.value"]
        tap(app.buttons["health.add"].firstMatch, until: value)
        let save = app.buttons["addMeasurement.save"]
        XCTAssertFalse(save.isEnabled)
        type("73", into: value)
        self.save(with: save)
        XCTAssertTrue(app.staticTexts["73 kg"].waitForExistence(timeout: 10), "the new weight isn't listed")
    }
}

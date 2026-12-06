import XCTest

final class OnboardingAndSettingsUITests: BakerUITestCase {
    func testSkipOpensTodayRelaunchStaysAndBackupsAreReachable() {
        let (app, _) = launchLiveDiary(prefix: "entry-skip")
        let begin = app.buttons["native-welcome-start"]
        XCTAssertTrue(begin.waitForExistence(timeout: 15))
        begin.tap()
        let skip = app.buttons["native-onboarding-skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        skip.tap()
        let start = app.buttons["native-onboarding-ready-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        let add = app.buttons["native-today-add-button"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))

        app.terminate()
        app.launch()
        XCTAssertTrue(add.waitForExistence(timeout: 15))
        XCTAssertFalse(begin.exists)

        app.buttons["native-today-profile-link"].tap()
        let settings = app.buttons["native-profile-settings-link"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        reveal(settings, in: app)
        settings.tap()
        let backups = app.buttons["native-settings-backups-row"]
        XCTAssertTrue(backups.waitForExistence(timeout: 5))
        reveal(backups, in: app, swipes: 6)
        backups.tap()
        XCTAssertTrue(element(app, "native-settings-backups-page").waitForExistence(timeout: 5))
    }

    func testProfileRenameSurvivesReopeningEditor() {
        let app = launch(screen: "Profile")
        let identity = app.buttons["native-profile-edit-identity"]
        XCTAssertTrue(identity.waitForExistence(timeout: 10))
        identity.tap()
        let name = app.textFields["native-edit-profile-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        let oldName = name.value as? String ?? ""
        let updatedName = "Alex Morgan"
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: oldName.count) + updatedName)
        app.buttons["native-edit-profile-save"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 3))
        XCTAssertTrue(identity.label.contains(updatedName))
    }

    func testEverySettingsSubpageOpensAndReturns() {
        let app = launch(screen: "Settings")
        let pages: [(row: String, page: String, title: String)] = [
            ("native-settings-photo-analysis-row", "native-settings-provider-page", "Photo analysis"),
            ("native-settings-backups-row", "native-settings-backups-page", "Backups"),
            ("native-settings-about-row", "native-settings-about-page", "About"),
        ]
        for item in pages {
            let row = app.buttons[item.row]
            reveal(row, in: app)
            row.tap()
            XCTAssertTrue(element(app, item.page).waitForExistence(timeout: 5), item.page)
            XCTAssertTrue(app.navigationBars[item.title].exists)
            tapBack(app)
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        }
    }

    func testMacroFactorImportAndReimportGuard() {
        let app = XCUIApplication()
        app.launchArguments = ["-devScreen", "SettingsBackups", "-state", "populated", "-mfProof"]
        app.launchEnvironment["BAKER_TEST_MACROFACTOR_CSV"] = """
        Date,Time,Food Name,Serving Size,Serving Qty,Serving Weight (g),Calories (kcal),Fat (g),Carbs (g),Protein (g)
        2032-02-14,08:00,Oats,g,100,1,150,3,22,5
        2032-02-15,08:00,Oats,g,100,1,150,3,22,5
        """
        app.launch()
        let choose = app.buttons["mf-choose"]
        reveal(choose, in: app)
        choose.tap()
        let commit = app.buttons["mf-commit"]
        XCTAssertTrue(commit.waitForExistence(timeout: 15))
        commit.tap()
        XCTAssertTrue(app.navigationBars["Import complete"].waitForExistence(timeout: 15))
        XCTAssertEqual(element(app, "mf-added-meals").value as? String, "2")
        XCTAssertEqual(element(app, "mf-added-foods").value as? String, "1")
        app.buttons["Done"].tap()
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        choose.tap()
        XCTAssertTrue(commit.waitForExistence(timeout: 15))
        XCTAssertEqual(commit.label, "No new meals")
        XCTAssertFalse(commit.isEnabled)
    }

    func testDailyCopyWithoutICloudTurnsBackOffWithOneNote() {
        let app = launch(screen: "SettingsBackups", extra: ["-noICloud"])
        let toggle = app.switches["native-settings-icloud-copies"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        let note = app.staticTexts["native-settings-icloud-note"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(app.alerts.count, 0)
        let off = expectation(for: NSPredicate(format: "value == '0'"), evaluatedWith: toggle)
        wait(for: [off], timeout: 5)
    }

    func testDevRouteOnboardingSkipReachesTodayWithoutSpinner() {
        let app = launch(screen: "Welcome", state: "empty")
        let begin = app.buttons["native-welcome-start"]
        XCTAssertTrue(begin.waitForExistence(timeout: 15))
        begin.tap()
        let skip = app.buttons["native-onboarding-skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        skip.tap()
        let start = app.buttons["native-onboarding-ready-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        XCTAssertTrue(app.buttons["native-today-add-button"].waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "native-today-loading").exists)
    }
}

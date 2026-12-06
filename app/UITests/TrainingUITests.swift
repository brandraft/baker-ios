import XCTest

final class TrainingUITests: BakerUITestCase {
    private func exerciseName(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "identifier == 'training-exercise-name' AND label == %@", name)).firstMatch
    }

    func testCardAddsASetAndSkipsOneWithUndo() {
        let app = launch(screen: "Workout", longToasts: true)
        let add = app.buttons["training-ledger-add-set"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        XCTAssertEqual(add.value as? String, "1 of 3 sets")
        add.tap()
        let fourth = app.buttons.matching(NSPredicate(format: "identifier == 'training-set-actions' AND label BEGINSWITH 'Set 4,'")).firstMatch
        XCTAssertTrue(fourth.waitForExistence(timeout: 5))
        fourth.tap()
        let skip = app.buttons["training-row-skip-set"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        skip.tap()
        XCTAssertTrue(fourth.waitForNonExistence(timeout: 5))
        let undo = app.buttons["training-skip-toast-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        undo.tap()
        XCTAssertTrue(fourth.waitForExistence(timeout: 5))
    }

    func testRestBarDocksUnderEditableCanvasAndUndoCancelsSet() {
        let app = launch(screen: "Workout", longToasts: true)
        let complete = app.buttons["training-complete-set"].firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 10))
        complete.tap()
        let clock = app.staticTexts["training-rest-clock"]
        XCTAssertTrue(clock.waitForExistence(timeout: 5))
        let undo = app.buttons["training-undo-toast-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["training-skip-rest"].exists)
        undo.tap()
        XCTAssertTrue(clock.waitForNonExistence(timeout: 5))
    }

    func testReplaceSwapsExerciseInPlace() {
        let app = launch(screen: "Workout")
        let raise = exerciseName(app, "Dumbbell lateral raise")
        XCTAssertTrue(raise.waitForExistence(timeout: 10))
        let actions = app.buttons.matching(identifier: "training-exercise-actions").element(boundBy: 3)
        reveal(actions, in: app)
        actions.tap()
        let replace = app.buttons["training-replace-exercise"]
        XCTAssertTrue(replace.waitForExistence(timeout: 5))
        XCTAssertEqual(replace.label, "Replace")
        replace.tap()
        let pick = app.buttons["training-pick-assisted-pull-up"]
        XCTAssertTrue(pick.waitForExistence(timeout: 5))
        pick.tap()
        app.buttons["training-add-selected"].tap()
        XCTAssertTrue(exerciseName(app, "Assisted pull-up").waitForExistence(timeout: 5))
        XCTAssertTrue(raise.waitForNonExistence(timeout: 5))
    }

    func testWorkoutCompletesSavesAndCanRepeat() {
        let app = launch(screen: "Workout")
        let complete = app.buttons["training-complete-set"].firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 10))
        complete.tap()
        app.buttons["training-finish"].tap()
        let save = app.buttons["training-save-workout"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()

        XCTAssertTrue(app.buttons["native-today-profile-link"].waitForExistence(timeout: 5))
        let lift = app.buttons["training-open"]
        reveal(lift, in: app, swipes: 6)
        lift.tap()
        let history = app.buttons["training-history"]
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        history.tap()
        let newest = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'training-history-' AND identifier != 'training-history-search-toggle' AND identifier != 'training-history-search'")).firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 5))
        reveal(newest, in: app, swipes: 6)
        newest.tap()
        let repeatButton = app.buttons["training-repeat"]
        XCTAssertTrue(repeatButton.waitForExistence(timeout: 5))
        repeatButton.tap()
        XCTAssertTrue(app.buttons["training-complete-set"].firstMatch.waitForExistence(timeout: 5))
    }

    func testRoutineEditorAddsSetAndKeepsControlsReachable() {
        let app = launch(screen: "RoutineEditor")
        XCTAssertTrue(app.staticTexts["Last 60 × 8"].firstMatch.waitForExistence(timeout: 10))
        let add = app.buttons["training-editor-add-set"].firstMatch
        reveal(add, in: app, swipes: 6)
        add.tap()
        XCTAssertTrue(element(app, "training-editor-set-3").waitForExistence(timeout: 3))
    }
}

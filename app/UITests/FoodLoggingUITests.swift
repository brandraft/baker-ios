import XCTest

final class FoodLoggingUITests: BakerUITestCase {
    private func firstRow(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'native-food-row-'")).firstMatch
    }

    func testSearchPortionBasketSaveAndUndo() {
        let app = launch(screen: "FoodSearch", longToasts: true)
        let field = app.textFields["native-food-query"]
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        let oftenHeader = app.buttons["native-log-section-often"]
        XCTAssertTrue(oftenHeader.waitForExistence(timeout: 15))
        oftenHeader.tap()
        XCTAssertTrue(firstRow(app).waitForExistence(timeout: 5))
        field.tap()
        field.typeText("banana")
        let banana = app.buttons["native-food-row-fdc:2709224"]
        XCTAssertTrue(banana.waitForExistence(timeout: 5))
        banana.tap()

        let quantity = app.textFields["native-food-quantity"]
        XCTAssertTrue(quantity.waitForExistence(timeout: 5))
        replaceNumber(in: quantity, with: "200")
        XCTAssertEqual(quantity.value as? String, "200")
        let summary = element(app, "native-food-portion-summary").label
        XCTAssertTrue(summary.contains("194 kcal"), summary)
        app.buttons["native-food-add"].tap()

        let basket = app.buttons["native-food-basket"]
        XCTAssertTrue(basket.waitForExistence(timeout: 5))
        XCTAssertTrue(basket.label.contains("194 kcal"), basket.label)
        basket.tap()
        let timeButton = app.buttons["native-log-time"]
        XCTAssertTrue(timeButton.waitForExistence(timeout: 5))
        timeButton.tap()
        let preset30 = app.buttons["native-log-time-preset-30"]
        XCTAssertTrue(preset30.waitForExistence(timeout: 5))
        preset30.tap()
        let dismissPopover = app.otherElements["dismiss popup"]
        if dismissPopover.exists { dismissPopover.tap() }
        XCTAssertTrue(timeButton.waitForExistence(timeout: 5))
        XCTAssertTrue(timeButton.label.contains("30 min ago"), timeButton.label)
        app.buttons["native-food-basket-close"].tap()
        app.buttons["native-food-save"].tap()

        let undo = app.buttons["native-today-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'native-today-entry-' AND label CONTAINS 'Banana, raw'")).firstMatch
        let appeared = saved.exists
        undo.tap()
        XCTAssertTrue(appeared)
        XCTAssertTrue(saved.waitForNonExistence(timeout: 5))
    }

    func testEnteredBarcodeIsConfirmedAndLogged() {
        let app = launch(screen: "FoodSearch")
        let camera = app.buttons["native-food-camera"]
        XCTAssertTrue(camera.waitForExistence(timeout: 15))
        camera.tap()
        let barcodeMode = app.buttons["native-camera-mode-barcode"]
        XCTAssertTrue(barcodeMode.waitForExistence(timeout: 10))
        barcodeMode.tap()
        let typeNumber = app.buttons["native-barcode-type-number"]
        XCTAssertTrue(typeNumber.waitForExistence(timeout: 5))
        typeNumber.tap()

        let entry = app.textFields["native-barcode-entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        entry.typeText("501234567890012")
        XCTAssertEqual(entry.value as? String, "50123456789001")
        entry.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertEqual(entry.value as? String, "5012345678900")
        app.buttons["native-barcode-lookup"].tap()

        XCTAssertTrue(element(app, "native-off-confirm").waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Peanut butter, crunchy"].exists)
        XCTAssertTrue(element(app, "native-off-attribution").exists)
        app.buttons["2 servings"].tap()
        XCTAssertTrue(element(app, "native-off-portion").label.contains("376"))
        app.buttons["native-off-use"].tap()

        let basket = app.buttons["native-food-basket"]
        XCTAssertTrue(basket.waitForExistence(timeout: 5))
        XCTAssertTrue(basket.label.contains("376 kcal"), basket.label)
        app.buttons["native-food-save"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'native-today-entry-'")).firstMatch.waitForExistence(timeout: 10))
    }

    func testUnknownBarcodeOffersCustomFoodValidationAndSave() {
        let app = launch(screen: "BarcodeNotFound")
        XCTAssertTrue(element(app, "native-barcode-not-found").waitForExistence(timeout: 30))
        app.buttons["native-barcode-type-values"].tap()
        XCTAssertTrue(element(app, "native-custom-food-form").waitForExistence(timeout: 5))
        let save = app.navigationBars.buttons["native-custom-food-save"]
        XCTAssertFalse(save.isEnabled)

        app.buttons["Per 100 g"].tap()
        let name = app.textFields["native-custom-food-name"]
        name.tap()
        name.typeText("Rye crackers")
        for (key, value) in [("energy_kcal", "380"), ("protein_g", "10"), ("carbs_g", "70"), ("fat_g", "5")] {
            let field = app.textFields["native-custom-food-\(key)"]
            reveal(field, in: app)
            field.tap()
            field.typeText(value)
        }
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(app.buttons["native-food-add"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "native-food-portion-summary").label.contains("Rye crackers"))
    }

    func testDescribeEstimateOpensReviewDirectly() {
        let app = launch(screen: "DescribePartReview", extra: ["-manualEstimate", "-cloudPhotoAnalysis", "-plusActive"])
        let estimate = app.buttons["native-describe-estimate"].firstMatch
        XCTAssertTrue(estimate.waitForExistence(timeout: 25))
        XCTAssertTrue(estimate.label.contains("Cloud Scan"), estimate.label)
        if !estimate.isHittable { app.swipeUp() }
        estimate.tap()
        XCTAssertTrue(app.buttons["native-scan-save-button"].waitForExistence(timeout: 20))
    }

    func testLargestTextCanReachQuickAdd() {
        let app = launch(screen: "Dashboard", extra: Self.accessibility5Args)
        let log = app.buttons["native-today-add-button"]
        reveal(log, in: app, swipes: 3)
        log.tap()
        let quick = app.buttons["native-food-quick-add"]
        XCTAssertTrue(quick.waitForExistence(timeout: 15))
        reveal(quick, in: app, swipes: 3)
        quick.tap()
        XCTAssertTrue(app.textFields["native-manual-kcal"].waitForExistence(timeout: 5))
    }
}

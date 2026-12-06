import XCTest
import StoreKitTest

/// Photo/description analysis consent, review-before-save, and saved-meal editing.
final class ScanReviewUITests: BakerUITestCase {
    func testSettingsPurchaseUnlocksCloudScans() throws {
        let session = try SKTestSession(configurationFileNamed: "BakerPlus")
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        defer { session.clearTransactions() }
        let app = launch(screen: "Settings", extra: ["-testStoreKit"])
        let row = app.buttons["native-settings-plus-row"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        reveal(row, in: app)
        row.tap()
        app.buttons["baker-plus-yearly"].tap()
        let subscribe = app.buttons["baker-plus-subscribe"]
        let loaded = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: subscribe)
        wait(for: [loaded], timeout: 15)
        subscribe.tap()
        XCTAssertTrue(app.buttons["Manage Subscription"].waitForExistence(timeout: 5))
    }

    func testPhotoReviewChangesFoodAndGramsThenSaves() {
        let app = launch(screen: "ScanResult")
        let first = element(app, "native-scan-item-0")
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        XCTAssertTrue(first.label.contains("Chicken, baked, broiled, or roasted"), first.label)

        first.tap()
        let alternative = app.buttons["native-scan-food-fdc:2706087"]
        XCTAssertTrue(alternative.waitForExistence(timeout: 5))
        alternative.tap()
        app.buttons["native-scan-match-done"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.label.contains("Chicken, chicken roll, roasted"), first.label)

        element(app, "native-scan-weigh-1").tap()
        let grams = app.textFields["native-scan-grams-field"]
        XCTAssertTrue(grams.waitForExistence(timeout: 5))
        replaceNumber(in: grams, with: "300")
        app.buttons["native-scan-item-done"].tap()
        let rice = element(app, "native-scan-weigh-1")
        let updated = expectation(for: NSPredicate(format: "label CONTAINS '300'"), evaluatedWith: rice)
        wait(for: [updated], timeout: 5)
        let total = element(app, "native-scan-total").label
        XCTAssertTrue(total.contains("783"), total)
        XCTAssertFalse(total.contains("721"), total)

        app.buttons["native-scan-save-button"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'native-today-entry-'")).firstMatch.waitForExistence(timeout: 10))
    }

    func testRemovingPhotoItemOffersUndo() {
        let app = launch(screen: "ScanResult")
        let first = element(app, "native-scan-item-0")
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        first.tap()
        let remove = app.buttons["native-scan-item-remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        let undo = app.buttons["native-undo-toast-button"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        undo.tap()
        let restored = expectation(for: NSPredicate(format: "label CONTAINS 'Chicken'"), evaluatedWith: first)
        wait(for: [restored], timeout: 5)
    }

    func testUnmatchedDescribedItemMustBeResolvedBeforeSaving() {
        let app = launch(screen: "DescribeReview")
        let unmatched = element(app, "native-scan-item-2")
        XCTAssertTrue(unmatched.waitForExistence(timeout: 30))
        let save = app.buttons["native-scan-save-button"]
        XCTAssertTrue(save.label.contains("Choose 1 food"), save.label)
        save.tap()
        XCTAssertTrue(unmatched.exists, "unmatched item must block save")

        unmatched.tap()
        let remove = app.buttons["native-scan-item-remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        XCTAssertTrue(unmatched.waitForNonExistence(timeout: 5))
        XCTAssertTrue(save.label.hasPrefix("Add"), save.label)
        save.tap()
        XCTAssertTrue(element(app, "native-food-basket-sheet").waitForExistence(timeout: 10))
    }

    func testSavedMealStagedEditCancelAndTimeMove() {
        let app = launch(screen: "FoodMealDetail")
        XCTAssertTrue(element(app, "native-entry-detail-item-mock-2-1").waitForExistence(timeout: 15))
        app.buttons["native-entry-detail-edit-button"].tap()
        XCTAssertTrue(app.navigationBars["Edit meal"].waitForExistence(timeout: 5))
        app.buttons["native-entry-edit-cancel"].tap()
        XCTAssertTrue(app.navigationBars["Edit meal"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(element(app, "native-entry-detail-item-mock-2-2").exists)

        let move = app.buttons["native-entry-detail-time"]
        XCTAssertTrue(move.waitForExistence(timeout: 5))
        move.tap()
        let picker = app.datePickers["native-day-time"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.tap()
        let wheels = app.pickerWheels
        XCTAssertTrue(wheels.firstMatch.waitForExistence(timeout: 5))
        if wheels.count == 3 {
            wheels.element(boundBy: 0).adjust(toPickerWheelValue: "8")
            wheels.element(boundBy: 1).adjust(toPickerWheelValue: "05")
            wheels.element(boundBy: 2).adjust(toPickerWheelValue: "AM")
        } else {
            wheels.element(boundBy: 0).adjust(toPickerWheelValue: "08")
            wheels.element(boundBy: 1).adjust(toPickerWheelValue: "05")
        }
        app.navigationBars["Move meal"].staticTexts["Move meal"].tap()
        XCTAssertTrue(wheels.firstMatch.waitForNonExistence(timeout: 5))
        app.buttons["native-day-save"].tap()
        XCTAssertTrue(app.buttons["native-day-save"].waitForNonExistence(timeout: 5))
        let updatedTitle = app.navigationBars.staticTexts.matching(NSPredicate(format: "label CONTAINS '8:05'")).firstMatch
        XCTAssertTrue(updatedTitle.waitForExistence(timeout: 5))
        tapBack(app)
        let moved = app.buttons["native-today-entry-mock-2"]
        let other = app.buttons["native-today-entry-mock-1"]
        XCTAssertTrue(moved.waitForExistence(timeout: 5) && other.exists)
        XCTAssertLessThan(moved.frame.minY, other.frame.minY, "moved=\(moved.label) other=\(other.label)")
    }
}

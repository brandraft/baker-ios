import XCTest
import UIKit

/// Shared base for baker's end-to-end UI tests.
class BakerUITestCase: XCTestCase {
    static let accessibility5Args = [
        "-dynamicType", "accessibility5",
        "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
    ]

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func launch(
        screen: String,
        theme: String = "light",
        state: String = "populated",
        largeText: Bool = false,
        longToasts: Bool = false,
        extra: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var args = ["-devScreen", screen, "-state", state, "-theme", theme]
        if longToasts { args.append("-longToasts") }
        if largeText { args += ["-dynamicType", "accessibility3"] }
        args += extra
        app.launchArguments = args
        app.launch()
        return app
    }

    func launchLiveDiary(prefix: String = "ui") -> (app: XCUIApplication, folder: String) {
        let folder = "\(prefix)-\(UUID().uuidString.prefix(8))"
        let app = XCUIApplication()
        app.launchArguments = ["-diaryFolder", folder]
        app.launch()
        return (app, folder)
    }

    func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    func reveal(_ target: XCUIElement, in app: XCUIApplication, swipes: Int = 8) {
        for _ in 0..<swipes {
            if target.isHittable { return }
            app.swipeUp()
        }
        XCTAssertTrue(target.isHittable, target.description)
    }

    func tapBack(_ app: XCUIApplication) {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
    }

    func replaceNumber(in field: XCUIElement, with value: String) {
        let previous = field.value as? String ?? ""
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count) + value)
    }

    func quickAdd(_ name: String, calories: String, from add: XCUIElement, in app: XCUIApplication) {
        add.tap()
        let quick = app.buttons["native-food-quick-add"]
        reveal(quick, in: app)
        quick.tap()
        for (key, value) in [("protein", "10"), ("kcal", calories), ("carbs", "30"), ("fat", "8"), ("name", name)] {
            let input = app.textFields["native-manual-\(key)"]
            reveal(input, in: app)
            input.tap()
            input.typeText(value)
            if key == "protein" {
                XCTAssertTrue(app.navigationBars.buttons["native-manual-save"].isEnabled)
                XCTAssertEqual(app.textFields["native-manual-kcal"].placeholderValue, "40")
            }
        }
        let save = app.navigationBars.buttons["native-manual-save"]
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(add.waitForExistence(timeout: 10))
    }
}

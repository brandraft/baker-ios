import XCTest
import BakerNutrition
@testable import BakerCore

final class BakerDecimalParserTests: XCTestCase {
    func testDecimalsAndGrouping() {
        let cases: [(String, Double)] = [
            (" 17.5\n", 17.5), ("17,5", 17.5), ("0,25", 0.25), ("0,075", 0.075),
            ("1,250", 1250), ("1,250.5", 1250.5), ("1.250,5", 1250.5),
            ("1,234,567", 1234567), ("1.234.567", 1234567),
            ("1 250,5", 1250.5), ("1\u{00a0}250", 1250), (".5", 0.5), ("0", 0)
        ]
        for (text, value) in cases { XCTAssertEqual(BakerDecimalParser.parse(text), value, text) }
    }

    func testMalformedAndNegativeInput() {
        for text in ["", "   ", "abc", "17..5", "17,,5", "17,5,2", "--5", "-5", "-0,5",
                     "1,2.3", "12 5", "NaN", "inf", "2e3", ".", String(repeating: "9", count: 400)] {
            XCTAssertNil(BakerDecimalParser.parse(text), text)
        }
    }

    func testNutritionAndQuickAddUseSameDecimalRules() {
        XCTAssertEqual(OnboardingNumericInput.weightKg(from: "70,5"), 70.5)
        XCTAssertEqual(ManualNutritionInput.protein(from: "17,5"), 17.5)
        var entry = QuickAddEntry()
        entry.protein = "17,5"
        XCTAssertTrue(entry.canSave)
        XCTAssertEqual(entry.total, 70)
        entry.calories = "17..5"
        XCTAssertFalse(entry.canSave)
        XCTAssertNil(OnboardingNumericInput.integer(from: String(repeating: "9", count: 30)))
    }

    func testMalformedCustomFoodCannotCommitEarlierNumber() {
        var draft = CustomFoodDraft(name: "Oats", basis: .per100,
                                    values: [.energy: "150", .protein: "17,5", .carbs: "10", .fat: "2"])
        XCTAssertEqual(draft.ledgerFood()?.nutrients[.protein], 17.5)
        draft.values[.protein] = "17,,5"
        XCTAssertNil(draft.ledgerFood())
    }

    func testInvalidPortionRemainsInvalidAfterFocusLoss() throws {
        let food = try XCTUnwrap(try testFoodBank().food(id: "fdc:banana"))
        let scale = PortionScale(selection: .defaultSelection(of: food), startInGrams: true)
        var input = GramFieldInput("100")
        input.focus()
        input.edit("17,5")
        XCTAssertEqual(input.selection(on: scale, id: "line")?.grams, 17.5)
        for invalid in ["17,5,2", "", "999999"] {
            input.edit(invalid)
            XCTAssertNil(input.selection(on: scale, id: "line"))
            input.end(formatted: "100")
            XCTAssertEqual(input.text, invalid)
            XCTAssertNil(input.selection(on: scale, id: "line"))
        }
    }
}

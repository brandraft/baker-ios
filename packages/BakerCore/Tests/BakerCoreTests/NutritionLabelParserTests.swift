import Foundation
import XCTest
import BakerNutrition
@testable import BakerCore

/// Fixture OCR lines from US and EU/UK panels → values in the label's basis.
final class NutritionLabelParserTests: XCTestCase {
    private func assertValues(_ reading: NutritionLabelReading, _ expected: [NutrientKey: Double],
                              file: StaticString = #filePath, line: UInt = #line) {
        for (key, value) in expected {
            guard let read = reading.values[key] else {
                XCTFail("missing \(key.rawValue)", file: file, line: line)
                continue
            }
            XCTAssertEqual(read, value, accuracy: 1e-6, key.rawValue, file: file, line: line)
        }
        XCTAssertEqual(Set(reading.values.keys), Set(expected.keys), file: file, line: line)
    }

    func testUSNutritionFactsPanel() {
        let reading = NutritionLabelParser.parse(FoodFactsDevFixtures.usLabelLines)
        XCTAssertEqual(reading.basis, .perServing)
        XCTAssertEqual(reading.servingGrams, 55)
        XCTAssertEqual(reading.servingText, "2/3 cup (55g)")
        XCTAssertFalse(reading.isLiquid)
        assertValues(reading, [
            .energy: 230, .fat: 8, .saturatedFat: 1, .transFat: 0, .cholesterol: 0, .sodium: 160,
            .carbs: 37, .fiber: 4, .sugars: 12, .addedSugars: 10, .protein: 3,
            .vitaminD: 2, .calcium: 260, .iron: 8, .potassium: 240,
        ])
    }

    func testUSPanelWithValuesOnTheirOwnLinesAndADrink() {
        let reading = NutritionLabelParser.parse([
            "Nutrition Facts",
            "Serving Size",
            "1 cup (240mL)",
            "Calories",
            "110",
            "Total Fat 0g 0%",
            "Sodium 10mg",
            "Total Carbohydrate 26g",
            "Total Sugars 22g",
            "Incl. 0g Added Sugars",
            "Protein",
            "2g",
            "Vitamin D 0mcg 0% • Calcium 20mg 2% • Iron 0.2mg 2% • Potassium 450mg 10%",
        ])
        XCTAssertEqual(reading.basis, .perServing)
        XCTAssertEqual(reading.servingGrams, 240)
        XCTAssertTrue(reading.isLiquid)
        assertValues(reading, [
            .energy: 110, .fat: 0, .sodium: 10, .carbs: 26, .sugars: 22, .addedSugars: 0, .protein: 2,
            .vitaminD: 0, .calcium: 20, .iron: 0.2, .potassium: 450,
        ])
    }

    func testEUTablePer100gWithServingColumn() {
        let reading = NutritionLabelParser.parse([
            "NUTRITION",
            "Typical values  Per 100g  Per 30g serving",
            "Energy  1680kJ/400kcal  504kJ/120kcal",
            "Fat  15,2g  4.6g",
            "of which saturates  5.2g  1.6g",
            "Carbohydrate  57g  17g",
            "of which sugars  22g  6.6g",
            "Fibre  6.0g  1.8g",
            "Protein  8.0g  2.4g",
            "Salt  0.50g  0.15g",
        ])
        XCTAssertEqual(reading.basis, .per100)
        XCTAssertEqual(reading.servingGrams, 30)
        assertValues(reading, [
            .energy: 400, .fat: 15.2, .saturatedFat: 5.2, .carbs: 57, .sugars: 22, .fiber: 6, .protein: 8, .sodium: 200,
        ])
    }

    func testEUTableWithServingFirstKilojoulesOnlyAndMillilitres() {
        let reading = NutritionLabelParser.parse([
            "Nutrition information",
            "Per glass (250ml)  Per 100ml",
            "Energy  450 kJ  180 kJ",
            "Fat  O g  O g",
            "Carbohydrate  26 g  10.4 g",
            "of which sugars  26 g  10.4 g",
            "Protein  0.5 g  0.2 g",
            "Sodium  0.05 g  0.02 g",
        ])
        XCTAssertEqual(reading.basis, .per100)
        XCTAssertTrue(reading.isLiquid)
        XCTAssertEqual(reading.servingGrams, 250)
        assertValues(reading, [
            .energy: 180 / 4.184, .fat: 0, .carbs: 10.4, .sugars: 10.4, .protein: 0.2, .sodium: 20,
        ])
    }

    func testEnergyWithUnitsInTheLabelAndKcalOnTheNextLine() {
        let paired = NutritionLabelParser.parse(["per 100 g", "Energy (kJ/kcal) 1544/369", "Protein 10 g"])
        XCTAssertEqual(paired.values[.energy], 369)
        let split = NutritionLabelParser.parse(["per 100 g", "Energy 2252 kJ", "539 kcal", "Fat 30.9 g"])
        XCTAssertEqual(split.values[.energy], 539)
        XCTAssertEqual(split.values[.fat], 30.9)
    }

    func testCompactPanelAndWrappedLabels() {
        let reading = NutritionLabelParser.parse([
            "Serving size 1 bar (40g)",
            "Calories 180 Total Fat 8g 10% Total Carbohydrate 22g 8% Protein 5g",
            "Dietary", "Fiber 3g", "Total Sugars 9g Includes 4g Added Sugars 8%",
            "Sodium 80mg • Calcium 120mg • Iron 2mg",
        ])
        XCTAssertEqual(reading.servingGrams, 40)
        assertValues(reading, [.energy: 180, .fat: 8, .carbs: 22, .protein: 5,
                               .fiber: 3, .sugars: 9, .addedSugars: 4, .sodium: 80, .calcium: 120, .iron: 2])
    }

    func testDualUSColumnsChooseServingAndSkipMissingValues() {
        let reading = NutritionLabelParser.parse([
            "Serving size 1 cup (50g)", "Per container", "Per serving",
            "Calories 400 200", "Total Fat 16g 8g", "Carbohydrate 50g 25g",
            "Includes 12g 6g Added Sugars", "Protein 10g 5g", "Sodium 120mg",
        ])
        assertValues(reading, [.energy: 200, .fat: 8, .carbs: 25, .addedSugars: 6, .protein: 5])
    }

    func testStackedEUHeadingsAndCompactRows() {
        let reading = NutritionLabelParser.parse([
            "Per portion (30g)", "Per 100g",
            "Energy 504kJ/120kcal 1680kJ/400kcal Fat 4.5g 15g",
            "Carbohydrate 18g 60g Protein 3g 10g Salt 0.15g 0.5g",
        ])
        XCTAssertEqual(reading.basis, .per100)
        XCTAssertEqual(reading.servingGrams, 30)
        assertValues(reading, [.energy: 400, .fat: 15, .carbs: 60, .protein: 10, .sodium: 200])
    }

    func testCompactSeparatorsWithoutWhitespace() {
        let reading = NutritionLabelParser.parse([
            "Per 100g", "Energy 400kcal;Fat 15g|Carbohydrate 60g;Protein 10g",
        ])
        assertValues(reading, [.energy: 400, .fat: 15, .carbs: 60, .protein: 10])
    }

    func testNothingReadable() {
        let reading = NutritionLabelParser.parse(["INGREDIENTS: oats, honey", "Best before see lid"])
        XCTAssertTrue(reading.isEmpty)
    }

    func testOCRFragmentsRebuildTableRows() {
        // Vision boxes: origin bottom left; label and value columns arrive as separate fragments.
        let fragments = [
            OCRFragment(text: "8.0g", minX: 0.55, minY: 0.40, width: 0.1, height: 0.04),
            OCRFragment(text: "Protein", minX: 0.05, minY: 0.405, width: 0.2, height: 0.04),
            OCRFragment(text: "2.4g", minX: 0.78, minY: 0.398, width: 0.1, height: 0.04),
            OCRFragment(text: "Fat", minX: 0.05, minY: 0.60, width: 0.1, height: 0.04),
            OCRFragment(text: "15g", minX: 0.55, minY: 0.602, width: 0.1, height: 0.04),
        ]
        XCTAssertEqual(OCRRows.lines(from: fragments), ["Fat  15g", "Protein  8.0g  2.4g"])
    }
}

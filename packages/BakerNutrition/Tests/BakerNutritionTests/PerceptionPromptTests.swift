import Foundation
import XCTest
@testable import BakerNutrition

/// Pins the provider request to `Fixtures/scan-perception-prompt.json`. A prompt change is a
/// contract change: update the fixture and `PerceptionPrompt.schemaVersion` together.
final class PerceptionPromptTests: XCTestCase {
    private struct Fixture: Decodable {
        var schemaVersion: String
        var instructions: String
        var photoUserText: String
        var descriptionExample: [String: String]
        var schema: JSONValue

        enum CodingKeys: String, CodingKey {
            case instructions, schema
            case schemaVersion = "schema_version"
            case photoUserText = "photo_user_text"
            case descriptionExample = "description_example"
        }
    }

    private let fixture: Fixture = {
        let url = Bundle.module.url(forResource: "scan-perception-prompt", withExtension: "json", subdirectory: "Fixtures")!
        return try! JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }()

    func testPromptMatchesTheFixture() {
        XCTAssertEqual(PerceptionPrompt.schemaVersion, fixture.schemaVersion)
        XCTAssertEqual(PerceptionPrompt.instructions, fixture.instructions)
        XCTAssertEqual(PerceptionPrompt.photoUserText, fixture.photoUserText)
        XCTAssertEqual(PerceptionPrompt.descriptionUserText(fixture.descriptionExample["input"]!), fixture.descriptionExample["user_text"])
    }

    func testSchemaMatchesTheFixture() {
        XCTAssertEqual(PerceptionPrompt.schema(), fixture.schema["schema"])
        XCTAssertEqual(fixture.schema["name"], .string(PerceptionPrompt.schemaName))
        XCTAssertEqual(fixture.schema["strict"], .bool(true))
    }

    func testSchemaRoundTripsThroughJSON() throws {
        let schema = PerceptionPrompt.schema()
        XCTAssertEqual(try JSONValue(data: JSONEncoder().encode(schema)), schema)
    }

    func testPhotoUserTextAppendsValidSceneScale() {
        let scale = SceneScale(distanceCm: 32, frameWidthCm: 24.5, frameHeightCm: 18.4)
        let text = PerceptionPrompt.photoUserText(scale: scale)
        XCTAssertTrue(text.hasPrefix(PerceptionPrompt.photoUserText))
        XCTAssertTrue(text.contains("24.5 cm × 18.4 cm"))
        XCTAssertTrue(text.contains("32 cm away"))

        let invalid = SceneScale(distanceCm: 2, frameWidthCm: 24, frameHeightCm: 18)
        XCTAssertFalse(invalid.isValid)
        XCTAssertEqual(PerceptionPrompt.photoUserText(scale: invalid), PerceptionPrompt.photoUserText)
        XCTAssertEqual(PerceptionPrompt.photoUserText(scale: nil), PerceptionPrompt.photoUserText)
    }

    func testPromptCarriesNoFoodList() {
        XCTAssertFalse(PerceptionPrompt.instructions.contains("seed:"))
        XCTAssertFalse(PerceptionPrompt.instructions.contains("dish_slug"))
    }
}

final class PerceptionTests: XCTestCase {
    private func json(_ text: String) throws -> JSONValue { try JSONValue(data: Data(text.utf8)) }

    func testItemsWithDirectNutritionParseFromEnvelopeOrBare() throws {
        let bare = #"{"plate_scale":"25cm dinner plate","dish":"rice with oil","total_grams_anchor":190,"total_kcal_anchor":320,"items":[{"description":"  white rice,   cooked ","grams":180,"household":"1 cup","kcal":234,"protein_g":4.9,"carb_g":50.4,"fat_g":0.5,"alcohol_g":0,"confidence":0.8},{"description":"olive oil","grams":10,"household":null,"kcal":88,"protein_g":0,"carb_g":0,"fat_g":10,"alcohol_g":0,"confidence":0.4}]}"#
        let expected = PerceptionOutcome.items([
            PerceivedItem(description: "white rice, cooked", grams: 180, household: "1 cup", confidence: 0.8,
                          nutrition: NutritionValues(calories: 234, protein: 4.9, carbs: 50.4, fat: 0.5)),
            PerceivedItem(description: "olive oil", grams: 10, household: nil, confidence: 0.4,
                          nutrition: NutritionValues(calories: 88, protein: 0, carbs: 0, fat: 10)),
        ], dish: "rice with oil")
        XCTAssertEqual(try Perception.outcome(json: json(bare)), expected)
        XCTAssertEqual(try Perception.outcome(json: json(#"{"result":\#(bare)}"#)), expected)
        XCTAssertEqual(try Perception.outcome(data: Data(bare.utf8)), expected)
    }

    func testPreservesAlcoholCaloriesForWineBeerAndSpirits() throws {
        let raw = #"{"items":[{"description":"red wine","grams":150,"household":"1 glass","kcal":125,"protein_g":0.1,"carb_g":3.8,"fat_g":0,"alcohol_g":15.6,"confidence":0.9},{"description":"vodka","grams":45,"household":"1.5 oz","kcal":98,"protein_g":0,"carb_g":0,"fat_g":0,"alcohol_g":14,"confidence":0.9}]}"#
        guard case let .items(items, _) = try Perception.outcome(json: json(raw)) else {
            return XCTFail("Expected items")
        }
        XCTAssertEqual(items[0].nutrition?.calories, 125)
        XCTAssertEqual(items[0].alcoholGrams, 15.6)
        XCTAssertEqual(items[1].nutrition?.calories, 98)
        XCTAssertEqual(items[1].alcoholGrams, 14)
    }

    func testNotFood() throws {
        XCTAssertEqual(try Perception.outcome(json: json(#"{"result":{"error":"NOT_FOOD"}}"#)), .notFood)
        XCTAssertEqual(try Perception.outcome(json: json(#"{"error":"NOT_FOOD"}"#)), .notFood)
        XCTAssertThrowsError(try Perception.outcome(json: json(#"{"error":"OTHER"}"#)))
    }

    func testConfidenceHouseholdAndAlcoholAreOptional() throws {
        let raw = #"{"items":[{"description":"apple","grams":150,"kcal":78,"protein_g":0.4,"carb_g":20.7,"fat_g":0.3}]}"#
        XCTAssertEqual(
            try Perception.outcome(json: json(raw)),
            .items([PerceivedItem(description: "apple", grams: 150, nutrition: NutritionValues(calories: 78, protein: 0.4, carbs: 20.7, fat: 0.3))])
        )
    }

    func testPhysicsGuardClampsMacroMassTinyGramsAndEnergyDensity() throws {
        // Macro mass (20 + 20 + 20 = 60g) exceeds grams (30g) -> scaled to half; kcal=900 reconciled to 170.
        let raw = #"{"items":[{"description":"mystery snack","grams":30,"kcal":900,"protein_g":20,"carb_g":20,"fat_g":20},{"description":"tiny spice","grams":0.04,"kcal":30,"protein_g":0,"carb_g":0.02,"fat_g":0}]}"#
        guard case let .items(items, _) = try Perception.outcome(json: json(raw)) else {
            return XCTFail("Expected items")
        }
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].nutrition, NutritionValues(calories: 170, protein: 10, carbs: 10, fat: 10))
        XCTAssertEqual(items[1].grams, 0.1, "sub-0.05g items clamp to 0.1g instead of rounding to 0")
        XCTAssertLessThanOrEqual(items[1].nutrition?.calories ?? 99, 0.9, "kcal never exceeds 9 kcal/g")
    }

    func testDeduplicatesIdenticalItemsKeepingHeavierEstimate() throws {
        let raw = #"{"items":[{"description":"grilled chicken thigh","grams":40,"kcal":80,"protein_g":10,"carb_g":0,"fat_g":4,"confidence":0.6},{"description":"chicken thigh, grilled","grams":140,"kcal":260,"protein_g":34,"carb_g":0,"fat_g":13,"confidence":0.8},{"description":"cooked penne pasta","grams":180,"kcal":280,"protein_g":10,"carb_g":55,"fat_g":2,"confidence":0.85}]}"#
        guard case let .items(items, _) = try Perception.outcome(json: json(raw)) else {
            return XCTFail("Expected items")
        }
        XCTAssertEqual(items.map(\.description), ["chicken thigh, grilled", "cooked penne pasta"])
        XCTAssertEqual(items[0].grams, 140)
    }

    func testRejectsInvalidShapes() throws {
        let cases: [(String, String)] = [
            (#"{"items":[]}"#, "perception.items must hold 1 to 20 items"),
            (#"{"foo":1}"#, "perception.items is required"),
            (#"["a"]"#, "Provider response must be an object"),
            (#"{"items":[{"grams":10,"kcal":10,"protein_g":1,"carb_g":1,"fat_g":0}]}"#, "perception.items.0.description is required"),
            (#"{"items":[{"description":"   ","grams":10,"kcal":10,"protein_g":1,"carb_g":1,"fat_g":0}]}"#, "perception.items.0.description must be 1 to 120 characters"),
            (#"{"items":[{"description":"rice","grams":0,"kcal":10,"protein_g":1,"carb_g":1,"fat_g":0}]}"#, "perception.items.0.grams must be above 0 and at most 2000"),
            (#"{"items":[{"description":"rice","grams":2000.5,"kcal":10,"protein_g":1,"carb_g":1,"fat_g":0}]}"#, "perception.items.0.grams must be above 0 and at most 2000"),
            (#"{"items":[{"description":"rice","grams":100,"kcal":-1,"protein_g":2,"carb_g":20,"fat_g":0}]}"#, "perception.items.0.kcal must be between 0 and 10000"),
            (#"{"items":[{"description":"rice","grams":100,"kcal":130,"protein_g":-1,"carb_g":20,"fat_g":0}]}"#, "perception.items.0.protein_g must be between 0 and 2000"),
            (#"{"items":[{"description":"rice","grams":100,"kcal":130,"protein_g":2,"carb_g":20,"fat_g":0,"alcohol_g":-1}]}"#, "perception.items.0.alcohol_g must be between 0 and 2000"),
            (#"{"items":[{"description":"rice","grams":100,"kcal":130,"protein_g":2,"carb_g":20,"fat_g":0,"confidence":1.5}]}"#, "perception.items.0.confidence must be a number between 0 and 1"),
            (#"{"items":[{"description":"rice","grams":100,"kcal":130,"protein_g":2,"carb_g":20,"fat_g":0,"household":3}]}"#, "perception.items.0.household must be a string or null"),
        ]
        for (text, message) in cases {
            XCTAssertThrowsError(try Perception.outcome(json: json(text)), text) { error in
                XCTAssertEqual((error as? PerceptionRejection)?.message, message, text)
            }
        }
        let tooMany = "{\"items\":[" + Array(repeating: #"{"description":"rice","grams":1,"kcal":1,"protein_g":0,"carb_g":0.2,"fat_g":0}"#, count: 21).joined(separator: ",") + "]}"
        XCTAssertThrowsError(try Perception.outcome(json: json(tooMany)))
    }
}

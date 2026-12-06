import Foundation
import XCTest
@testable import BakerNutrition

/// Matching a model's database-style description against the bundled bank.
final class FoodMatchTests: XCTestCase {
    private static let bank = try! FoodBank.loadBundled()
    private var bank: FoodBank { Self.bank }

    func testModelDescriptionsFindTheFood() {
        let cases: [(String, String)] = [
            ("white rice, cooked", "fdc:2708403"),
            ("basmati rice, cooked", "fdc:2708402"),
            ("vegetable oil", "fdc:2710180"),
            ("onion, raw", "fdc:2709795"),
            ("olive oil", "fdc:2710186"),
            ("butter", "fdc:2710154"),
            ("white bread, toasted", "fdc:2707599"),
            ("orange juice", "fdc:2709186"),
            ("hummus", "fdc:2707402"),
            // Everyday foods win a tie with specialised ones (not "Chicken, chicken roll, roasted").
            ("chicken, roasted", "fdc:2705932"),
            ("egg, scrambled", "fdc:2707198"),
        ]
        for (description, id) in cases {
            XCTAssertEqual(bank.matches(for: description).first?.food.id, id, description)
        }
    }

    func testReturnsAlternativesBestFirst() {
        let matches = bank.matches(for: "chicken thigh, grilled", limit: 5)
        XCTAssertEqual(matches.count, 5)
        XCTAssertTrue(matches.allSatisfy { $0.food.name.lowercased().contains("chicken") }, "\(matches.map(\.food.name))")
        XCTAssertEqual(Set(matches.map(\.food.id)).count, 5, "no duplicates")
        XCTAssertEqual(FoodMatch.ranked(matches), matches)
    }

    func testRelaxesToTheLargestMatchingSubset() {
        // No bank food says basmati: the match drops that word, never "rice" or "cooked".
        let match = bank.matches(for: "basmati rice, cooked").first
        XCTAssertEqual(match?.matchedTerms, 2)
        XCTAssertEqual(match?.overlap, 2)
    }

    func testPreparationWordsCannotOutrankTheOnlyKnownFoodWord() throws {
        let match = try XCTUnwrap(bank.matches(for: "shrimp, whole cooked").first)
        XCTAssertTrue(match.food.name.lowercased().contains("shrimp"), match.food.name)
    }

    func testCookingMethodsCannotStandInForTheFood() throws {
        let nutrients = NutrientProfile([.energy: 100])
        let pear = Food(id: "pear", name: "Pear", category: "Fruit", source: "test",
                        nutrients: nutrients, portions: [])
        let methods = ["grilled", "baked", "fried", "boiled", "roasted", "steamed"]
        let potatoes = methods.map { method in
            Food(id: method, name: "Potato, whole, " + method, category: "Vegetables", source: "test",
                 nutrients: nutrients, portions: [])
        }
        let bank = try FoodBank(foods: [pear] + potatoes, dataVersion: "test")
        for method in methods {
            XCTAssertEqual(bank.matches(for: "pear, whole " + method).first?.food.id, pear.id, method)
        }
    }

    func testNoMatchIsEmpty() {
        XCTAssertTrue(bank.matches(for: "za'atar").isEmpty)
        XCTAssertTrue(bank.matches(for: "   ").isEmpty)
        XCTAssertTrue(bank.matches(for: "and with of").isEmpty)
    }

    func testDeterministic() {
        let first = bank.matches(for: "greek yogurt, plain")
        for _ in 0..<3 { XCTAssertEqual(bank.matches(for: "greek yogurt, plain"), first) }
    }

    func testHistoryPrefersFoodsTheUserLogs() throws {
        let alternative = try XCTUnwrap(bank.matches(for: "white rice, cooked")[safe: 2])
        let history = FoodSearchHistory([.init(foodId: alternative.food.id, count: 5, lastUsed: Date())])
        XCTAssertEqual(bank.matches(for: "white rice, cooked", history: history).first?.food.id, alternative.food.id)
    }

    func testWordsAndSubsets() {
        XCTAssertEqual(FoodMatching.words("2 Eggs, scrambled with butter and eggs"), ["eggs", "scrambled", "butter"])
        XCTAssertEqual(FoodMatching.words("a b c d e f g h").count, 6)
        XCTAssertEqual(FoodMatching.subsets(of: 3, size: 2), [[0, 1], [0, 2], [1, 2]])
        XCTAssertEqual(FoodMatching.subsets(of: 6, size: 3).count, 20)
        XCTAssertEqual(FoodMatching.subsets(of: 2, size: 3), [])
    }

    func testTwentyItemsMatchQuickly() {
        let descriptions = Array(repeating: ["basmati rice, cooked", "chicken thigh, grilled", "mixed green salad", "za'atar"], count: 5).flatMap { $0 }
        let start = Date()
        for description in descriptions { _ = bank.matches(for: description) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2, "matching a full meal must feel instant")
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

import XCTest
@testable import BakerNutrition

final class SpellingSearchTests: XCTestCase {
    private static let bank = try! FoodBank.loadBundled()
    func testOneEditFallbackAndExactWords() {
        XCTAssertEqual(Self.bank.search("ryce").first?.food.id, "fdc:2708403")
        XCTAssertEqual(Self.bank.search("bananna").first?.food.id, Self.bank.search("banana").first?.food.id)
        XCTAssertEqual(Self.bank.search("chikcen").first?.food.id, Self.bank.search("chicken").first?.food.id)
        XCTAssertTrue(Self.bank.search("xyzzy").isEmpty)
        XCTAssertTrue(Self.bank.search("rice xyzzy").isEmpty)
        XCTAssertTrue(Self.bank.search("zz").isEmpty, "Short queries must not expand into arbitrary foods")
        XCTAssertEqual(Self.bank.search("rice").first?.food.id, "fdc:2708403")
    }
}

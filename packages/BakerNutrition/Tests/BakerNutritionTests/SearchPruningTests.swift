import XCTest
@testable import BakerNutrition

/// The search keeps only the best `limit` hits while it scores, so a capped search must return
/// exactly the head of the uncapped one, in the same order, and the count must match.
final class SearchPruningTests: XCTestCase {
    private static let bank = try! FoodBank.loadBundled()

    func testCappedSearchIsTheHeadOfTheFullSearch() {
        for query in ["rice", "r", "chicken", "a", "milk choc"] {
            let all = Self.bank.search(query, limit: .max)
            XCTAssertEqual(Self.bank.matchCount(query), all.count, query)
            for limit in [1, 30] {
                XCTAssertEqual(
                    Self.bank.search(query, limit: limit).map(\.food.id),
                    all.prefix(limit).map(\.food.id),
                    "\(query), limit \(limit)"
                )
            }
        }
    }
}

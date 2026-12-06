import Foundation
import XCTest
@testable import BakerNutrition

final class ModelDescriptionCorpusTests: XCTestCase {
    private struct Corpus: Decodable {
        struct Row: Decodable {
            let text: String
            let accept: [String]
            let heldOut: Bool
        }
        struct Floors: Decodable { let top1, heldOutTop1: Double }
        let floors: Floors
        let rows: [Row]
    }

    func testModelDescriptionCorpus() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "model-descriptions", withExtension: "json", subdirectory: "Fixtures"))
        let corpus = try JSONDecoder().decode(Corpus.self, from: Data(contentsOf: url))
        let bank = try FoodBank.loadBundled()
        XCTAssertGreaterThanOrEqual(corpus.rows.count, 100)
        XCTAssertEqual(Set(corpus.rows.map(\.text)).count, corpus.rows.count)
        let heldOut = corpus.rows.filter(\.heldOut).count
        XCTAssertEqual(heldOut * 5, corpus.rows.count)
        var hits = 0, heldOutHits = 0
        for (index, row) in corpus.rows.enumerated() {
            XCTAssertFalse(row.accept.isEmpty)
            XCTAssertTrue(row.accept.allSatisfy { bank.food(id: $0) != nil })
            let food = bank.matches(for: row.text).first?.food
            if let food, row.accept.contains(food.id) {
                hits += 1
                if row.heldOut { heldOutHits += 1 }
            }
            if ProcessInfo.processInfo.environment["BAKER_CORPUS_DETAILS"] == "1" {
                print("MODEL\t\(index)\t\(food?.id ?? "-")")
            }
        }
        XCTAssertGreaterThanOrEqual(Double(hits) / Double(corpus.rows.count), corpus.floors.top1)
        XCTAssertGreaterThanOrEqual(Double(heldOutHits) / Double(heldOut), corpus.floors.heldOutTop1)
    }
}

import Foundation
import XCTest
import BakerLedger
@testable import BakerCore

final class MacroFactorReviewTests: XCTestCase {
    func testReopeningCSVPreviewsExactlyWhatEachOptionWillCommit() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let ledger = LocalLedger(directory: directory)
        let url = directory.appendingPathComponent("history.csv")
        let csv = """
        Date,Time,Food Name,Serving Size,Serving Qty,Serving Weight (g),Calories (kcal),Fat (g),Carbs (g),Protein (g)
        2032-02-14,08:00,Oats,g,100,1,150,3,22,5
        2032-02-15,08:00,Oats,g,100,1,150,3,22,5
        2032-02-15,12:00,Rye,slice,1,25,65,1,10,3
        """
        try Data(csv.utf8).write(to: url)
        let first = try await MacroFactorReview.read(url, ledger: ledger)
        let initial = await first.preview(includeOverlap: true, includeSingles: false)
        try await first.store.importMacroFactor(initial.plan)

        let retry = try await MacroFactorReview.read(url, ledger: ledger)
        let foodsOnly = await retry.preview(includeOverlap: true, includeSingles: true)
        XCTAssertEqual(foodsOnly.counts.mealsAdded, 0)
        XCTAssertEqual(foodsOnly.counts.foodsAdded, 1)
        XCTAssertTrue(foodsOnly.counts.hasAdditions)
        let foodResult = try await retry.store.importMacroFactor(foodsOnly.plan)
        XCTAssertEqual(foodResult, foodsOnly.counts)

        let full = try await MacroFactorReview.read(url, ledger: ledger)
        for overlap in [false, true] {
            for singles in [false, true] {
                let preview = await full.preview(includeOverlap: overlap, includeSingles: singles)
                XCTAssertFalse(preview.counts.hasAdditions)
                XCTAssertEqual(preview.counts.mealsAlreadyPresent, 3)
                XCTAssertEqual(preview.counts.foodsAlreadyPresent, singles ? 2 : 1)
                let result = try await full.store.importMacroFactor(preview.plan)
                XCTAssertEqual(result, preview.counts)
            }
        }
    }

    func testReviewRetainsParsedRowsAndLeavesStoreUntouchedUntilConfirmation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = LocalLedger(directory: directory)
        let store = try await ledger.open()
        let now = Date()
        try await store.save(.init(id: "local", day: "2032-02-15", createdAt: now, updatedAt: now,
                                   mealType: "snack", source: "manual", name: "Tea", totals: .zero,
                                   provenance: .init(calculator: .userEntered)))
        let url = directory.appendingPathComponent("chosen.csv")
        let csv = """
        Date,Time,Food Name,Serving Size,Serving Qty,Serving Weight (g),Calories (kcal),Fat (g),Carbs (g),Protein (g),Notes
        2032-02-14,08:00,Rye,piece,2,25,100,1,10,5,personal note
        2032-02-15,08:00,Rye,piece,1,25,50,0.5,5,2.5,
        2032-02-15,09:00,Rye,piece,1,25,50,0.5,5,2.5,
        """
        try Data(csv.utf8).write(to: url)
        let before = await store.snapshot()
        let review = try await MacroFactorReview.read(url, ledger: ledger)
        try FileManager.default.removeItem(at: url)
        let limited = await review.preview(includeOverlap: false, includeSingles: false)
        let expanded = await review.preview(includeOverlap: true, includeSingles: true)
        XCTAssertEqual(limited.plan.meals.count, 1)
        XCTAssertEqual(limited.plan.foods.count, 1)
        XCTAssertEqual(limited.plan.foods.map(\.id), expanded.plan.foods.map(\.id))
        XCTAssertEqual(expanded.plan.meals.count, 3)
        XCTAssertEqual(expanded.plan.foods.count, 1)
        XCTAssertEqual(expanded.examples.map(\.name), ["Rye"])
        XCTAssertEqual(expanded.examples.first?.servingQuantity, 1)
        XCTAssertEqual(expanded.examples.first?.servingWeightGrams, 25)
        XCTAssertEqual(review.parsed.unknownHeaders, ["Notes"])
        let after = await store.snapshot()
        XCTAssertEqual(after, before)
    }
}

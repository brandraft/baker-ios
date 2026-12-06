import Foundation
import XCTest
import BakerNutrition
import BakerLedger
@testable import BakerCore

final class TypedMealCorpusTests: XCTestCase {
    private struct Corpus: Decodable {
        struct Row: Decodable {
            struct Item: Decodable {
                struct Source: Decodable {
                    let food, portion: String
                    let grams, quantity: Double
                }
                let text: String
                let accept: [String]
                let grams: [Double]
                let vague: Bool
                let source: Source
            }
            let text: String
            let items: [Item]
            let heldOut: Bool
            let history: [String]?
        }
        struct Floors: Decodable {
            struct Split: Decodable {
                let top1, grams, recognized, vagueRecall, vagueSpecificity: Double
                let maxMedianKcalError, maxP90KcalError: Double
            }
            let all, heldOut: Split
        }
        let floors: Floors
        let rows: [Row]
    }

    private struct Counts {
        var total = 0, matches = 0, weights = 0, recognized = 0
        var vagueCount = 0, trueVague = 0, trueClear = 0
        var mealErrors: [Double] = []

        mutating func record(line: LocalMealLine?, item: Corpus.Row.Item) {
            total += 1
            if let selection = line?.selection {
                recognized += 1
                if item.accept.contains(selection.food.id) { matches += 1 }
                if (item.grams[0]...item.grams[1]).contains(selection.grams) { weights += 1 }
            }
            if item.vague {
                vagueCount += 1
                if line?.isVague == true { trueVague += 1 }
            } else if line?.isVague != true {
                trueClear += 1
            }
        }

        func check(_ floors: Corpus.Floors.Split) {
            XCTAssertGreaterThanOrEqual(Double(matches) / Double(total), floors.top1)
            XCTAssertGreaterThanOrEqual(Double(weights) / Double(total), floors.grams)
            XCTAssertGreaterThanOrEqual(Double(recognized) / Double(total), floors.recognized)
            if vagueCount > 0 { XCTAssertGreaterThanOrEqual(Double(trueVague) / Double(vagueCount), floors.vagueRecall) }
            XCTAssertGreaterThanOrEqual(Double(trueClear) / Double(total - vagueCount), floors.vagueSpecificity)
            let sorted = mealErrors.sorted()
            let median = (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
            XCTAssertLessThanOrEqual(median, floors.maxMedianKcalError)
            XCTAssertLessThanOrEqual(sorted[Int(ceil(Double(sorted.count) * 0.9)) - 1], floors.maxP90KcalError)
        }
    }

    func testTypedMealCorpus() throws {
        try evaluate("typed-meals", minimum: 200)
    }

    func testTypedMealHistoryCorpus() throws {
        try evaluate("typed-meal-history", minimum: 25)
    }

    private func evaluate(_ fixture: String, minimum: Int) throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: fixture, withExtension: "json", subdirectory: "Fixtures"))
        let corpus = try JSONDecoder().decode(Corpus.self, from: Data(contentsOf: url))
        let bank = try FoodBank.loadBundled()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let empty = FoodLibrary(bank: bank, now: now)
        XCTAssertGreaterThanOrEqual(corpus.rows.count, minimum)
        XCTAssertEqual(Set(corpus.rows.map(\.text)).count, corpus.rows.count)
        XCTAssertEqual(corpus.rows.filter(\.heldOut).count * 5, corpus.rows.count)
        var all = Counts(), heldOut = Counts()
        for (index, row) in corpus.rows.enumerated() {
            XCTAssertEqual(row.history != nil, fixture == "typed-meal-history", row.text)
            let library = try row.history.map { ids in
                let items = try ids.map { id in
                    FoodSelection.defaultSelection(of: try XCTUnwrap(bank.food(id: id))).ledgerItem(id: id)
                }
                let name = try XCTUnwrap(items.first, "Each history case needs a logged food").name
                let meals = [1, 2, 4, 6].map { days in
                    let time = now.addingTimeInterval(-Double(days) * 86_400)
                    return LedgerMeal(id: String(days), day: LedgerDay.string(for: time), createdAt: time, updatedAt: time,
                                      mealType: "breakfast", source: "manual", name: name,
                                      totals: LedgerMeal.totals(of: items), items: items, provenance: .init(calculator: .device))
                }
                let library = FoodLibrary(bank: bank, meals: meals, now: now, timeZone: .gmt)
                for id in ids { XCTAssertEqual(library.history[id]?.count, 4, row.text) }
                return library
            } ?? empty
            XCTAssertTrue(LocalMealReader.readsLikeMeal(row.text) || library.search(row.text, limit: 1).isEmpty,
                          "The food-entry field must route this sentence to the local reader: \(row.text)")
            let draft = LocalMealReader.read(row.text, library: library)
            var referenceKcal = 0.0
            var lines = draft.lines
            for item in row.items {
                let reference = try XCTUnwrap(library.bank.food(id: item.source.food), item.text)
                XCTAssertTrue(item.accept.contains(reference.id))
                XCTAssertTrue(item.accept.allSatisfy { library.bank.food(id: $0) != nil })
                XCTAssertTrue(reference.portions.contains(FoodPortion(label: item.source.portion, grams: item.source.grams)), item.text)
                let bounds = try XCTUnwrap(item.grams.count == 2 ? item.grams : nil)
                let midpoint = (bounds[0] + bounds[1]) / 2
                referenceKcal += (reference.per100g.calories * midpoint / 100).rounded()
                XCTAssertEqual(midpoint, item.source.grams * item.source.quantity, accuracy: 0.01, item.text)
                // Match original fragments one to one. A split dish or joined ingredients miss
                // their own expectations without shifting later items in the same meal.
                let line = lines.firstIndex { $0.text == item.text }.map { lines.remove(at: $0) }
                all.record(line: line, item: item)
                if row.heldOut { heldOut.record(line: line, item: item) }
            }
            let error = abs(draft.totals.calories - referenceKcal)
            all.mealErrors.append(error)
            if row.heldOut { heldOut.mealErrors.append(error) }
            if ProcessInfo.processInfo.environment["BAKER_CORPUS_DETAILS"] == "1" {
                let tag = row.history == nil ? "TYPED" : "HISTORY"
                print("\(tag)\t\(index)\t\(draft.totals.calories)\t" + draft.lines.map { line in
                    [line.text, line.selection?.food.id ?? "-", String(line.selection?.grams ?? 0), String(line.isVague)].joined(separator: "|")
                }.joined(separator: "\t"))
            }
        }
        all.check(corpus.floors.all)
        heldOut.check(corpus.floors.heldOut)
    }
}

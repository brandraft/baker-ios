import Foundation
import XCTest
import BakerNutrition
@testable import BakerLedger

final class MacroFactorImportTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!
    private let header = "Date,Time,Food Name,Serving Size,Serving Qty,Serving Weight (g),Calories (kcal),Fat (g),Carbs (g),Protein (g)"
    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures/MacroFactor")))
    }
    private struct Expected: Decodable {
        let meals: [String], foods: [String], daily: [String: [Double]]
    }

    private func parse(_ rows: [String]) throws -> MacroFactorParseResult {
        try MacroFactorFoodLog.parse(Data(([header] + rows).joined(separator: "\n").utf8))
    }

    func testReimportPreviewAndCommitAgreeForAllOptions() async throws {
        let store = try LedgerStore(directory: temporaryDirectory())
        let csv = try fixture("history.csv")
        let all = MacroFactorPlan(try MacroFactorFoodLog.parse(csv), document: .empty, includeSingleMealFoods: true)
        try await store.importMacroFactor(all)
        for deleted in 0...1 {
            if deleted == 1 { try await store.deleteMeal(id: XCTUnwrap(all.meals.first).id) }
            for overlap in [false, true] {
                for singles in [false, true] {
                    let document = await store.snapshot()
                    let plan = MacroFactorPlan(try MacroFactorFoodLog.parse(csv), document: document,
                                               includeLoggedDays: overlap, includeSingleMealFoods: singles)
                    let expected = plan.counts(in: document)
                    XCTAssertEqual(expected.mealsAdded, 0)
                    XCTAssertEqual([expected.itemsAdded, expected.itemlessMealsAdded, expected.missingTimeRows, expected.missingMacroRows], [0, 0, 0, 0])
                    XCTAssertNil(expected.latestAddedDay)
                    XCTAssertEqual(expected.foodsAdded, 0)
                    XCTAssertEqual(expected.foodsAlreadyPresent, singles ? 5 : 4)
                    XCTAssertEqual(expected.mealsDeleted, deleted)
                    XCTAssertEqual(expected.mealsAlreadyPresent, 99 - deleted)
                    let committed = try await store.importMacroFactor(plan)
                    XCTAssertEqual(committed, expected)
                }
            }
        }
        let empty = try LedgerStore(directory: temporaryDirectory())
        try await empty.removeMacroFactorHistory()
        XCTAssertFalse(FileManager.default.fileExists(atPath: empty.directory.appendingPathComponent("ledger.json").path))
    }

    func testCopiesOfImportedMealsSurviveRemove() async throws {
        let store = try LedgerStore(directory: temporaryDirectory())
        let plan = MacroFactorPlan(try MacroFactorFoodLog.parse(try fixture("history.csv")), document: .empty)
        try await store.importMacroFactor(plan)
        let source = try XCTUnwrap(plan.meals.first)
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2032-03-01T12:00:00Z"))
        let copies = try await store.copyDay(source.day, to: now, batchID: "copy", now: now, timeZone: utc)
        let single = try await store.logToday(mealID: source.id, newID: "today", now: now, timeZone: utc)
        try await store.removeMacroFactorHistory()
        let left = await store.snapshot().meals
        XCTAssertFalse(left.contains { $0.id.hasPrefix(MacroFactorPlan.mealPrefix) })
        XCTAssertEqual(Set(left.map(\.id)), Set((copies + [single]).map(\.id)))
        for copy in copies + [single] {
            XCTAssertEqual(left.first { $0.id == copy.id }?.totals, copy.totals)
            XCTAssertEqual(copy.provenance.calculator, .userEntered)
        }
    }

    func testPartialReimportDetailsDescribeOnlyNewMeals() async throws {
        let store = try LedgerStore(directory: temporaryDirectory())
        let older = ["2032-02-14,,Old,g,1,1,10,,2,1",
                     "2032-02-14,08:00,Old itemless,cup,1,,10,0,2,1"]
        try await store.importMacroFactor(MacroFactorPlan(try parse(older), document: .empty))
        let document = await store.snapshot()
        let newer = ["2032-02-15,08:00,Rye,g,1,1,10,,2,1",
                     "2032-02-15,08:00,Oats,g,1,1,10,0,,1",
                     "2032-02-15,,Tea,cup,1,,1,0,0,0"]
        let plan = MacroFactorPlan(try parse(older + newer), document: document)
        let counts = plan.counts(in: document)
        XCTAssertEqual(counts.mealsAlreadyPresent, 2)
        XCTAssertEqual(counts.mealsAdded, 2)
        XCTAssertEqual(counts.itemsAdded, 2)
        XCTAssertEqual(counts.itemlessMealsAdded, 1)
        XCTAssertEqual(counts.missingTimeRows, 1)
        XCTAssertEqual(counts.missingMacroRows, 2)
        XCTAssertEqual(counts.latestAddedDay, "2032-02-15")
        let result = try await store.importMacroFactor(plan)
        XCTAssertEqual(result, counts)
    }

    func testClockChangesTabsAndAMPMSpaces() throws {
        let parsed = try parse(["2032-03-14,02:30,Tea\tleaf,g,10,1,20,1,2,0",
                                "2032-11-07,1:30\u{202F}AM,\"Tea\tleaf\",g,10,1,20,1,2,0",
                                "2032-11-07,1:30\u{00A0}AM,Tea,g,10,1,20,1,2,0"])
        let plan = MacroFactorPlan(parsed, document: .empty, zone: try XCTUnwrap(TimeZone(identifier: "America/New_York")))
        XCTAssertTrue(plan.skipped.isEmpty)
        XCTAssertEqual(plan.meals.map(\.day), ["2032-03-14", "2032-11-07"])
        XCTAssertEqual(plan.meals.map { $0.items.count }, [1, 2])
        XCTAssertEqual(plan.meals[0].createdAt, date("2032-03-14T07:30:00.000Z"))
    }

    func testSlashDatesSurviveBlankAndShortRows() throws {
        let parsed = try parse(["3/4/2032,,Oats,g,1,1,20,0,0,0", ",,Tea,g,1,1,1,0,0,0", "", "3/5/2032,,Rice,g,1,1,1,0,0,0"])
        XCTAssertEqual(parsed.rows.map(\.day), ["2032-03-04", "2032-03-05"])
        XCTAssertEqual(parsed.errors.map(\.line), [3, 4])
    }

    func testFoodAnchorThresholdAndNameAreStableAcrossOverlap() throws {
        let parsed = try parse(["2032-01-01,08:00,Rye,piece,1,30,50,2,3,4",
                                "2032-01-02,08:00,Rye,piece,2,30,100,4,6,8",
                                "2032-01-03,08:00,Rye,piece,1,30,90,2,3,4"])
        let document = LedgerDocument(meals: [sampleMeal(day: "2032-01-01")])
        let limited = MacroFactorPlan(parsed, document: document, zone: utc)
        let full = MacroFactorPlan(parsed, document: document, zone: utc, includeLoggedDays: true)
        let excluded = MacroFactorPlan(parsed, document: LedgerDocument(meals: ["01", "02", "03"].map {
            sampleMeal(id: $0, day: "2032-01-" + $0)
        }), zone: utc, includeSingleMealFoods: true)
        XCTAssertTrue(excluded.meals.isEmpty)
        XCTAssertTrue(excluded.foods.isEmpty)
        XCTAssertEqual(full.foods.map(\.name), ["Rye"])
        XCTAssertEqual(limited.foods, full.foods)
        XCTAssertEqual(limited.meals.first?.items.first?.foodId, full.foods.first?.id)
        XCTAssertEqual(limited.meals.first?.items.first?.nutrientsPer100g?[.energy], 166.667)
        XCTAssertEqual(try XCTUnwrap(limited.meals.first?.items.first?.per100g.calories), 100.0 / 60 * 100, accuracy: 1e-12)
    }

    func testImportedItemRoundsReportedNutrientTotals() throws {
        let csv = header + ",Sodium (mg)\n2032-01-01,08:00,Rye,piece,1,250,75.12349,1,2,3,0.12351"
        let parsed = try MacroFactorFoodLog.parse(Data(csv.utf8))
        let plan = MacroFactorPlan(parsed, document: .empty, zone: utc)
        let item = try XCTUnwrap(plan.meals.first?.items.first)
        XCTAssertEqual(item.nutrients?[.energy], 75.123)
        XCTAssertEqual(item.nutrients?[.sodium], 0.124)
        XCTAssertEqual(item.totals.calories, 75.12349)
    }

    func testMissingCaloriesDoNotConsumeAnOrdinal() throws {
        let valid = ["2032-01-01,08:00,Tea,cup,1,,5,0,0,0", "2032-01-01,08:00,Rye,g,1,1,5,0,0,0"]
        let blank = "2032-01-01,08:00,Tea,cup,1,,,0,0,0"
        let first = MacroFactorPlan(try parse(valid), document: .empty, zone: utc, includeSingleMealFoods: true)
        let next = MacroFactorPlan(try parse([blank] + valid), document: .empty, zone: utc, includeSingleMealFoods: true)
        XCTAssertEqual(first.meals, next.meals)
        XCTAssertEqual(first.foods, next.foods)
    }

    func testGeneratedDiaryAgainstIndependentIDsAndDayTotals() throws {
        let parsed = try MacroFactorFoodLog.parse(fixture("history.csv"))
        let plan = MacroFactorPlan(parsed, document: .empty, zone: utc)
        let expected = try JSONDecoder().decode(Expected.self, from: fixture("history-expected.json"))
        XCTAssertTrue(plan.skipped.isEmpty)
        XCTAssertEqual(plan.meals.map(\.id), expected.meals)
        XCTAssertEqual(plan.foods.map(\.id).sorted(), expected.foods.sorted())
        XCTAssertEqual(plan.missingTimeRows, 1)
        XCTAssertEqual(plan.meals.filter { $0.items.isEmpty }.count, 2)
        XCTAssertEqual(plan.meals.filter { $0.items.count == 2 }.count, 1)
        XCTAssertEqual(plan.meals.first { $0.name == "Lime" }?.createdAt, date("2032-01-19T12:00:00.000Z"))
        XCTAssertEqual(plan.meals.first { $0.name == "Milk" }?.createdAt, date("2032-01-15T00:00:00.000Z"))
        let byDay = Dictionary(grouping: plan.meals, by: \.day)
        XCTAssertEqual(byDay.count, expected.daily.count)
        for (day, totals) in expected.daily {
            let meals = try XCTUnwrap(byDay[day])
            XCTAssertEqual(meals.reduce(0) { $0 + $1.totals.calories }, totals[0])
            for (index, key) in [\NutritionValues.fat, \.carbs, \.protein].enumerated() {
                XCTAssertEqual(meals.reduce(0) { $0 + $1.totals[keyPath: key] }, totals[index + 1], accuracy: 0.05 * Double(meals.count))
            }
        }
        let old = try XCTUnwrap(plan.foods.first { $0.name == "Oats (to Jan 2032)" })
        XCTAssertEqual(old.nutrients[.energy], 130)
        XCTAssertEqual(old.portions, [])
        XCTAssertEqual(plan.meals.first?.items.first?.foodId, old.id)
        XCTAssertEqual(plan.meals.first?.items.first?.servingQuantity, 0.03)
        XCTAssertEqual(plan.meals.first?.items.first?.servingLabel, "100 g")
        XCTAssertTrue(plan.meals.allSatisfy { $0.mealType == "snack" && $0.source == "manual" && $0.provenance.calculator == .imported })
        for meal in plan.meals {
            XCTAssertEqual(meal.items.map(\.id), meal.items.indices.map { "\(meal.id)-\($0)" })
        }
    }

    func testInvalidRowsPreviewAndSingleMealThreshold() throws {
        let csv = [header + ",Folate (mcg)",
                   "2032-01-01,11:00,Blank,g,1,1,,0,0,0,",
                   "2032-01-01,11:00,Negative,g,1,1,5,0,0,0,-1",
                   "2032-01-01,12:00,Zero,g,1,1,0,,0,0,",
                   "2032-01-01,13:00,Tiny,g,0." + String(repeating: "0", count: 307) + "1,1,5,0,0,0,",
                   "2032-01-01,14:00,Good,slice,2,25,75,1,10,4,",
                   "2032-01-01,14:00,Good,slice,2,25,75,1,10,4,",
        ].joined(separator: "\n")
        let parsed = try MacroFactorFoodLog.parse(Data(csv.utf8))
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let plan = MacroFactorPlan(parsed, document: .empty, zone: zone)
        XCTAssertEqual(plan.skipped.map(\.line), [2, 3, 5])
        XCTAssertEqual(plan.missingMacroRows, 1)
        XCTAssertEqual(plan.meals.map(\.totals.calories), [0, 150])
        XCTAssertEqual(plan.meals.first?.createdAt, date("2032-01-01T03:00:00.000Z"))
        XCTAssertEqual(plan.meals.first?.items.first?.totals.fat, 0)
        XCTAssertTrue(plan.foods.isEmpty)
        let single = MacroFactorPlan(parsed, document: .empty, zone: zone, includeSingleMealFoods: true)
        XCTAssertEqual(single.foods.map(\.name), ["Good"])
        XCTAssertEqual(single.foods.first?.nutrients[.energy], 150)
        XCTAssertEqual(single.foods.first?.portions, [.init(label: "1 slice", grams: 25)])
    }

    func testExcludedDaysCountInvalidRowsOnceAndOnlyIncludedErrorsAppearAsSkipped() throws {
        let tiny = "0." + String(repeating: "0", count: 307) + "1"
        let parsed = try parse([
            "2032-01-01,08:00,Marshmallow,g,\(tiny),1,5,0,0,0",
            "2032-01-01,,Milk,g,1,1,,0,0,0",
            "2032-01-01,invalid,Oats,g,1,1,5,0,0,0",
            "2032-01-02,12:00,Apple,g,1,1,5,0,0,0",
            ",,Tea,g,1,1,5,0,0,0",
            "2032-01-03,invalid,Rice,g,1,1,5,0,0,0"
        ])
        let document = LedgerDocument(meals: [sampleMeal(day: "2032-01-01"), sampleMeal(id: "local3", day: "2032-01-03")])
        let excluded = MacroFactorPlan(parsed, document: document, zone: utc)
        XCTAssertEqual(excluded.overlappingDays, ["2032-01-01", "2032-01-03"])
        XCTAssertEqual(parsed.rowCountsByDay["2032-01-01"], 3)
        XCTAssertEqual(parsed.rowCountsByDay["2032-01-03"], 1)
        XCTAssertEqual(excluded.skipped.map(\.line), [6])
        let included = MacroFactorPlan(parsed, document: document, zone: utc, includeLoggedDays: true)
        XCTAssertEqual(included.skipped.map(\.line), [2, 3, 4, 6, 7])
    }

    func testInvalidGroupAndNutritionNeverReachCommit() async throws {
        let csv = [header,
                   "2032-01-01,08:00,Ordinary,g,1,1,5,0,0,0",
                   "2032-01-01,08:00,Tiny,g,0." + String(repeating: "0", count: 307) + "1,1,5,0,0,0",
                   "2032-01-01,09:00,Invalid,cup,1,,abc,0,0,0",
                   "2032-01-01,09:00,Negative,cup,1,,-1,0,0,0",
                   "2032-01-01,09:00,Negative macro,cup,1,,50,0,0,-1",
                   "2032-01-01,09:00,Unweighed,cup,-1,30,25,0,0,0",
        ].joined(separator: "\n")
        let plan = MacroFactorPlan(try MacroFactorFoodLog.parse(Data(csv.utf8)), document: .empty, zone: utc)
        XCTAssertEqual(plan.skipped.map(\.line), [2, 3, 4, 5, 6])
        XCTAssertTrue(plan.skipped.allSatisfy { !$0.reason.isEmpty })
        XCTAssertEqual(plan.meals.map(\.name), ["Unweighed"])
        XCTAssertEqual(plan.meals.first?.items, [])
        let store = try LedgerStore(directory: temporaryDirectory())
        let counts = try await store.importMacroFactor(plan)
        XCTAssertEqual(counts.mealsAdded, 1)
    }

    func testScopedOrdinalsAndNoTransitiveClustering() throws {
        let lines = ["2032-01-01,,Earlier,g,1,1,5,0,0,0",
                     "2032-01-02,08:00,Oats,g,100,1,100,0,0,0",
                     "2032-01-02,08:00,Unweighed,cup,1,,50,0,0,0",
                     "2032-01-02,08:00,Oats,g,50,1,50.5,0,0,0",
                     "2032-01-02,,Oats,g,25,1,25.75,0,0,0"]
        func plan(_ parts: [String]) throws -> MacroFactorPlan {
            MacroFactorPlan(try MacroFactorFoodLog.parse(Data(([header] + parts).joined(separator: "\n").utf8)),
                            document: .empty, zone: utc, includeSingleMealFoods: true)
        }
        let full = try plan(lines)
        let partial = try plan(Array(lines.dropFirst()))
        XCTAssertEqual(Array(full.meals.dropFirst()), partial.meals)
        XCTAssertEqual(partial.foods.count, 2)
        XCTAssertEqual(partial.meals[0].items[0].foodId, partial.meals[0].items[1].foodId)
        XCTAssertNotEqual(partial.meals[0].items[0].foodId, partial.meals.last?.items.first?.foodId)
    }

    func testBulkRetryEditsRemovalAndTombstones() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try LedgerStore(directory: directory)
        let user = sampleMeal(day: "2035-01-01")
        try await store.save(user)
        try await store.save(sampleMeal(id: "deleted-user"))
        try await store.deleteMeal(id: "deleted-user")
        var custom = LedgerFood(id: "custom:" + UUID().uuidString, name: "Personal", source: .user,
                                nutrients: .init(), createdAt: user.createdAt, updatedAt: user.updatedAt)
        try await store.upsertCustomFood(custom)
        custom.id = "custom:" + UUID().uuidString
        try await store.upsertCustomFood(custom)
        try await store.deleteCustomFood(id: custom.id)
        let baseline = await store.snapshot()
        let plan = MacroFactorPlan(try MacroFactorFoodLog.parse(fixture("history.csv")), document: baseline, zone: utc)
        let first = try await store.importMacroFactor(plan)
        var food = plan.foods[0]
        food.name = "Edited"
        try await store.upsertCustomFood(food)
        var meal = plan.meals[0]
        meal.name = "Edited"
        try await store.save(meal)
        let retry = try await store.importMacroFactor(plan)
        XCTAssertEqual(retry.mealsAdded + retry.foodsAdded, 0)
        XCTAssertEqual(retry.mealsAlreadyPresent, first.mealsAdded)
        XCTAssertEqual(retry.foodsAlreadyPresent, first.foodsAdded)
        let edited = await store.snapshot()
        XCTAssertEqual(edited.customFoods.first(where: { $0.id == food.id })?.name, "Edited")
        XCTAssertEqual(edited.meals.first(where: { $0.id == meal.id })?.name, "Edited")
        try await store.deleteMeal(id: meal.id)
        try await store.deleteCustomFood(id: food.id)
        let deleted = try await store.importMacroFactor(plan)
        XCTAssertEqual(deleted.mealsDeleted, 1)
        XCTAssertEqual(deleted.foodsDeleted, 1)
        try await store.removeMacroFactorHistory()
        let empty = await store.snapshot()
        XCTAssertEqual(empty, baseline)
        let again = try await store.importMacroFactor(plan)
        XCTAssertEqual(again, first)
    }

    func testNewerReplacementAfterCachedWriteSurvivesSave() async throws {
        let directory = try temporaryDirectory()
        let store = try LedgerStore(directory: directory)
        try await store.save(sampleMeal())
        let url = directory.appendingPathComponent("ledger.json")
        // Round the initial mtime to a second so Foundation can restore it exactly.
        let mtime = Date(timeIntervalSince1970: 1_900_000_000)
        try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: url.path)
        let reopened = try LedgerStore(directory: directory)
        let before = try XCTUnwrap(LedgerFileStamp.at(url))
        let previous = try Data(contentsOf: url)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let newer = Data(String(decoding: previous, as: UTF8.self)
            .replacingOccurrences(of: #""schemaVersion":9"#, with: #""schemaVersion":99"#)
            .replacingOccurrences(of: "Chicken machboos", with: "Chicken machboo").utf8)
        XCTAssertEqual(previous.count, newer.count)
        try newer.write(to: url, options: .atomic)
        let modified = try XCTUnwrap(attributes[.modificationDate])
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        let after = try XCTUnwrap(LedgerFileStamp.at(url))
        XCTAssertEqual(before.size, after.size)
        XCTAssertEqual(before.modified, after.modified)
        XCTAssertNotEqual(before.inode, after.inode)
        do {
            try await reopened.save(sampleMeal(id: "next"))
            XCTFail("Overwrote the newer diary")
        } catch let error as LedgerError {
            XCTAssertEqual(error, .newerSchema(found: 99, supported: 9))
        }
        XCTAssertEqual(try Data(contentsOf: url), newer)
    }

    func testOverlapIsCheckedAtPreviewAndCommit() async throws {
        let store = try LedgerStore(directory: temporaryDirectory())
        let parsed = try MacroFactorFoodLog.parse(fixture("food-log.csv"))
        let stale = MacroFactorPlan(parsed, document: .empty, zone: utc)
        try await store.save(sampleMeal(day: "2032-04-15"))
        let document = await store.snapshot()
        let filtered = MacroFactorPlan(parsed, document: document, zone: utc)
        XCTAssertEqual(filtered.overlappingDays, ["2032-04-15"])
        XCTAssertEqual(filtered.meals.map(\.day), ["2032-04-16"])
        let result = try await store.importMacroFactor(stale)
        XCTAssertEqual(result.mealsAdded, 1)
        try await store.deleteMeal(id: "meal-1")
        let narrowed = try await store.importMacroFactor(filtered)
        XCTAssertEqual(narrowed.mealsAdded, 0)
        let included = MacroFactorPlan(parsed, document: document, zone: utc, includeLoggedDays: true)
        let more = try await store.importMacroFactor(included)
        XCTAssertEqual(more.mealsAdded, 2)
    }
}

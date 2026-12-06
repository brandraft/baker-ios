import XCTest
import BakerLedger
import BakerNutrition
@testable import BakerCore

final class ImportedProvenanceTests: XCTestCase {
    func testMealMappingUsesTheIDPrefixAcrossCalculators() throws {
        let now = Date()
        for imported in [true, false] {
            let id = imported ? MacroFactorPlan.mealPrefix + "meal" : "local-meal"
            for calculator: LedgerProvenance.Calculator in [.imported, .legacyServer, .device, .userEntered] {
                let meal = LedgerMeal(id: id, day: "2026-10-01", createdAt: now, updatedAt: now, mealType: "snack",
                                      source: "manual", name: "Porridge", totals: .zero, provenance: .init(calculator: calculator))
                let mapped = LocalLedgerMapping.meal(meal, photoURL: nil)
                XCTAssertEqual(mapped.isMacroFactorEntry, imported)
                XCTAssertEqual(mapped.source, .manual)
                XCTAssertEqual(mapped.mealType, .snack)
            }
        }
    }

    func testMacroFactorLabelSurvivesEditsAndInMemoryDetail() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = LocalLedger(directory: directory)
        let store = try await ledger.open()
        let csv = """
        Date,Time,Food Name,Serving Size,Serving Qty,Serving Weight (g),Calories (kcal),Fat (g),Carbs (g),Protein (g)
        2032-02-15,08:00,Oats,g,100,1,150,3,22,5
        """
        let parsed = try MacroFactorFoodLog.parse(Data(csv.utf8))
        let plan = MacroFactorPlan(parsed, document: .empty)
        try await store.importMacroFactor(plan)
        let original = try XCTUnwrap(plan.meals.first)
        let service = FoodBankMealService(ledger: ledger)
        let operations = service.savedMealOperations(mealID: original.id)
        let reweighed = try SavedMealEdit.reweighing(original, itemID: XCTUnwrap(original.items.first).id, grams: 120, portions: [], at: Date())
        let editedMeal = try await operations.commit(reweighed, original)
        XCTAssertEqual(editedMeal.items.first?.grams, 120)
        XCTAssertEqual(editedMeal.totals.calories, 180)
        var meal = LocalLedgerMapping.meal(editedMeal, photoURL: nil)
        XCTAssertTrue(meal.isMacroFactorEntry)
        meal.totals.calories += 10
        let saved = try await LocalLedgerMealService(ledger: ledger).updateMeal(meal)
        XCTAssertTrue(saved.isMacroFactorEntry)
        let current = await store.snapshot()
        XCTAssertEqual(current.meals.first?.provenance.calculator, .userEntered)
        XCTAssertTrue(MacroFactorPlan(parsed, document: current).overlappingDays.isEmpty)
        let fixture = SavedMealOperations.inMemory(saved, items: [], library: { FoodLibrary(bank: try testFoodBank()) })
        let loaded = try await fixture.load()
        XCTAssertTrue(LocalLedgerMapping.meal(loaded.meal, photoURL: nil).isMacroFactorEntry)
        let copy = try await service.repeatMeal(saved.id, id: UUID().uuidString, day: original.day, loggedAt: Date())
        XCTAssertFalse(copy.isMacroFactorEntry)
    }

    func testAgainClearsImportedProvenanceAndPreservesDeviceCalculation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = LocalLedger(directory: directory)
        let store = try await ledger.open()
        let loggedAt = Date(timeIntervalSince1970: 1_791_625_800)
        let editedAt = loggedAt.addingTimeInterval(15)
        let service = FoodBankMealService(ledger: ledger, now: { editedAt })
        for calculator: LedgerProvenance.Calculator in [.imported, .device] {
            let original = LedgerMeal(id: calculator.rawValue, day: "2026-10-10", createdAt: loggedAt, updatedAt: loggedAt,
                                      mealType: "snack", source: "manual", name: "Oats", totals: .zero,
                                      provenance: .init(calculator: calculator, legacyRevision: "original"))
            try await store.save(original)
            let copy = try await service.repeatMeal(original.id, id: "repeat-" + original.id, day: "2026-10-11", loggedAt: loggedAt)
            let entry = await store.meal(id: copy.id)
            XCTAssertFalse(copy.isMacroFactorEntry)
            XCTAssertEqual(entry?.provenance.calculator, calculator == .imported ? .userEntered : .device)
            XCTAssertNil(entry?.provenance.legacyRevision)
            XCTAssertEqual(entry?.createdAt, loggedAt)
            XCTAssertEqual(entry?.updatedAt, editedAt)
        }
    }

    func testImportedFoodKeepsItsSourceInTheLibraryEvenWithABarcode() {
        for source: LedgerFood.Source in [.imported, .user, .openFoodFacts, .labelScan] {
            let food = LedgerFood(id: "custom:porridge", name: "Porridge", barcode: "123", source: source,
                                  nutrients: .init(), createdAt: Date(), updatedAt: Date())
            XCTAssertEqual(food.isImported, source == .imported)
            XCTAssertEqual(FoodLibrary.food(food).isImported, food.isImported)
            if food.isImported { XCTAssertNil(MealItemSource.origin(of: food)) }
        }
    }
}

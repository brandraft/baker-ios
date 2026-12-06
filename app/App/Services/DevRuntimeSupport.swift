import Foundation
#if canImport(UIKit)
import UIKit
#endif
import BakerLedger
import BakerNutrition

/// Dev routes use a throwaway on-device diary.
enum DevRuntimeSupport {
    #if DEBUG
    @MainActor private static var failedDraftSave = false
    @TaskLocal private static var failingDraftSave = false

    @MainActor static func saveDraft(_ model: FoodLogModel) async -> Meal? {
        guard !failedDraftSave, NativeScannerFixture.isActive, CommandLine.arguments.contains("-failFirstDraftSave") else {
            return await model.saveDraft()
        }
        failedDraftSave = true
        return await $failingDraftSave.withValue(true) { await model.saveDraft() }
    }
    #endif

    static func temporaryLedger() -> LocalLedger {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("baker-dev-ledger-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return LocalLedger(directory: directory)
    }

    /// The bundled food bank over the throwaway diary, with a few meals logged first so
    /// Recent foods has rows in captures.
    static func foodService(ledger: LocalLedger) -> FoodBankMealService {
        let seeder = DevFoodHistorySeeder(ledger: ledger)
        return FoodBankMealService(ledger: ledger, bank: {
            #if DEBUG
            if failingDraftSave {
                try await Task.sleep(for: .seconds(3))
                throw CocoaError(.fileReadUnknown)
            }
            #endif
            let bank = try await FoodBank.shared()
            await seeder.seedOnce(bank: bank)
            return bank
        }, now: { SwiftUIDevFixtures.referenceDate })
    }

}

/// Writes `FoodSearchDevFixtures.recentMeals` into the dev diary once, an hour apart, newest last.
actor DevFoodHistorySeeder {
    private let ledger: LocalLedger
    private var seeded = false

    init(ledger: LocalLedger) { self.ledger = ledger }

    func seedOnce(bank: FoodBank) async {
        guard !seeded else { return }
        seeded = true
        guard let store = try? await ledger.open(), await store.snapshot().meals.isEmpty else { return }
        let library = FoodLibrary(bank: bank)
        let now = SwiftUIDevFixtures.referenceDate
        var recentMeals = FoodSearchDevFixtures.recentMeals
        if CommandLine.arguments.contains(FoodSearchStage.recipes.rawValue) ||
            CommandLine.arguments.contains(FoodSearchStage.recipeEditor.rawValue) {
            let ingredients = FoodSearchDevFixtures.basket.compactMap { line in
                library.search(line.query, limit: 1).first.map { FoodSelection.defaultSelection(of: $0.food) }
            }
            var draft = RecipeDraft(basket: ingredients)
            draft.name = "Chicken pilaf"
            draft.servings = "2"
            draft.cookedGrams = "300"
            if let recipe = draft.definition(at: now) { _ = try? await store.upsertRecipe(recipe) }
            guard CommandLine.arguments.contains("-mixedRecipeShelf"), let line = ingredients.first else { return }
            let custom = LedgerFood(id: "custom:" + UUID().uuidString, name: "House rice", source: .user,
                                    nutrients: line.food.nutrients, createdAt: now, updatedAt: now)
            _ = try? await store.upsertCustomFood(custom)
            recentMeals = [[("banana", nil, 1)]]
        }
        if CommandLine.arguments.contains("-largePersonalLibrary") {
            for n in 1...300 {
                let food = LedgerFood(id: "custom:pantry-\(n)", name: String(format: "Pantry loaf %03d", n),
                                      source: .user, nutrients: NutrientProfile([.energy: 230]),
                                      createdAt: now, updatedAt: now)
                _ = try? await store.upsertCustomFood(food)
            }
        }
        for (offset, meal) in recentMeals.enumerated() {
            let selections = meal.compactMap { line -> FoodSelection? in
                guard let food = library.search(line.query, limit: 1).first?.food else { return nil }
                let portion = line.portion.flatMap { label in food.portions.first { $0.label == label } }
                    ?? FoodSelection.defaultPortion(of: food)
                return FoodSelection(food: food, portion: portion, quantity: line.quantity)
            }
            let id = "dev-recent-\(offset)"
            let loggedAt = now.addingTimeInterval(Double(offset - FoodSearchDevFixtures.recentMeals.count) * 3_600)
            let items = selections.enumerated().map { $1.ledgerItem(id: "\(id)-\($0)") }
            _ = try? await store.save(LedgerMeal(
                id: id, day: LedgerDay.string(for: loggedAt), createdAt: loggedAt, updatedAt: loggedAt,
                mealType: MealType.snack.rawValue, source: MealSource.manual.rawValue,
                name: FoodBankMealService.mealName(for: selections), totals: LedgerMeal.totals(of: items), items: items,
                provenance: LedgerProvenance(calculator: .device)
            ))
        }
        #if DEBUG && canImport(UIKit)
        // FE-Log evidence: an Again tile with a photo strip and a two-line name.
        if CommandLine.arguments.contains("-photoAgainTile"),
           let data = UIImage(named: "fixture-chicken-rice")?.jpegData(compressionQuality: 0.8),
           let photo = try? await store.storePhoto(data, contentType: "image/jpeg"),
           let food = library.search("chicken breast", limit: 1).first?.food {
            let selection = FoodSelection.defaultSelection(of: food)
            let items = [selection.ledgerItem(id: "dev-recent-photo-0")]
            _ = try? await store.save(LedgerMeal(
                id: "dev-recent-photo", day: LedgerDay.string(for: now), createdAt: now, updatedAt: now,
                mealType: MealType.lunch.rawValue, source: MealSource.manual.rawValue,
                name: "Chicken, rice and roasted vegetables with garlic yoghurt", totals: LedgerMeal.totals(of: items), items: items,
                photo: photo, provenance: LedgerProvenance(calculator: .device)
            ))
        }
        #endif
    }
}

import Foundation
import XCTest
import BakerLedger
import BakerNutrition
@testable import BakerCore

/// The review of an analysed meal: matching, editing, gating and saving.
@MainActor
final class ScanReviewTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("baker-scan-review/\(UUID().uuidString)")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private let jpeg = Data([0xff, 0xd8, 0xff, 0xd9])

    private func analysis(_ items: [PerceivedItem], source: MealAnalysis.Source = .photo,
                          provider: PhotoAnalysisProvider = .cloud) -> MealAnalysis {
        MealAnalysis(id: "analysis-1", source: source, items: items, provider: provider, model: "gpt-test",
                     photo: source == .photo ? jpeg : nil, text: source == .description ? "rice and oil" : nil)
    }

    private let riceAndOil = [
        PerceivedItem(description: "rice, cooked", grams: 200, household: "1 cup", confidence: 0.9),
        PerceivedItem(description: "olive oil", grams: 10, household: nil, confidence: 0.5),
    ]

    private func model(_ analysis: MealAnalysis, ledger: LocalLedger? = nil) throws -> (ScanReviewModel, LocalLedger) {
        let bank = try testFoodBank()
        let ledger = ledger ?? LocalLedger(directory: directory)
        let service = FoodBankMealService(ledger: ledger, bank: { bank }, now: { Date(timeIntervalSince1970: 1_791_626_000) })
        return (ScanReviewModel(analysis: analysis, service: service, day: "2026-10-12",
                                loggedAt: Date(timeIntervalSince1970: 1_791_625_800), mealType: .lunch), ledger)
    }

    func testTypedGramsCommitOnlyValidInput() async throws {
        let (review, _) = try model(analysis(riceAndOil))
        await review.load()
        let id = try XCTUnwrap(review.items.first?.id)
        XCTAssertTrue(review.setGrams(GramFieldInput("17,5"), for: id))
        XCTAssertEqual(review.item(id: id)?.selection?.grams, 17.5)
        XCTAssertFalse(review.setGrams(GramFieldInput("17,,5"), for: id))
        XCTAssertEqual(review.item(id: id)?.selection?.grams, 17.5)
    }

    func testPrefilledRiceSearchShowsFirstFiveMatches() async throws {
        let service = FoodBankMealService(ledger: LocalLedger(directory: directory))
        let review = ScanReviewModel(analysis: analysis(riceAndOil), service: service, day: "2026-10-12",
                                     loggedAt: Date(), mealType: .lunch)
        await review.load()
        let all = review.search("rice").map(\.food.id)
        XCTAssertGreaterThan(all.count, 5)
        XCTAssertEqual(review.search("rice", isPrefill: true).map(\.food.id), Array(all.prefix(5)))
    }

    func testReviewConfidenceBarsAndVoiceOverText() {
        for (value, bars, name) in [(0.64, 1, "Rough guess"), (0.65, 2, "Fairly sure"), (0.85, 3, "Sure")] {
            let level = ScanConfidenceLevel(confidence: value)
            XCTAssertEqual(level.bars, bars)
            XCTAssertEqual(BakerLocalization().text(level.reviewKey), name)
        }
    }

    func testUnmatchedItemsBlockSave() async throws {
        let (review, _) = try model(analysis(riceAndOil + [PerceivedItem(description: "daqqus", grams: 40, household: nil, confidence: 0.45)]))
        await review.load()
        let open = review.items.filter { !$0.isMatched }
        XCTAssertEqual(open.count, 1)
        XCTAssertFalse(review.canSave)
        review.remove(id: open[0].id)
        XCTAssertTrue(review.canSave)
    }

    func testReviewedMealIsNamedAfterItsFirstTwoFoods() async throws {
        let (review, _) = try model(analysis(riceAndOil))
        await review.load()
        XCTAssertEqual(FoodBankMealService.mealName(forReviewed: review.items), "Rice, oil")
        XCTAssertEqual(FoodBankMealService.mealName(forReviewed: []), "Meal")
    }

    func testItemsKnowTheirAnalysisIndex() async throws {
        let (review, _) = try model(analysis(riceAndOil))
        await review.load()
        XCTAssertEqual(review.items.map(\.analysisIndex), [0, 1])
    }

    func testItemsMatchTheBankAtTheModelsGrams() async throws {
        let (review, _) = try model(analysis(riceAndOil))
        await review.load()
        XCTAssertEqual(review.loadState, .ready)
        XCTAssertEqual(review.items.map { $0.selection?.food.id }, ["fdc:rice", "fdc:oil"])
        XCTAssertEqual(review.items.map { $0.selection?.grams }, [200, 10])
        XCTAssertEqual(review.items.map(\.perceived), riceAndOil)
        // 130 kcal/100 g × 200 g + 884 × 10 g, rounded the way the diary rounds.
        XCTAssertEqual(review.totals, NutritionValues(calories: 348, protein: 4.8, carbs: 56.4, fat: 10.6))
        XCTAssertEqual(review.proposedTotals, review.totals)
        XCTAssertEqual(review.changedCount, 0)
        XCTAssertEqual(review.confidence ?? 0, 0.7, accuracy: 0.0001)
        XCTAssertTrue(review.canSave)
    }

    func testUnmatchedItemBlocksSaveUntilChosenOrRemoved() async throws {
        let items = riceAndOil + [PerceivedItem(description: "za'atar", grams: 2, household: "1 tsp", confidence: 0.4)]
        let (review, _) = try model(analysis(items))
        await review.load()
        let unmatched = try XCTUnwrap(review.items.last)
        XCTAssertNil(unmatched.selection)
        XCTAssertTrue(unmatched.candidates.isEmpty)
        XCTAssertEqual(review.unmatchedCount, 1)
        XCTAssertFalse(review.canSave)
        let saved = await review.save()
        XCTAssertNil(saved, "an item without a food never saves")

        // Picking a food uses the model's grams; removing the item also unblocks.
        let banana = try XCTUnwrap(review.search("banana").first?.food)
        review.choose(banana, for: unmatched.id)
        XCTAssertEqual(review.item(id: unmatched.id)?.selection?.grams, 2)
        XCTAssertTrue(review.canSave)
        let beforeRemoval = review.items
        review.remove(id: unmatched.id)
        XCTAssertEqual(review.items.count, 2)
        XCTAssertTrue(review.canSave)
        review.undoRemoval()
        XCTAssertEqual(review.items, beforeRemoval)
        XCTAssertFalse(review.canUndoRemoval)
    }

    func testEditsRecomputeFromPer100Grams() async throws {
        let (review, _) = try model(analysis(riceAndOil))
        await review.load()
        let rice = review.items[0].id, oil = review.items[1].id

        review.setGrams(150, for: rice)
        XCTAssertEqual(review.item(id: rice)?.selection?.totals.calories, 195)
        XCTAssertEqual(review.changedCount, 1)

        // Portion chips scale the model's grams for items the user did not set.
        review.setPortion(.half)
        XCTAssertEqual(review.item(id: rice)?.selection?.grams, 150, "a set amount stays")
        XCTAssertEqual(review.item(id: oil)?.selection?.grams, 5)
        review.setPortion(.scanned)
        XCTAssertEqual(review.item(id: oil)?.selection?.grams, 10)

        // Another food keeps the weight; a portion choice replaces food and amount.
        let banana = try XCTUnwrap(review.search("banana").first?.food)
        review.choose(banana, for: oil)
        XCTAssertEqual(review.item(id: oil)?.selection?.food.id, "fdc:banana")
        XCTAssertEqual(review.item(id: oil)?.selection?.grams, 10)
        let cup = FoodSelection(food: try XCTUnwrap(review.search("rice").first?.food), portion: FoodPortion(label: "1 cup", grams: 158), quantity: 1)
        review.replace(cup, for: rice)
        XCTAssertEqual(review.item(id: rice)?.selection?.grams, 158)
        XCTAssertEqual(review.item(id: rice)?.selection?.portion.label, "1 cup")
        XCTAssertEqual(review.item(id: rice)?.selection?.id, rice)

        // Invalid weights are ignored.
        review.setGrams(0, for: rice)
        review.setGrams(-3, for: rice)
        XCTAssertEqual(review.item(id: rice)?.selection?.grams, 158)

        review.add(.defaultSelection(of: banana))
        XCTAssertEqual(review.items.count, 3)
        XCTAssertNil(review.items.last?.perceived)
        XCTAssertEqual(review.changedCount, 3)
    }

    func testSaveKeepsModelColumnPhotoAndProvenance() async throws {
        let (review, ledger) = try model(analysis(riceAndOil, provider: .apple))
        await review.load()
        review.setGrams(250, for: review.items[0].id)
        let saved = await review.save()
        let meal = try XCTUnwrap(saved)
        XCTAssertEqual(meal.source, .ai)
        XCTAssertEqual(meal.totals.calories, 413)
        XCTAssertNotNil(meal.photoURL)

        let found = await (try ledger.open()).meal(id: meal.id)
        let stored = try XCTUnwrap(found)
        XCTAssertEqual(stored.id, "analysis-1", "the review ID makes a retried save idempotent")
        XCTAssertEqual(stored.items.map(\.perceived), riceAndOil, "what the model said stays beside the saved food")
        XCTAssertEqual(stored.items.map(\.grams), [250, 10])
        XCTAssertEqual(stored.items.map(\.gramsSource), ["user_review", "model_estimate"])
        XCTAssertEqual(stored.items.map(\.foodId), ["fdc:rice", "fdc:oil"])
        XCTAssertEqual(stored.items.map(\.confidence), [0.9, 0.5])
        XCTAssertNotNil(stored.items.first?.nutrientsPer100g)
        XCTAssertEqual(stored.confidence ?? 0, 0.7, accuracy: 0.0001)
        XCTAssertEqual(stored.provenance.calculator, .device)
        XCTAssertEqual(stored.provenance.perceptionModel, "apple/gpt-test")
        XCTAssertEqual(stored.provenance.catalogVersions, CatalogVersions(
            nutritionDataVersion: "foodbank-test-1", portionModelVersion: "model-grams-v1",
            promptSchemaVersion: PerceptionPrompt.schemaVersion))
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(meal.photoURL)), jpeg)
        XCTAssertEqual(stored.name, "Rice, oil", "named by the reviewed bank foods")

        // Saved, the review is locked.
        review.setGrams(10, for: review.items[0].id)
        XCTAssertEqual(review.items[0].selection?.grams, 250)
        let again = await review.save()
        XCTAssertNil(again)

        // Corrections later keep the model's estimate.
        let store = try await ledger.open()
        let reread = await store.meal(id: meal.id)
        let original = try XCTUnwrap(reread)
        let corrected = try await store.save(SavedMealEdit.reweighing(original, itemID: "\(meal.id)-0", grams: 100, portions: [], at: Date()),
                                             ifStoredIs: original)
        XCTAssertEqual(corrected.totals.calories, 218)
        XCTAssertEqual(SavedMealContents(meal: corrected).items.first?.perceived, riceAndOil[0])
    }

    func testDescriptionsSaveWithoutAPhoto() async throws {
        let (review, ledger) = try model(analysis(riceAndOil, source: .description))
        await review.load()
        let saved = await review.save()
        let meal = try XCTUnwrap(saved)
        XCTAssertNil(meal.photoURL)
        let found = await (try ledger.open()).meal(id: meal.id)
        let stored = try XCTUnwrap(found)
        XCTAssertNil(stored.photo)
        XCTAssertEqual(stored.source, "ai")
    }

    func testRetryAfterFailureResendsTheSamePayload() async throws {
        var attempts: [[ScanReviewItem]] = []
        let library = FoodLibrary(bank: try testFoodBank())
        let review = ScanReviewModel(analysis: analysis(riceAndOil), loadLibrary: { library }, saveMeal: { items, id in
            attempts.append(items)
            XCTAssertEqual(id, "analysis-1")
            if attempts.count == 1 { throw URLError(.timedOut) }
            return SwiftUIDevFixtures.meals[0]
        })
        await review.load()
        let first = await review.save()
        XCTAssertNil(first)
        XCTAssertEqual(review.saveState.errorKey, "meals.saveFailed")
        review.setGrams(500, for: review.items[0].id)
        XCTAssertEqual(review.items[0].selection?.grams, 200, "a possibly committed review stays as sent")
        let second = await review.save()
        XCTAssertNotNil(second)
        XCTAssertEqual(attempts.count, 2)
        XCTAssertEqual(attempts[0], attempts[1])
    }

    func testLibraryFailureShowsFailedState() async {
        let review = ScanReviewModel(analysis: analysis(riceAndOil), loadLibrary: { throw URLError(.cannotOpenFile) },
                                     saveMeal: { _, _ in SwiftUIDevFixtures.meals[0] })
        await review.load()
        XCTAssertEqual(review.loadState, .failed)
        XCTAssertFalse(review.canSave)
    }

    func testCustomFoodsAndHistoryJoinTheMatch() throws {
        let custom = LedgerFood(id: "custom:rice", name: "Mum's rice, cooked", source: .user,
                                nutrients: NutrientProfile([.energy: 150, .protein: 3, .carbs: 30, .fat: 2]),
                                createdAt: Date(), updatedAt: Date())
        let library = FoodLibrary(bank: try testFoodBank(), customFoods: [custom])
        let candidates = ScanReviewMatcher.items(for: [riceAndOil[0]], library: library)[0].candidates.map(\.id)
        XCTAssertEqual(Set(candidates), ["fdc:rice", "custom:rice"])
        XCTAssertLessThanOrEqual(candidates.count, ScanReviewMatcher.candidateLimit)
    }

    func testDirectNutritionPreselectsAIEstimateAndSavesCleanly() async throws {
        let perceived = [
            PerceivedItem(
                description: "cooked penne pasta",
                grams: 180,
                household: "1.25 cup",
                confidence: 0.85,
                nutrition: NutritionValues(calories: 280, protein: 10, carbs: 55, fat: 2)
            ),
            PerceivedItem(
                description: "za'atar",
                grams: 5,
                household: "1 tsp",
                confidence: 0.6,
                nutrition: NutritionValues(calories: 15, protein: 0.5, carbs: 2, fat: 0.6)
            ),
        ]
        let (review, ledger) = try model(analysis(perceived))
        await review.load()

        XCTAssertTrue(review.canSave, "direct-nutrition items never block save even without a bank match")
        XCTAssertEqual(review.unmatchedCount, 0)
        XCTAssertEqual(review.items[0].selection?.food.source, ScanReviewMatcher.aiEstimateSource)
        XCTAssertEqual(review.items[0].selection?.food.name, "Cooked penne pasta")
        XCTAssertEqual(review.items[0].selection?.totals.calories, 280)
        XCTAssertEqual(review.items[1].selection?.totals.calories, 15)

        // Scaling grams recomputes cleanly from the implied per-100 g values.
        review.setPortion(.half)
        XCTAssertEqual(review.items[0].selection?.grams, 90)
        XCTAssertEqual(review.items[0].selection?.totals.calories, 140)
        review.setPortion(.scanned)

        let savedResult = await review.save()
        let saved = try XCTUnwrap(savedResult)
        let found = await (try ledger.open()).meal(id: saved.id)
        let stored = try XCTUnwrap(found)
        XCTAssertEqual(stored.items.map(\.foodId), [nil, nil])
        XCTAssertEqual(stored.items.map(\.perceived), perceived)
        XCTAssertEqual(stored.totals.calories, 295)

        // Repeating a saved v3 meal and building a recipe from a v3 selection never persist synthetic IDs.
        let repeatedSelection = FoodSelection(repeating: stored.items[0], library: nil)
        XCTAssertNil(repeatedSelection.ledgerItem(id: "rep-0").foodId)
        let recipeDraft = RecipeDraft(basket: [repeatedSelection])
        XCTAssertNil(recipeDraft.ingredients[0].snapshot.foodId)

        // Repeating a catalog-backed meal item when library is nil must preserve its real foodId.
        let catalogItem = LedgerMealItem(
            id: "cat-0",
            foodId: "fdc:rice",
            name: "Rice, white, cooked",
            portionBucket: nil,
            grams: 150,
            gramsSource: "user",
            per100g: NutritionValues(calories: 130, protein: 2.7, carbs: 28, fat: 0.3),
            totals: NutritionValues(calories: 195, protein: 4.05, carbs: 42, fat: 0.45)
        )
        let repeatedCatalog = FoodSelection(repeating: catalogItem, library: nil)
        XCTAssertEqual(repeatedCatalog.ledgerItem(id: "rep-cat").foodId, "fdc:rice")
        let catalogRecipe = RecipeDraft(basket: [repeatedCatalog])
        XCTAssertEqual(catalogRecipe.ingredients[0].snapshot.foodId, "fdc:rice")

        // When v3 supplies a short dish title, mealName prefers it over verbose item concatenation.
        XCTAssertEqual(FoodBankMealService.mealName(forReviewed: review.items, dish: "french toast"), "French toast")
    }
}

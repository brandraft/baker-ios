import Foundation
import XCTest
import BakerFoodFacts
import BakerLedger
import BakerNutrition
@testable import BakerCore

/// S5: describe, barcode and label screen logic.
final class LogScanPresentationTests: XCTestCase {
    private static let library = FoodLibrary(bank: try! FoodBank.loadBundled())
    private static let now = SwiftUIDevFixtures.referenceDate

    private func draft(_ text: String) -> LocalMealDraft {
        LocalMealReader.read(text, library: Self.library, now: Self.now)
    }

    // MARK: Privacy signs

    func testDescribeSignFollowsTheProvider() {
        XCTAssertEqual(LogPrivacySign.describe(.apple), .phone)
        XCTAssertEqual(LogPrivacySign.describe(.cloud), .outbound(.cloud))
        XCTAssertEqual(LogPrivacySign.label, .phone)
        XCTAssertEqual(LogDestination.cloud.nameKey, "settings.cloud")
        XCTAssertEqual(LogDestination.openFoodFacts.nameKey, "s5.off")
        let l10n = BakerLocalization()
        XCTAssertEqual(l10n.text(LogDestination.cloud.nameKey), "Cloud Scan")
        XCTAssertEqual(l10n.text(LogDestination.openFoodFacts.nameKey), "Open Food Facts")
    }

    // MARK: Describe

    func testDescribeRowsAndTheButtonNameWhatTheyNeed() throws {
        let view = DescribeDraftView(draft: draft("2 eggs, toast with butter, a handful of almonds, zzzquux"))
        XCTAssertEqual(view.rows.map(\.kind), [.matched, .matched, .matched, .vague, .unmatched])
        XCTAssertEqual(view.action, .find(count: 1), "foods are found before portions are estimated")
        XCTAssertTrue(view.isBlocked)
        XCTAssertEqual(view.blockingRowID, view.unmatched.first?.id)

        let vagueOnly = DescribeDraftView(draft: draft("2 eggs, a handful of almonds"))
        XCTAssertEqual(vagueOnly.action, .estimate(count: 1))
        XCTAssertEqual(vagueOnly.blockingRowID, vagueOnly.vague.first?.id)
    }

    func testDescribeAddCountsMatchedFoodsFromTheBank() throws {
        let read = draft("2 eggs, toast with butter")
        let view = DescribeDraftView(draft: read)
        XCTAssertFalse(view.isBlocked)
        XCTAssertNil(view.blockingRowID)
        let expected = LedgerMeal.totals(of: read.selections.map { $0.ledgerItem(id: $0.id) }).calories
        XCTAssertEqual(view.action, .add(calories: expected))
        XCTAssertGreaterThan(expected, 0)

        let mixed = DescribeDraftView(draft: draft("2 eggs, a handful of almonds"))
        let eggs = try XCTUnwrap(mixed.matched.first?.line.selection)
        XCTAssertEqual(mixed.calories, eggs.totals.calories, accuracy: 0.5, "a guessed portion is not counted until checked")
    }

    func testDescribeEmptyDraftHasNothingToAdd() {
        XCTAssertEqual(DescribeDraftView(draft: nil).action, .empty)
        XCTAssertTrue(DescribeDraftView(draft: nil).isBlocked)
    }

    func testDescribeHighlightsFollowTheTypedWordsInOrder() {
        let text = "2 eggs, Toast with butter, zzzquux"
        let view = DescribeDraftView(draft: draft(text))
        let marks = view.highlights(in: text)
        XCTAssertEqual(marks.map { String(text[$0.range]) }, ["2 eggs", "Toast", "butter", "zzzquux"])
        XCTAssertEqual(marks.map(\.kind), [.matched, .matched, .matched, .unmatched])
    }

    @MainActor
    func testDescribeCanEstimateAVaguePortionWhileAnotherLineNeedsAFood() async throws {
        let library = Self.library
        let model = FoodLogModel(loadLibrary: { library }, saveReviewedMeal: { _, _, id in Self.meal(id) },
                                 saveMeal: { _, id in Self.meal(id) })
        await model.load()
        model.readDescription("zzzquux, a handful of almonds and a banana")
        let view = DescribeDraftView(draft: model.localDraft)
        let vague = try XCTUnwrap(view.vague.first?.line)
        XCTAssertNotEqual(model.localDraft?.gap, vague, "the first gap is the unmatched line")
        XCTAssertTrue(model.beginEstimate(vague), "any line that needs an estimate can be estimated")
        XCTAssertTrue(model.isEstimating)
        model.cancelEstimate()
        let matched = try XCTUnwrap(model.localDraft?.lines.first { !$0.needsEstimate && $0.selection != nil } ?? nil as LocalMealLine?)
        XCTAssertFalse(model.beginEstimate(matched), "a matched line is never sent")
    }

    @MainActor
    func testSingleFoodDescriptionCanEnterBasket() async throws {
        let library = Self.library
        let model = FoodLogModel(loadLibrary: { library }, saveMeal: { _, id in Self.meal(id) })
        await model.load()
        model.readDescription("banana")
        XCTAssertNotNil(model.localDraft?.selections.first)
        model.addDraft()
        XCTAssertEqual(model.basket.count, 1)
        XCTAssertNil(model.localDraft)
    }

    private static func meal(_ id: String) -> Meal {
        Meal(id: id, userId: "local", dailyLogId: "2026-10-10", mealType: .snack, name: "x",
             totals: NutritionTotals(calories: 0, protein: 0, carbs: 0, fat: 0), portionDescription: "", source: .manual,
             createdAt: "2026-10-10T08:00:00Z")
    }

    // MARK: Barcode

    private func product(serving: Double? = 40) throws -> FoodFactsProduct {
        let gtin = try XCTUnwrap(GTIN(entered: FoodFactsDevFixtures.foundCode))
        var nutrients = NutrientProfile()
        nutrients[.energy] = 455; nutrients[.protein] = 11.25; nutrients[.carbs] = 60; nutrients[.fat] = 19
        return FoodFactsProduct(gtin: gtin, name: "Oat bar", brand: "Harvest Mill", nutrients: nutrients,
                                portions: serving.map { [FoodPortion(label: "1 bar", grams: $0)] } ?? [])
    }

    func testProductPortionStartsOnTheServingWithCommonChoices() throws {
        let bar = try product()
        XCTAssertEqual(ProductPortion.initialGrams(for: bar), 40)
        XCTAssertEqual(ProductPortion.choices(for: bar).map(\.grams), [40, 80, 100])
        XCTAssertEqual(ProductPortion.choices(for: bar).map { $0.label() }, ["1 bar", "2 bars", "100 g"])
        for (noun, plural) in [("glass", "glasses"), ("box", "boxes")] {
            let portion = FoodPortion(label: "1 \(noun)", grams: 40)
            XCTAssertEqual(ProductPortion.Choice(quantity: 2, portion: portion).label(), "2 \(plural)")
        }
        let spoon = FoodPortion(label: "2 tbsp (32 g)", grams: 32)
        XCTAssertEqual(ProductPortion.Choice(quantity: 2, portion: spoon).label(), "2 × 2 tbsp (32 g)")
        XCTAssertEqual(ProductPortion.household(grams: 80, product: bar)?.quantity, 2)
        XCTAssertNil(ProductPortion.household(grams: 100, product: bar), "100 g is a weight, not a household portion")
        XCTAssertNil(ProductPortion.household(grams: 55, product: bar))
        XCTAssertEqual(ProductPortion.values(grams: 40, product: bar).calories, 182, accuracy: 1e-9)
        let scale = ProductPortion.scale(for: bar)
        XCTAssertEqual(scale.range, 0...300)
        XCTAssertEqual(scale.step, 5)

        let loose = try product(serving: nil)
        XCTAssertEqual(ProductPortion.initialGrams(for: loose), 100)
        XCTAssertEqual(ProductPortion.choices(for: loose).map(\.grams), [100])
        XCTAssertEqual(ProductPortion.scale(for: try product(serving: 350)).range, 0...1100)
        XCTAssertEqual(ProductPortion.scale(for: try product(serving: 350)).step, 10)
    }

    func testWeighingKeepsThePortionAndConvertsGrams() throws {
        let food = Food(id: "custom:bar", name: "Oat bar", category: "Custom", source: "user", nutrients: try product().nutrients,
                        portions: [FoodPortion(label: "1 bar", grams: 40)])
        let selection = FoodSelection(food: food, portion: FoodPortion(label: "1 bar", grams: 40), quantity: 1)
        XCTAssertEqual(selection.weighing(60).quantity, 1.5)
        XCTAssertEqual(selection.weighing(60).grams, 60)
        XCTAssertEqual(selection.weighing(nil), selection)
        XCTAssertEqual(selection.weighing(0), selection, "an empty scale keeps the default portion")
    }

    @MainActor
    func testKeypadTakesDigitsAndBlocksShortCodes() throws {
        let model = BarcodeLookupModel(service: try barcodeService())
        XCTAssertFalse(model.canLookUp)
        for digit in [5, 0, 1, 2, 3, 4, 5] { model.press(.digit(digit)) }
        XCTAssertFalse(model.canLookUp, "seven digits are not a code yet")
        model.press(.digit(6))
        XCTAssertTrue(model.canLookUp)
        model.press(.delete)
        XCTAssertEqual(model.entry, "5012345")
        model.press(.digit(12))
        XCTAssertEqual(model.entry, "5012345", "only single digits")
        for _ in 0..<20 { model.press(.digit(9)) }
        XCTAssertEqual(model.entry.count, BarcodeLookupModel.maximumDigits)
        for _ in 0..<20 { model.press(.delete) }
        XCTAssertEqual(model.entry, "")
        model.press(.delete)
        XCTAssertEqual(model.entry, "")
    }

    @MainActor
    func testReviewGramScaleKeepsRoundTicksAndWeight() {
        for upper in [120.0, 450.0] {
            let range = ScanReviewModel.gramScaleRange(upper: upper)
            let step: Double = upper > 300 ? 5 : 1
            for tick in stride(from: 0, through: Int(upper / step), by: 10) {
                XCTAssertEqual((range.lowerBound + Double(tick) * step).truncatingRemainder(dividingBy: 10), 0)
            }
            if range.contains(150) {
                XCTAssertEqual(BakerGeometry.select(150, range: range, step: step, major: 10).value, 150)
            }
        }
    }

    @MainActor
    func testGroupingPreservesAllDigits() {
        XCTAssertEqual(BarcodeLookupModel.groupedCode("5012345678900"), "5 012345 678900")
        XCTAssertEqual(BarcodeLookupModel.groupedCode("12345678901234"), "12 345678 901234")
        XCTAssertEqual(BarcodeLookupModel.groupedCode("12"), "1 2")
        XCTAssertEqual(BarcodeLookupModel.groupedCode("5"), "5")
    }

    @MainActor
    func testScreenAndSignFollowTheLookup() async throws {
        let model = BarcodeLookupModel(service: try barcodeService())
        XCTAssertEqual(model.screen, .scanning)
        XCTAssertNil(model.privacySign)
        model.entry = "1234"
        await model.submitEntry()
        XCTAssertEqual(model.screen, .invalid)
        model.press(.digit(5))
        XCTAssertEqual(model.screen, .scanning, "typing again clears the invalid row")

        model.entry = FoodFactsDevFixtures.foundCode
        await model.submitEntry()
        XCTAssertEqual(model.screen, .found)
        XCTAssertEqual(model.privacySign, .outbound(.openFoodFacts), "the provider label stays beside what came back")

        model.entry = FoodFactsDevFixtures.notFoundCode
        await model.submitEntry()
        XCTAssertEqual(model.screen, .missing)
        model.reset()
        XCTAssertNil(model.privacySign)
    }

    @MainActor
    func testFailedLookupMapsToTheErrorRowAndASavedFoodShowsNoSign() async throws {
        let offline = BarcodeLookupModel(service: try barcodeService(remote: { _ in throw FoodFactsError.offline }))
        offline.entry = FoodFactsDevFixtures.foundCode
        await offline.submitEntry()
        XCTAssertEqual(offline.screen, .failed(.offline))
        XCTAssertTrue(offline.state.lookupFailed)

        let (service, foods) = try barcodeServiceAndFoods()
        let gtin = try XCTUnwrap(GTIN(entered: FoodFactsDevFixtures.foundCode))
        guard case let .found(found) = await service.lookup(gtin) else { return XCTFail("expected found") }
        _ = try await service.save(found)
        _ = foods
        let model = BarcodeLookupModel(service: service)
        model.entry = gtin.value
        await model.submitEntry()
        XCTAssertEqual(model.screen, .saved)
        XCTAssertNil(model.privacySign, "the user's own food never left the phone")
    }

    private var directory: URL!
    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("baker-s5-tests/\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func barcodeServiceAndFoods(remote: BarcodeLookupService.RemoteLookup? = nil) throws -> (BarcodeLookupService, FoodBankMealService) {
        let bank = try testFoodBank()
        let now = Self.now
        let foods = FoodBankMealService(ledger: LocalLedger(directory: directory), bank: { bank }, now: { now })
        let lookup = remote ?? BarcodeLookupService.openFoodFacts(appVersion: "test", transport: FoodFactsDevFixtures.Transport())
        return (BarcodeLookupService(foods: foods, remote: lookup, now: { now }), foods)
    }

    private func barcodeService(remote: BarcodeLookupService.RemoteLookup? = nil) throws -> BarcodeLookupService {
        try barcodeServiceAndFoods(remote: remote).0
    }

    // MARK: Label

    func testLabelPhasesAndHighlightOrder() {
        let reading = NutritionLabelParser.parse(FoodFactsDevFixtures.usLabelLines)
        XCTAssertEqual(LabelReadPhase.after(reading), .result(reading))
        XCTAssertEqual(LabelReadPhase.after(NutritionLabelParser.parse(["blurry", "photo"])), .unreadable)
        XCTAssertEqual(LabelReadPhase.highlights(for: reading), [.energy, .fat, .carbs, .protein])
        var partial = reading
        partial.values[.fat] = nil
        XCTAssertEqual(LabelReadPhase.highlights(for: partial), [.energy, .carbs, .protein], "a value the label lacks never lights")
        XCTAssertEqual(LabelReadPhase.highlightDelay(index: 0), .milliseconds(160))
        XCTAssertEqual(LabelReadPhase.highlightDelay(index: 3), .milliseconds(670))
    }

    /// The live scanner must run whenever the next shot can be taken: a stopped VisionKit scanner
    /// can't capture, so an unreadable read (no still left on screen) resumes it.
    func testLabelScannerRunsWhileAimingAndTheShutterRestsOnceRead() {
        let reading = NutritionLabelParser.parse(FoodFactsDevFixtures.usLabelLines)
        XCTAssertFalse(LabelReadPhase.capture.pausesScanner(hasStill: false))
        XCTAssertFalse(LabelReadPhase.unreadable.pausesScanner(hasStill: false), "try again needs a live scanner")
        XCTAssertTrue(LabelReadPhase.reading.pausesScanner(hasStill: false))
        XCTAssertTrue(LabelReadPhase.capture.pausesScanner(hasStill: true), "a still on screen pauses the scanner")
        XCTAssertTrue(LabelReadPhase.result(reading).pausesScanner(hasStill: true))
        XCTAssertTrue(LabelReadPhase.capture.acceptsShutter)
        XCTAssertTrue(LabelReadPhase.unreadable.acceptsShutter)
        XCTAssertFalse(LabelReadPhase.reading.acceptsShutter)
        XCTAssertFalse(LabelReadPhase.result(reading).acceptsShutter, "the read label's shutter does nothing, as in the prototype")
    }

    func testLabelHighlightKeysPickTheMainRows() {
        XCTAssertEqual(NutritionLabelParser.highlightKey("Total Fat 8g  10%"), .fat)
        XCTAssertNil(NutritionLabelParser.highlightKey("Saturated Fat 1g"))
        XCTAssertEqual(NutritionLabelParser.highlightKey("Calories  230"), .energy)
        XCTAssertEqual(NutritionLabelParser.highlightKey("Total Carbohydrate 37g  13%"), .carbs)
        XCTAssertEqual(NutritionLabelParser.highlightKey("Protein 3g"), .protein)
        XCTAssertNil(NutritionLabelParser.highlightKey("Sodium 160mg  7%"))
        XCTAssertNil(NutritionLabelParser.highlightKey("Dietary Fiber 4g  14%"))
    }
}

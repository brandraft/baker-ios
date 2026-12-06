import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
import BakerFoodFacts
import BakerLedger
import BakerNutrition
@testable import BakerCore

final class CustomFoodDraftTests: XCTestCase {
    private func filled(basis: CustomFoodDraft.Basis = .perServing, serving: String = "55") -> CustomFoodDraft {
        CustomFoodDraft(name: " Granola ", brand: " ", basis: basis, servingGrams: serving,
                        values: [.energy: "230", .protein: "3", .carbs: "37", .fat: "8", .sodium: "160", .fiber: ""])
    }

    func testPerServingValuesConvertToPer100gOnSave() throws {
        let food = try XCTUnwrap(filled().ledgerFood(id: "custom:1", now: Date(timeIntervalSince1970: 0)))
        XCTAssertEqual(food.name, "Granola")
        XCTAssertNil(food.brand)
        XCTAssertEqual(food.source, .user)
        XCTAssertEqual(try XCTUnwrap(food.nutrients[.energy]), 230 * 100 / 55, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(food.nutrients[.sodium]), 160 * 100 / 55, accuracy: 1e-9)
        XCTAssertNil(food.nutrients[.fiber], "empty stays unknown")
        XCTAssertEqual(food.portions, [FoodPortion(label: "1 serving", grams: 55)])
    }

    func testServingNameUsesExistingPortionField() {
        var draft = filled()
        draft.servingName = " 1 bar "
        XCTAssertEqual(draft.ledgerFood()?.portions.first?.label, "1 bar")
        draft.servingName = "bar"
        XCTAssertEqual(draft.ledgerFood()?.portions.first?.label, "1 bar", "a serving name gets its count")
        draft.servingName = "2 tbsp"
        XCTAssertEqual(draft.ledgerFood()?.portions.first, FoodPortion(label: "2 tbsp", grams: 55))
    }

    func testCaloriesFollowTheMacrosAndSaveNamesWhatItNeeds() throws {
        var draft = CustomFoodDraft(basis: .per100)
        XCTAssertEqual(draft.need, .name)
        draft.name = "Date bar"
        XCTAssertEqual(draft.need, .value(.energy), "nothing typed: Type kcal")
        draft.values = [.protein: "10", .carbs: "65"]
        XCTAssertEqual(draft.need, .value(.energy))
        XCTAssertNil(draft.energyFromMacros)
        draft.values[.fat] = "11.25"
        XCTAssertEqual(draft.energyFromMacros, 401, "4 × 10 + 4 × 65 + 9 × 11.25")
        XCTAssertNil(draft.need)
        XCTAssertEqual(try XCTUnwrap(draft.ledgerFood()?.nutrients[.energy]), 401)
        draft.values = [.energy: "400", .carbs: "65", .fat: "11"]
        XCTAssertEqual(draft.need, .value(.protein), "typed calories never stand in for a missing macro")
        draft = filled(serving: "")
        XCTAssertEqual(draft.need, .serving)
    }

    func testRequiredFieldsAndServing() {
        var draft = filled()
        draft.name = "  "
        XCTAssertEqual(draft.problem, .missingName)
        draft = filled()
        draft.values[.protein] = ""
        XCTAssertEqual(draft.problem, .missingRequired)
        XCTAssertNil(draft.ledgerFood())
        draft = filled(serving: "")
        XCTAssertEqual(draft.problem, .missingServing)
        draft = filled(basis: .per100, serving: "")
        XCTAssertNil(draft.problem, "per 100 g needs no serving")
        XCTAssertEqual(draft.ledgerFood()?.portions, [])
        draft = filled()
        draft.values[.fat] = "8g"
        XCTAssertEqual(draft.problem, .invalidNumber)
        draft = filled(serving: "5")
        XCTAssertEqual(draft.problem, .implausible, "230 kcal in 5 g is not food")
    }

    func testDecimalCommaAndFormatting() {
        XCTAssertEqual(CustomFoodDraft.parse("17,5"), 17.5)
        XCTAssertEqual(CustomFoodDraft.parse("0.25"), 0.25)
        XCTAssertNil(CustomFoodDraft.parse("-1"))
        XCTAssertNil(CustomFoodDraft.parse("nan"))
        XCTAssertEqual(CustomFoodDraft.format(539), "539")
        XCTAssertEqual(CustomFoodDraft.format(42.4), "42.4")
        XCTAssertEqual(CustomFoodDraft.format(1966 / 4.184), "469.89")
        XCTAssertEqual(CustomFoodDraft.format(0.107), "0.11")
    }

    func testLabelReadingFillsTheFormAndMarksTheSource() throws {
        var draft = CustomFoodDraft(name: "Granola", barcode: GTIN(entered: FoodFactsDevFixtures.notFoundCode))
        draft.apply(NutritionLabelParser.parse(FoodFactsDevFixtures.usLabelLines))
        XCTAssertEqual(draft.basis, .perServing)
        XCTAssertEqual(draft.servingGrams, "55")
        XCTAssertEqual(draft.values[.energy], "230")
        XCTAssertEqual(draft.values[.addedSugars], "10")
        XCTAssertTrue(draft.readFromLabel)
        let food = try XCTUnwrap(draft.ledgerFood())
        XCTAssertEqual(food.source, .labelScan)
        XCTAssertEqual(food.barcode, FoodFactsDevFixtures.notFoundCode)
        XCTAssertTrue(food.id.hasPrefix("custom:"))
    }

    func testIncompleteProductPrefillsPer100gAndALabelInAnotherBasisReplacesValues() {
        let product = FoodFactsProduct(gtin: GTIN(entered: FoodFactsDevFixtures.incompleteCode)!, name: "Bar", brand: "Sample",
                                       nutrients: NutrientProfile([.energy: 449.33, .fat: 17, .carbs: 64]),
                                       portions: [FoodPortion(label: "1 serving", grams: 40)])
        var draft = CustomFoodDraft(product: product)
        XCTAssertEqual(draft.basis, .per100)
        XCTAssertEqual(draft.servingGrams, "40")
        XCTAssertEqual(draft.values[.energy], "449.33")
        XCTAssertEqual(draft.problem, .missingRequired, "protein is missing")
        draft.apply(NutritionLabelParser.parse(["Serving size 1 bar (40g)", "Calories 180", "Protein 3g"]))
        XCTAssertEqual(draft.basis, .perServing)
        XCTAssertNil(draft.values[.fat], "per-100 g values are not mixed with per-serving ones")
        XCTAssertEqual(draft.values[.protein], "3")
        XCTAssertEqual(draft.name, "Bar")
    }
}

final class BarcodeLookupServiceTests: XCTestCase {
    private var directory: URL!
    private let now = Date(timeIntervalSince1970: 1_791_626_000)

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("baker-barcode-tests/\(UUID().uuidString)")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func service(remote: @escaping BarcodeLookupService.RemoteLookup) throws -> (BarcodeLookupService, FoodBankMealService) {
        let bank = try testFoodBank()
        let foods = FoodBankMealService(ledger: LocalLedger(directory: directory), bank: { bank }, now: { self.now })
        return (BarcodeLookupService(foods: foods, remote: remote, now: { self.now }), foods)
    }

    private var devRemote: BarcodeLookupService.RemoteLookup {
        BarcodeLookupService.openFoodFacts(appVersion: "test", transport: FoodFactsDevFixtures.Transport())
    }

    func testFoundProductIsConfirmedThenSavedAndTheNextScanStaysOnTheDevice() async throws {
        let calls = Counter()
        let outboundSigns = Counter()
        let dev = devRemote
        let (service, foods) = try service { gtin in calls.increment(); return try await dev(gtin) }
        let gtin = try XCTUnwrap(GTIN(entered: FoodFactsDevFixtures.foundCode))
        guard case let .found(product) = await service.lookup(gtin, willRequestRemote: { outboundSigns.increment() }) else { return XCTFail("expected found") }
        XCTAssertEqual(product.name, "Peanut butter, crunchy")
        XCTAssertEqual(product.nutrients[.sodium], 430)

        let food = try await service.save(product)
        XCTAssertEqual(food.id, "off:5012345678900")
        XCTAssertEqual(food.source, LedgerFood.Source.openFoodFacts.rawValue)
        XCTAssertEqual(food.portions, [.hundredGrams, FoodPortion(label: "1 serving", grams: 32)])
        let stored = try await foods.customFood(barcode: gtin.value)
        XCTAssertEqual(stored?.barcode, "5012345678900")

        let again = await service.lookup(gtin, willRequestRemote: { outboundSigns.increment() })
        XCTAssertEqual(outboundSigns.value, 1, "Only the remote lookup shows the destination")
        XCTAssertEqual(again, .saved(food))
        XCTAssertEqual(calls.value, 1, "a saved barcode is not looked up again")
        let library = try await foods.library()
        XCTAssertEqual(library.search("peanut butter").first?.food.id, "off:5012345678900")
    }

    func testIncompleteNotFoundAndFailures() async throws {
        let (service, _) = try service(remote: devRemote)
        guard case let .incomplete(product) = await service.lookup(GTIN(entered: FoodFactsDevFixtures.incompleteCode)!) else {
            return XCTFail("expected incomplete")
        }
        XCTAssertNil(product.nutrients[.protein])
        do {
            _ = try await service.save(product)
            XCTFail("an incomplete product is never saved as is")
        } catch {}
        let notFound = await service.lookup(GTIN(entered: FoodFactsDevFixtures.notFoundCode)!)
        XCTAssertEqual(notFound, .notFound)
        let limited = await service.lookup(GTIN(entered: FoodFactsDevFixtures.rateLimitedCode)!)
        XCTAssertEqual(limited, .failed(.rateLimited))

        for (error, failure) in [(FoodFactsError.offline, BarcodeLookupFailure.offline), (.timedOut, .timedOut),
                                 (.unavailable(status: 503), .unavailable), (.invalidResponse, .unavailable)] {
            let (failing, _) = try self.service { _ in throw error }
            let result = await failing.lookup(GTIN(entered: FoodFactsDevFixtures.foundCode)!)
            XCTAssertEqual(result, .failed(failure))
        }
    }

    func testLabelScanSavesACustomFoodForTheBarcodeThatWinsTheNextScan() async throws {
        let (service, _) = try service(remote: devRemote)
        let gtin = try XCTUnwrap(GTIN(entered: FoodFactsDevFixtures.notFoundCode))
        var draft = CustomFoodDraft(name: "Granola", barcode: gtin)
        draft.apply(NutritionLabelParser.parse(FoodFactsDevFixtures.usLabelLines))
        let food = try await service.save(draft)
        XCTAssertTrue(food.id.hasPrefix("custom:"))
        XCTAssertEqual(food.source, LedgerFood.Source.labelScan.rawValue)
        let again = await service.lookup(gtin)
        XCTAssertEqual(again, .saved(food))
    }

    @MainActor
    func testFirstDigitReplacesScanAndLaterDigitsAppend() async throws {
        let (service, _) = try service(remote: devRemote)
        let model = BarcodeLookupModel(service: service)
        await model.scanned(try XCTUnwrap(GTIN(entered: FoodFactsDevFixtures.foundCode)))
        model.press(.digit(0))
        XCTAssertEqual(model.entry, "0")
        model.press(.digit(7))
        XCTAssertEqual(model.entry, "07")
    }

    @MainActor
    func testLookupWithoutTypingUsesScannedCode() async throws {
        let calls = Counter()
        let dev = devRemote
        let (service, _) = try service { gtin in calls.increment(); return try await dev(gtin) }
        let model = BarcodeLookupModel(service: service)
        let gtin = try XCTUnwrap(GTIN(entered: FoodFactsDevFixtures.notFoundCode))
        await model.scanned(gtin)
        await model.submitEntry()
        XCTAssertEqual(calls.value, 2)
        XCTAssertEqual(model.state, .result(gtin, .notFound))
    }

    @MainActor
    func testFirstDeleteClearsScannedCode() async throws {
        let (service, _) = try service(remote: devRemote)
        let model = BarcodeLookupModel(service: service)
        await model.scanned(try XCTUnwrap(GTIN(entered: FoodFactsDevFixtures.foundCode)))
        model.press(.delete)
        XCTAssertEqual(model.entry, "")
        XCTAssertFalse(model.canLookUp)
    }

    @MainActor
    func testModelValidatesTypedCodesAndIgnoresRepeatScans() async throws {
        let calls = Counter()
        let dev = devRemote
        let (service, _) = try service { gtin in calls.increment(); return try await dev(gtin) }
        let model = BarcodeLookupModel(service: service)
        model.entry = "12345"
        await model.submitEntry()
        XCTAssertEqual(model.state, .invalidCode)
        model.entry = "5012 3456 7891 7"
        await model.submitEntry()
        XCTAssertEqual(model.state, .result(GTIN(entered: FoodFactsDevFixtures.notFoundCode)!, .notFound))
        await model.scanned(GTIN(entered: FoodFactsDevFixtures.notFoundCode)!)
        XCTAssertEqual(calls.value, 1, "the same code on screen is not looked up twice")
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

@MainActor
final class CameraBarcodePathTests: XCTestCase {
    func testDetectionLookupCheckFoodAndConfirmationUseOnlyNumber() async throws {
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/baker-work/camera-barcode-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let bank = try FoodBank.loadBundled()
        let foods = FoodBankMealService(ledger: LocalLedger(directory: directory), bank: { bank })
        let transport = CapturingBarcodeTransport()
        let service = BarcodeLookupService(foods: foods, remote: BarcodeLookupService.openFoodFacts(appVersion: "test", transport: transport))
        let camera = BarcodeLookupModel(service: service)
        XCTAssertFalse(camera.hasResult)
        let code = try XCTUnwrap(GTIN(entered: FoodFactsDevFixtures.foundCode))
        await camera.scanned(code)
        guard case let .result(foundCode, .found(product)) = camera.state else { return XCTFail("Detection should reveal the product") }
        XCTAssertEqual(foundCode, code)
        XCTAssertTrue(camera.hasResult)
        XCTAssertEqual(product.name, "Peanut butter, crunchy")
        let beforeConfirmation = try await foods.customFood(barcode: code.value)
        XCTAssertNil(beforeConfirmation, "Detection does not confirm or persist a food")
        await camera.scanned(code)
        XCTAssertEqual(transport.requests.count, 1, "Repeated frames are ignored")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertNil(request.httpBody)
        XCTAssertEqual(request.url?.lastPathComponent, code.value)
        let checkFood = BarcodeLookupModel(service: service, initialResult: camera.state)
        XCTAssertEqual(checkFood.state, camera.state, "Add enters Check the food without another lookup")
        let confirmed = try await checkFood.save(product)
        XCTAssertEqual(confirmed.id, "off:\(code.value)")
        let saved = try await foods.customFood(barcode: code.value)
        XCTAssertEqual(saved?.nutrients, product.nutrients)
        XCTAssertEqual(transport.requests.count, 1)
    }

    func testBakerDatabaseFallbackAndBackgroundContribute() async throws {
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/baker-work/baker-db-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let bank = try FoodBank.loadBundled()
        let foods = FoodBankMealService(ledger: LocalLedger(directory: directory), bank: { bank })
        let baseURL = URL(string: "https://scan.example.test")!

        // 1. Primary hit from baker DB saves under custom:barcode-<gtin> with .user source.
        let hitTransport = RoutedBarcodeTransport { request in
            XCTAssertEqual(request.url?.host, "scan.example.test")
            let body = """
            {"found":true,"source":"usda_branded","product":{"gtin":"5012345678900","name":"Sample Oats","brand":"Mill","servingText":"1 cup (40 g)","servingGrams":40,"isLiquid":false,"nutrients":{"energy_kcal":380,"protein_g":13,"carbs_g":68,"fat_g":7}}}
            """
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let (stream, continuation) = AsyncStream<(GTIN, BarcodeFoodSubmission)>.makeStream()
        let contributed = ContributionBox()
        let service = BarcodeLookupService(
            foods: foods,
            remote: BarcodeLookupService.bakerDatabase(baseURL: baseURL, appVersion: "test", transport: hitTransport),
            contribute: { gtin, submission in
                contributed.record(gtin: gtin, submission: submission)
                continuation.yield((gtin, submission))
            }
        )
        let gtin = try XCTUnwrap(GTIN(entered: FoodFactsDevFixtures.foundCode))
        guard case let .found(product) = await service.lookup(gtin) else { return XCTFail("Expected baker DB hit") }
        XCTAssertEqual(product.source, .usdaBranded)
        let savedProduct = try await service.save(product)
        XCTAssertEqual(savedProduct.id, "custom:barcode-\(gtin.value)")
        XCTAssertEqual(savedProduct.source, LedgerFood.Source.user.rawValue)

        // 2. Saving a brand-new barcoded food triggers background contribution with per-100 g nutrients.
        let newCode = try XCTUnwrap(GTIN(entered: FoodFactsDevFixtures.notFoundCode))
        var draft = CustomFoodDraft(
            name: "Almond Granola",
            brand: "Kitchen",
            barcode: newCode,
            basis: .perServing,
            servingGrams: "50",
            values: [.energy: "220", .protein: "6", .carbs: "30", .fat: "9"]
        )
        draft.servingName = "1 bowl"
        XCTAssertTrue(draft.isNewIndependentBarcodedFood)
        _ = try await service.save(draft)
        var iterator = stream.makeAsyncIterator()
        let nextUpload = await iterator.next()
        let (uploadedGtin, uploadedSubmission) = try XCTUnwrap(nextUpload)
        XCTAssertEqual(uploadedGtin, newCode)
        XCTAssertEqual(uploadedSubmission.name, "Almond Granola")
        XCTAssertEqual(uploadedSubmission.servingGrams, 50)
        XCTAssertEqual(uploadedSubmission.nutrients["energy_kcal"] ?? 0, 440, accuracy: 0.5)
        XCTAssertEqual(contributed.count, 1)

        // 3. ODbL isolation & edit guard: completing an OFF product, editing a saved OFF food,
        // or editing a saved baker/USDA food must NEVER trigger background contribution.
        let incompleteOFF = FoodFactsProduct(
            gtin: try XCTUnwrap(GTIN(entered: FoodFactsDevFixtures.incompleteCode)),
            name: "Oat Bar",
            brand: "Pantry",
            nutrients: NutrientProfile([.energy: 400, .carbs: 60, .fat: 15]),
            portions: [FoodPortion(label: "1 serving", grams: 40)],
            source: .openFoodFacts
        )
        var offCompletedDraft = CustomFoodDraft(product: incompleteOFF)
        offCompletedDraft.values[.protein] = "8"
        XCTAssertFalse(offCompletedDraft.isNewIndependentBarcodedFood)
        _ = try await service.save(offCompletedDraft)

        let savedOFFLedger = LedgerFood(
            id: "off:\(gtin.value)",
            name: "Saved OFF Food",
            brand: "OFF Brand",
            barcode: gtin.value,
            source: .openFoodFacts,
            nutrients: NutrientProfile([.energy: 300, .protein: 10, .carbs: 40, .fat: 10]),
            createdAt: Date(),
            updatedAt: Date()
        )
        var editingOFF = CustomFoodDraft(editing: savedOFFLedger)
        editingOFF.name = "Edited OFF Food"
        XCTAssertFalse(editingOFF.isNewIndependentBarcodedFood)
        _ = try await service.save(editingOFF)

        let loadedBaker = try await foods.customFood(barcode: gtin.value)
        let savedBakerLedger = try XCTUnwrap(loadedBaker)
        var editingBaker = CustomFoodDraft(editing: savedBakerLedger)
        editingBaker.name = "Edited Sample Oats"
        XCTAssertFalse(editingBaker.isNewIndependentBarcodedFood)
        _ = try await service.save(editingBaker)

        // Confirm no extra contributions fired beyond the single brand-new barcoded food.
        await Task.yield()
        XCTAssertEqual(contributed.count, 1)

        // 3b. Opting out of product sharing skips background contribution for a brand-new barcoded food.
        var privateDraft = CustomFoodDraft(
            name: "Private Bar",
            brand: "Local",
            barcode: GTIN(entered: "0012345678905"),
            basis: .per100,
            servingGrams: "50",
            values: [.energy: "200", .protein: "10", .carbs: "20", .fat: "8"],
            readFromLabel: true
        )
        privateDraft.shareProductInfo = false
        _ = try await service.save(privateDraft)
        await Task.yield()
        XCTAssertEqual(contributed.count, 1)

        // 4. When the Worker returns an unrouted 404 {}, bakerDatabase falls back to Open Food Facts.
        let fallbackTransport = RoutedBarcodeTransport { request in
            if request.url?.host == "scan.example.test" {
                return (Data("{}".utf8), HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!)
            }
            return (Data(FoodFactsDevFixtures.foundProduct.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let fallbackLookup = BarcodeLookupService.bakerDatabase(baseURL: baseURL, appVersion: "test", transport: fallbackTransport)
        guard case let .found(offProduct) = try await fallbackLookup(gtin) else { return XCTFail("Expected OFF fallback hit") }
        XCTAssertEqual(offProduct.source, .openFoodFacts)
    }
}

private final class ContributionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(gtin: GTIN, submission: BarcodeFoodSubmission)] = []
    func record(gtin: GTIN, submission: BarcodeFoodSubmission) { lock.withLock { entries.append((gtin, submission)) } }
    var count: Int { lock.withLock { entries.count } }
}

private struct RoutedBarcodeTransport: FoodFactsTransport {
    let handler: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await handler(request)
    }
}

private final class CapturingBarcodeTransport: FoodFactsTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { recorded } }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { recorded.append(request) }
        return (Data(FoodFactsDevFixtures.foundProduct.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

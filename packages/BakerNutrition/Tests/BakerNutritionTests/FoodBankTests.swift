import Foundation
import XCTest
@testable import BakerNutrition

/// The bundled bank is loaded once for the whole test case.
private let bundled: (bank: FoodBank, seconds: Double) = {
    let start = Date()
    let bank = try! FoodBank.loadBundled()
    return (bank, Date().timeIntervalSince(start))
}()

final class FoodBankTests: XCTestCase {
    private var bank: FoodBank { bundled.bank }

    func testBundledBankMatchesManifest() throws {
        let manifest = try FoodBank.bundledManifest()
        print("food bank: \(bank.foods.count) foods, loaded and indexed in \(String(format: "%.0f", bundled.seconds * 1000)) ms")

        XCTAssertEqual(manifest.format, FoodBank.supportedFormat)
        XCTAssertEqual(manifest.dataVersion, bank.dataVersion)
        XCTAssertEqual(manifest.foodCount, bank.foods.count)
        XCTAssertEqual(manifest.sources.map(\.kept).reduce(0, +), bank.foods.count)
        XCTAssertEqual(manifest.nutrientKeys, NutrientKey.allCases.map(\.rawValue))
        for key in NutrientKey.allCases {
            XCTAssertEqual(manifest.nutrientCoverage[key.rawValue], bank.foods.filter { $0.nutrients[key] != nil }.count, key.rawValue)
        }
        let url = try FoodBank.bundledURL("foodbank")
        XCTAssertEqual(try Data(contentsOf: url).count, manifest.foodbankBytes)
        XCTAssertLessThanOrEqual(manifest.foodbankBytes, 15_000_000)

        let sourceKeys = Set(manifest.sources.map(\.key))
        XCTAssertEqual(Set(bank.foods.map(\.source)), sourceKeys)
    }

    func testEveryFoodIsUsable() {
        XCTAssertEqual(Set(bank.foods.map(\.id)).count, bank.foods.count, "ids are unique")
        for food in bank.foods {
            XCTAssertTrue(food.id.hasPrefix("fdc:"), food.id)
            XCTAssertFalse(food.name.isEmpty, food.id)
            // The builder drops foods without energy and the three macros.
            for key in [NutrientKey.energy, .protein, .carbs, .fat] {
                XCTAssertNotNil(food.nutrients[key], "\(food.id) \(key)")
            }
            for value in food.nutrients.values.values {
                XCTAssertTrue(value.isFinite && value >= 0, food.id)
            }
            XCTAssertEqual(food.portions.first, .hundredGrams, food.id)
            XCTAssertEqual(Set(food.portions.map(\.label)).count, food.portions.count, "\(food.id) portion labels unique")
            for portion in food.portions {
                XCTAssertGreaterThan(portion.grams, 0, "\(food.id) \(portion.label)")
            }
        }
    }

    func testNamesRemainUniqueAndPreparationDetailsSurvive() throws {
        XCTAssertEqual(Set(bank.foods.map { $0.name.lowercased() }).count, bank.foods.count)
        XCTAssertFalse(bank.foods.contains { $0.name.contains("NS as to") || $0.name.range(of: #", NFS\b"#, options: .regularExpression) != nil })
        let chicken = try XCTUnwrap(bank.foods.first { $0.sourceName == "Chicken, NS as to part, baked, broiled, or roasted, skin eaten" })
        XCTAssertEqual(chicken.name, "Chicken, baked, broiled, or roasted, skin eaten")
        XCTAssertTrue(bank.search("chicken baked skin eaten", limit: 30).contains { $0.food.id == chicken.id })
        XCTAssertTrue(bank.search("chicken NS as to part baked", limit: 30).contains { $0.food.id == chicken.id })
    }

    func testAliasesPointAtFoodsInTheBank() throws {
        let url = try FoodBank.bundledURL("aliases")
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        var checked = 0
        for (id, value) in object where !id.hasPrefix("_") {
            let food = try XCTUnwrap(bank.food(id: id), "alias target \(id) is not in the bank")
            let aliases = try XCTUnwrap(value as? [String])
            XCTAssertFalse(aliases.isEmpty, id)
            XCTAssertEqual(food.aliases, aliases, id)
            checked += 1
        }
        XCTAssertGreaterThan(checked, 50)
        XCTAssertEqual(bank.foods.filter { !$0.aliases.isEmpty }.count, checked)
    }

    func testSourcesRegistryCoversEveryFood() throws {
        let url = try FoodBank.bundledURL("sources")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let sources = try XCTUnwrap(object["sources"] as? [[String: Any]])
        let keys = Set(sources.compactMap { $0["key"] as? String })
        XCTAssertTrue(keys.contains("open_food_facts"))
        XCTAssertFalse(keys.contains("manual_seed"), "the seed catalog is retired")
        for source in Set(bank.foods.map(\.source)) { XCTAssertTrue(keys.contains(source), source) }
    }

    /// "NFS" and trailing "NS as to …" qualifiers are dropped from display names when the
    /// shorter name stays unique; the USDA wording stays searchable as the source name.
    func testUnspecifiedQualifiersLeaveDisplayNames() throws {
        let rice = try XCTUnwrap(bank.food(id: "fdc:2708403"))
        XCTAssertEqual(rice.name, "Rice, white, cooked")
        XCTAssertEqual(rice.sourceName, "Rice, white, cooked, NS as to fat")
        XCTAssertFalse(rice.aliases.contains("Rice, white, cooked, NS as to fat"))
        for food in bank.foods {
            if food.name.hasSuffix(", NFS") {
                let shorter = String(food.name.dropLast(5))
                XCTAssertTrue(bank.foods.contains { $0.name == shorter }, "\(food.id) \(food.name) keeps NFS without a name clash")
            }
            if let range = food.name.range(of: ", NS as to ") {
                XCTAssertTrue(food.name[range.upperBound...].contains(",")
                    || bank.foods.contains { $0.id != food.id && $0.name == String(food.name[..<range.lowerBound]) },
                    "\(food.id) \(food.name) keeps a trailing qualifier without a name clash")
            }
        }
        let bySourceName = try XCTUnwrap(bank.search("rice white cooked ns as to fat").first)
        XCTAssertEqual(bySourceName.food.id, "fdc:2708403")
        XCTAssertNil(bySourceName.matchedAlias, "the source name is not an everyday alias")
        XCTAssertEqual(bank.foods.filter { $0.sourceName != nil }.count, bank.foods.filter { $0.sourceName.map { $0 != $0.uppercased() } ?? false }.count)
    }

    /// A food named by the query outranks foods the query only modifies.
    func testHeadNounOutranksModifier() throws {
        for (query, avoid) in [("rice", ["Wine, rice", "Soup, rice"]), ("chicken", ["Soup, chicken", "Stew, chicken"]),
                               ("bread", ["Pudding, bread"]), ("cheese", ["Bread, cheese", "Roll, cheese"])] {
            let top = bank.search(query + " ", limit: 3).map(\.food.name)
            for name in avoid { XCTAssertFalse(top.contains(name), "\(query): \(top)") }
        }
    }

    // MARK: Search quality

    private struct Eval: Decodable {
        struct Floors: Decodable { var top1: Double; var top3: Double; var heldOutTop1: Double; var heldOutTop3: Double }
        struct Case: Decodable { var query: String; var accept: [String]; var heldOut: Bool? }
        var floors: Floors
        var queries: [Case]
    }

    private struct Rates {
        var count = 0, top1 = 0, top3 = 0, viaAlias = 0
        var misses: [String] = []
        var rate1: Double { count == 0 ? 0 : Double(top1) / Double(count) }
        var rate3: Double { count == 0 ? 0 : Double(top3) / Double(count) }
        var summary: String {
            String(format: "%d queries, top-1 %.1f%%, top-3 %.1f%% (%d top-1 hits via an alias)", count, rate1 * 100, rate3 * 100, viaAlias)
        }
    }

    private func evaluate(_ cases: [Eval.Case], in bank: FoodBank) -> Rates {
        var rates = Rates()
        for item in cases {
            rates.count += 1
            let results = bank.search(item.query, limit: 3)
            let accepted = Set(item.accept)
            if let first = results.first, accepted.contains(first.food.id) {
                rates.top1 += 1
                if first.matchedAlias != nil { rates.viaAlias += 1 }
            }
            if results.contains(where: { accepted.contains($0.food.id) }) {
                rates.top3 += 1
            } else {
                rates.misses.append("\(item.query) -> \(results.map(\.food.name).joined(separator: " | "))")
            }
        }
        return rates
    }

    private func loadEval() throws -> Eval {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "search-eval", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Eval.self, from: Data(contentsOf: url))
    }

    func testSearchEval() throws {
        let eval = try loadEval()
        XCTAssertGreaterThanOrEqual(eval.queries.count, 100)
        for item in eval.queries {
            XCTAssertFalse(item.accept.isEmpty, item.query)
            for id in item.accept {
                XCTAssertNotNil(bank.food(id: id), "\(item.query): \(id) is not in the bank")
            }
        }

        let all = evaluate(eval.queries, in: bank)
        let heldOut = evaluate(eval.queries.filter { $0.heldOut == true }, in: bank)
        let withoutAliases = try FoodBank(
            foods: bank.foods.map { food in
                var food = food
                food.aliases = []
                return food
            },
            dataVersion: bank.dataVersion
        )
        let baseline = evaluate(eval.queries, in: withoutAliases)
        print("search eval, all: \(all.summary)")
        print("search eval, held out: \(heldOut.summary)")
        print("search eval, all without aliases: \(baseline.summary)")
        for miss in all.misses { print("  top-3 miss: \(miss)") }

        XCTAssertGreaterThanOrEqual(all.rate1, eval.floors.top1, "top-1 fell below the pinned floor")
        XCTAssertGreaterThanOrEqual(all.rate3, eval.floors.top3, "top-3 fell below the pinned floor")
        XCTAssertGreaterThanOrEqual(heldOut.rate1, eval.floors.heldOutTop1, "held-out top-1 fell below the pinned floor")
        XCTAssertGreaterThanOrEqual(heldOut.rate3, eval.floors.heldOutTop3, "held-out top-3 fell below the pinned floor")
    }

    func testSearchLatency() throws {
        let queries = try loadEval().queries.map(\.query)
        // Typing simulation: every prefix of every query.
        let typed = queries.flatMap { query in (1...query.count).map { String(query.prefix($0)) } }
        let start = Date()
        for query in typed { _ = bank.search(query, limit: 20) }
        let perQuery = Date().timeIntervalSince(start) / Double(typed.count)
        print(String(format: "search latency: %.2f ms per keystroke over %d typed prefixes", perQuery * 1000, typed.count))
        // Generous bound so slow CI machines and debug builds pass.
        XCTAssertLessThan(perQuery, 0.05)
    }

    func testSharedLoaderReturnsTheBundledBank() async throws {
        let shared = try await FoodBank.shared()
        let again = try await FoodBank.shared()
        XCTAssertEqual(shared.foods.count, bundled.bank.foods.count)
        XCTAssertEqual(shared.dataVersion, again.dataVersion)
    }
}

final class FoodSearchTests: XCTestCase {
    private func makeBank() throws -> FoodBank {
        func food(_ id: String, _ name: String, aliases: [String] = [], source: String = "usda_fdc_fndds") -> Food {
            Food(
                id: id, name: name, aliases: aliases, category: "Test", source: source,
                nutrients: NutrientProfile([.energy: 100, .protein: 1, .carbs: 2, .fat: 3])
            )
        }
        return try FoodBank(foods: [
            food("t:1", "Banana, raw"),
            food("t:2", "Bananas, overripe, raw", source: "usda_fdc_foundation"),
            food("t:3", "Banana split"),
            food("t:4", "Jalapeño peppers, raw"),
            food("t:5", "Coffee, Latte", aliases: ["flat white"]),
            food("t:6", "Coffee, brewed"),
            food("t:7", "Berries, mixed"),
            food("t:8", "Potatoes, baked", source: "usda_fdc_sr_legacy"),
        ], dataVersion: "test")
    }

    func testFoldingTokensAndStems() {
        XCTAssertEqual(FoodSearchText.fold("Jalapeño CRÈME Brûlée"), "jalapeno creme brulee")
        XCTAssertEqual(FoodSearchText.tokens("General Tso's chicken, 2% (fried)"), ["general", "tsos", "chicken", "2", "fried"])
        let pairs = [
            ("berries", "berry"), ("potatoes", "potato"), ("sandwiches", "sandwich"),
            ("cookies", "cookie"), ("eggs", "egg"), ("fries", "fry"), ("hummus", "hummus"),
            ("glass", "glass"), ("tacos", "taco"), ("pies", "pie"),
        ]
        for (plural, singular) in pairs {
            XCTAssertEqual(FoodSearchText.stem(plural), FoodSearchText.stem(singular), plural)
        }
    }

    func testDiacriticsAndCaseDoNotMatter() throws {
        let bank = try makeBank()
        XCTAssertEqual(bank.search("JALAPENO").first?.food.id, "t:4")
        XCTAssertEqual(bank.search("jalapeño pepper").first?.food.id, "t:4")
    }

    func testEveryTermMustMatchAndOnlyTheLastMayBeAPrefix() throws {
        let bank = try makeBank()
        XCTAssertTrue(bank.search("banana sushi").isEmpty)
        XCTAssertTrue(bank.search("").isEmpty)
        XCTAssertTrue(bank.search("  , ").isEmpty)

        // Still typing: the last term is a prefix.
        XCTAssertEqual(Set(bank.search("bana").map(\.food.id)), ["t:1", "t:2", "t:3"])
        XCTAssertEqual(bank.search("coffee lat").first?.food.id, "t:5")
        // A finished word (trailing space) is not a prefix, and earlier terms never are.
        XCTAssertTrue(bank.search("bana ").isEmpty)
        XCTAssertTrue(bank.search("bana split").isEmpty)
    }

    func testRankingPrefersPlainLeadingMatchesAndAliases() throws {
        let bank = try makeBank()
        XCTAssertEqual(bank.search("banana").first?.food.id, "t:1", "plain head match beats a longer name")
        XCTAssertEqual(bank.search("bananas").first?.food.id, "t:1", "plural folds to the same stem")
        let flatWhite = try XCTUnwrap(bank.search("flat white").first)
        XCTAssertEqual(flatWhite.food.id, "t:5")
        XCTAssertEqual(flatWhite.matchedAlias, "flat white")
        XCTAssertEqual(bank.search("baked potato").first?.food.id, "t:8", "word order does not matter")
    }

    func testHistoryRanksLoggedVariantsOfTheNamedFoodAndRemembersTheServing() throws {
        let bank = try makeBank()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let serving = FoodServing(label: "1 cup", quantity: 2, grams: 300)
        let history = FoodSearchHistory([
            .init(foodId: "t:3", count: 4, lastUsed: now.addingTimeInterval(-86_400), lastServing: serving),
            .init(foodId: "t:2", count: 1, lastUsed: now.addingTimeInterval(-30 * 86_400), lastServing: serving),
        ])

        let results = bank.search("banana", history: history, now: now)
        XCTAssertEqual(results.map(\.food.id), ["t:2", "t:1", "t:3"], "A logged banana split is not a banana")
        XCTAssertEqual(results.first?.lastServing, serving)
        XCTAssertNil(results[1].lastServing)

        // History only reorders matches; it never adds foods that do not match.
        XCTAssertFalse(bank.search("coffee", history: history, now: now).contains { $0.food.id == "t:3" })

        XCTAssertEqual(bank.recentFoods(history: history).map(\.food.id), ["t:3", "t:2"])
        XCTAssertEqual(bank.recentFoods(history: history, limit: 1).first?.lastServing, serving)
    }

    func testCustomAndBarcodeHistoryRanksLeadingNameAndBrandPrefixes() throws {
        for source in ["custom", "barcode"] {
            let item = Food(id: "own", name: "Peanut butter crunchy", aliases: ["Meridian Peanut butter crunchy"],
                            category: "custom", source: source, nutrients: NutrientProfile([.energy: 600]), portions: [])
            var other = item
            other.id = "other"
            other.name = "Peanut butter"
            other.aliases = ["Meridian Peanut butter"]
            let bank = try FoodBank(foods: [item, other], dataVersion: "test")
            let now = Date()
            let history = FoodSearchHistory([.init(foodId: item.id, count: 4, lastUsed: now)])
            for term in ["peanut butter", "meridian", "pea", "mer", "meridian pea"] {
                XCTAssertEqual(bank.search(term, history: history, now: now).first?.food.id, item.id, term)
            }
        }
    }

    func testPickerStillRanksLoggedDishesForTheirHeadIngredient() throws {
        let bank = try FoodBank.loadBundled()
        for (query, id) in [("potato", "fdc:2709456"), ("rice", "fdc:2708953"),
                            ("milk", "fdc:170879"), ("yogurt", "fdc:170908")] {
            let history = FoodSearchHistory([.init(foodId: id, count: 4, lastUsed: Date())])
            XCTAssertEqual(bank.search(query, history: history).first?.food.id, id, query)
        }
    }

    func testPersonalRankingSkipsJoinersAndRecognizesRecipePrefixes() throws {
        for (name, category, other, queries) in [
            ("Chicken and rice", "custom", "Chicken rice", ["chicken and rice"]),
            ("The Good Bar", "custom", "Good bar", ["the good bar", "good"]),
            ("Overnight oats", "recipe", "Overnight", ["overnight", "overn"]),
            ("Nuts, hazelnuts or filberts, raw", "Nuts", "Hazelnuts or filberts", ["hazelnuts or filberts"])
        ] {
            let food = Food(id: "logged", name: name, category: category, source: "test",
                            nutrients: NutrientProfile([.energy: 150]), portions: [])
            var competitor = food
            competitor.name = other
            competitor.id = "other"
            let index = try FoodBank(foods: [food, competitor], dataVersion: "test")
            let history = FoodSearchHistory([.init(foodId: food.id, count: 4, lastUsed: Date())])
            for query in queries {
                XCTAssertEqual(index.search(query, history: history).first?.food.id, food.id, query)
            }
        }
    }

    func testLimit() throws {
        let bank = try makeBank()
        XCTAssertEqual(bank.search("raw", limit: 2).count, 2)
        XCTAssertTrue(bank.search("raw", limit: 0).isEmpty)
    }

    func testDuplicateIdsAreRejected() {
        let food = Food(id: "x", name: "X", category: "", source: "", nutrients: NutrientProfile())
        XCTAssertThrowsError(try FoodBank(foods: [food, food], dataVersion: "test"))
    }
}

final class FoodNutrientTests: XCTestCase {
    private let food = Food(
        id: "t:1", name: "Test", category: "Test", source: "test",
        nutrients: NutrientProfile([.energy: 250, .protein: 10, .carbs: 30, .fat: 8.5, .sodium: 400]),
        portions: [FoodPortion(label: "1 cup", grams: 160)]
    )

    func testPortionsAlwaysIncludeHundredGrams() {
        XCTAssertEqual(food.portions, [.hundredGrams, FoodPortion(label: "1 cup", grams: 160)])
    }

    func testNutrientsScaleFromPer100Grams() {
        let half = food.nutrients(grams: 50)
        XCTAssertEqual(half[.energy], 125)
        XCTAssertEqual(half[.fat], 4.25)
        XCTAssertEqual(half[.sodium], 200)
        XCTAssertNil(half[.fiber], "absent stays absent, never zero")

        let cups = food.nutrients(for: food.portions[1], quantity: 1.5)
        XCTAssertEqual(cups[.energy]!, 250 * 2.4, accuracy: 1e-9)
        XCTAssertEqual(FoodBank.nutrients(for: food, grams: 100), food.nutrients)
    }

    func testBridgeToNutritionValues() {
        XCTAssertEqual(food.per100g, NutritionValues(calories: 250, protein: 10, carbs: 30, fat: 8.5))
        XCTAssertEqual(NutritionValues(food.nutrients(grams: 200)), NutritionValues(calories: 500, protein: 20, carbs: 60, fat: 17))
        XCTAssertEqual(NutrientProfile([.protein: 1]).nutritionValues, NutritionValues(calories: 0, protein: 1, carbs: 0, fat: 0))
    }

    func testProfilesAddKnownParts() {
        let sum = NutrientProfile([.energy: 100, .fiber: 2]) + NutrientProfile([.energy: 50, .sodium: 10])
        XCTAssertEqual(sum, NutrientProfile([.energy: 150, .fiber: 2, .sodium: 10]))
    }

    func testFoodRoundTripsThroughJSONWithSpecKeys() throws {
        let data = try JSONEncoder().encode(food)
        let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let nutrients = object["nutrients"] as! [String: Double]
        XCTAssertEqual(nutrients["energy_kcal"], 250)
        XCTAssertEqual(nutrients["sodium_mg"], 400)
        XCTAssertEqual(try JSONDecoder().decode(Food.self, from: data), food)
    }

    func testNutrientProfilePreservesDictionaryWireFormat() throws {
        XCTAssertEqual(String(describing: NutrientKey.energy), "energy")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let decoder = JSONDecoder()
        let keys = NutrientKey.allCases
        for count in 0...keys.count {
            let profile = NutrientProfile(Dictionary(uniqueKeysWithValues: keys.prefix(count).enumerated().map {
                ($0.element, Double($0.offset) * 0.137)
            }))
            var legacy = Dictionary(uniqueKeysWithValues: profile.values.map { ($0.key.rawValue, $0.value) })
            let bytes = try encoder.encode(legacy)
            XCTAssertEqual(try encoder.encode(profile), bytes)
            XCTAssertEqual(try decoder.decode(NutrientProfile.self, from: bytes), profile)
            legacy["future_nutrient_mg"] = 2
            XCTAssertEqual(try decoder.decode(NutrientProfile.self, from: encoder.encode(legacy)), profile)
        }
        let future = Data(#"{"energy_kcal":0,"future_field":{"unit":"mg"}}"#.utf8)
        XCTAssertEqual(try decoder.decode(NutrientProfile.self, from: future), NutrientProfile([.energy: 0]))
    }

    func testNutrientKeysMatchTheSpec() {
        XCTAssertEqual(NutrientKey.allCases.count, 30)
        XCTAssertEqual(NutrientKey.energy.unit, "kcal")
        XCTAssertEqual(NutrientKey.protein.unit, "g")
        XCTAssertEqual(NutrientKey.sodium.unit, "mg")
        XCTAssertEqual(NutrientKey.vitaminA.unit, "mcg")
        XCTAssertEqual(NutrientKey.folate.rawValue, "folate_mcg_dfe")
    }
}

import Foundation
import XCTest
import BakerNutrition
import BakerLedger
@testable import BakerCore

final class LocalMealReaderTests: XCTestCase {
    private static let library = FoodLibrary(bank: try! FoodBank.loadBundled())
    private static let now = SwiftUIDevFixtures.referenceDate
    private struct Fixture: Decodable {
        struct Entry: Decodable {
            struct Item: Decodable { var text: String; var foodId: String?; var grams: Double?; var vague: Bool; var totals: NutritionValues? }
            var sentence: String; var items: [Item]; var totals: NutritionValues
        }
        var meals: [Entry]
    }
    func testSentencesItemsAndTotalsOverRealBank() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "local-meal-totals", withExtension: "json", subdirectory: "Fixtures"))
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        for entry in fixture.meals {
            let draft = LocalMealReader.read(entry.sentence, library: Self.library, now: Self.now)
            XCTAssertEqual(draft.lines.count, entry.items.count, entry.sentence)
            for (line, expected) in zip(draft.lines, entry.items) {
                XCTAssertEqual(line.text, expected.text)
                XCTAssertEqual(line.selection?.food.id, expected.foodId, line.text)
                XCTAssertEqual(line.selection?.grams, expected.grams, line.text)
                XCTAssertEqual(line.isVague, expected.vague, line.text)
                XCTAssertEqual(line.selection?.totals, expected.totals, line.text)
            }
            XCTAssertEqual(draft.totals, entry.totals, entry.sentence)
        }
    }
    func testCommonHouseholdPortionsAndWholeFoods() throws {
        for (text, grams) in [("one bottle of beer", 360.0), ("one fruit smoothie", 324),
                              ("a chocolate chip cookie", 30), ("one tortilla", 28),
                              ("a slice of pepperoni pizza", 124), ("one large slice of pizza", 119),
                              ("3 slices of pizza", 357), ("two pieces of French toast", 130),
                              ("12 oz cola", 372)] {
            let line = try XCTUnwrap(LocalMealReader.read(text, library: Self.library).lines.first)
            XCTAssertEqual(line.selection?.grams, grams, text)
            XCTAssertFalse(line.isVague, text)
        }
        let glasses = LocalMealReader.read("2 glasses of milk", library: Self.library)
        XCTAssertEqual(glasses.selections.first?.grams, 488)
        XCTAssertEqual(glasses.lines.first?.isVague, true)
        for text in ["2 large eggs", "a large egg", "a medium banana", "a medium orange",
                     "a medium peach", "a medium potato", "a medium avocado"] {
            let line = try XCTUnwrap(LocalMealReader.read(text, library: Self.library).lines.first)
            XCTAssertNotNil(line.selection, text)
            XCTAssertFalse(line.needsEstimate, text)
        }
        for (text, name) in [("hot dog on a bun", "hot dog sandwich, on"), ("hamburger on a bun", "hamburger, on"),
                             ("corn on the cob", "kernels on cob")] {
            let lines = probe(text, library: Self.library).lines
            XCTAssertEqual(lines.map(\.text), [text])
            XCTAssertTrue(try XCTUnwrap(lines.first?.selection?.food.name).lowercased().contains(name), text)
        }
    }

    func testNamedSandwichesKeepTheirBreadAndSticksAreNotFoods() throws {
        for (text, id) in [("tuna salad on wheat", "2707036"), ("turkey on wheat", "2706983"),
                           ("egg salad on wheat", "2707281"), ("a blt on wheat", "2706980"),
                           ("pb and j on wheat", "2707556")] {
            XCTAssertTrue(LocalMealReader.readsLikeMeal(text), text)
            let draft = probe(text, library: Self.library)
            XCTAssertEqual(draft.lines.map(\.text), [text], text)
            XCTAssertEqual(draft.selections.map(\.food.id), ["fdc:" + id], text)
        }
        let stick = probe("chicken on a stick", library: Self.library)
        XCTAssertEqual(stick.lines.map(\.text), ["chicken on a stick"])
        XCTAssertFalse(stick.selections.contains { $0.food.name.lowercased().contains("fish") })
        XCTAssertEqual(LocalMealReader.read("a fried egg on toast", library: Self.library).lines.map(\.text),
                       ["a fried egg", "toast"])
    }

    func testOnlyCoffeeAndTeaHaveAnUnflaggedMilkDefault() throws {
        for text in ["a protein shake with milk", "a protein shake with cream", "vodka with orange juice", "whisky with coke", "gin with tonic"] {
            let added = try XCTUnwrap(LocalMealReader.read(text, library: Self.library).lines.last)
            XCTAssertTrue(added.needsEstimate, text)
        }
        for (text, grams) in [("coffee with milk", 30.5), ("black tea with almond milk", 30.5), ("coffee with cream", 30)] {
            let draft = LocalMealReader.read(text, library: Self.library)
            let line = try XCTUnwrap(draft.lines.last)
            XCTAssertFalse(line.needsEstimate, text)
            XCTAssertEqual(line.selection?.grams, grams, text)
        }
        XCTAssertEqual(LocalMealReader.read("one piece of toast", library: Self.library).selections.first?.grams, 25)
    }

    func testReaderKeepsLoggedCustomDishWithJoiningWords() throws {
        let now = Self.now
        let dish = LedgerFood(id: "custom:test", name: "Chicken and rice", source: .user,
                              nutrients: NutrientProfile([.energy: 150]), createdAt: now, updatedAt: now)
        let item = FoodSelection.defaultSelection(of: FoodLibrary.food(dish)).ledgerItem(id: "item")
        let meal = LedgerMeal(id: "lunch", day: LedgerDay.string(for: now), createdAt: now, updatedAt: now,
                              mealType: "lunch", source: "manual", name: dish.name, totals: item.totals,
                              items: [item], provenance: .init(calculator: .device))
        let library = FoodLibrary(bank: Self.library.bank, customFoods: [dish], meals: [meal], now: now)
        XCTAssertEqual(library.search("chicken and rice").first?.food.id, dish.id)
        XCTAssertEqual(LocalMealReader.read("chicken and rice", library: library).selections.map(\.food.id), [dish.id])
    }

    private func probe(_ text: String, library: FoodLibrary) -> LocalMealDraft {
        let draft = LocalMealReader.read(text, library: library)
        if ProcessInfo.processInfo.environment["BAKER_CORPUS_DETAILS"] == "1" {
            let fields = draft.lines.map { line in
                [line.selection?.food.name ?? "-", String(line.selection?.grams ?? 0), String(line.needsEstimate)].joined(separator: "|")
            }
            print((["PROBE", text] + fields).joined(separator: "\t"))
        }
        return draft
    }

    func testSandwichFillingsAndBreadSides() throws {
        for text in ["avocado on wheat", "hummus on wheat", "cream cheese on wheat", "jam on wheat",
                     "turkey on wheat bread", "butter on wheat", "avocado on rye",
                     "avocado on white", "avocado on sourdough", "avocado on multigrain", "avocado on whole wheat"] {
            let draft = probe(text, library: Self.library)
            XCTAssertEqual(draft.lines.count, 2, text)
            XCTAssertNotNil(draft.lines.first?.selection, text)
            XCTAssertTrue(draft.lines.last?.selection?.food.name.lowercased().contains("bread") == true, text)
            XCTAssertEqual(draft.lines.last?.isVague, true, text)
        }
        let counted = probe("avocado on 2 slices of wheat bread", library: Self.library)
        XCTAssertEqual(counted.lines.last?.needsEstimate, false)
        let cheese = probe("cheese on wheat", library: Self.library)
        XCTAssertEqual(cheese.lines.count, 1)
        XCTAssertTrue(try XCTUnwrap(cheese.selections.first).food.name.hasPrefix("Cheese sandwich,"))
        let egg = probe("an egg on wheat", library: Self.library)
        XCTAssertEqual(egg.selections.map(\.food.id), ["fdc:2707311"])
        let ham = probe("ham and cheese on wheat", library: Self.library)
        XCTAssertEqual(ham.selections.map(\.food.id), ["fdc:2706967"])
        for text in ["chicken on rice", "eggs on toast", "avocado on toast", "beans on toast",
                     "steak on a salad", "cheese on crackers", "a fried egg on toast"] {
            XCTAssertEqual(probe(text, library: Self.library).selections.count, 2, text)
        }
    }

    func testCoffeeAdditionsAndWholeWordCorn() throws {
        for text in ["coffee with creamer", "coffee with half and half"] {
            let draft = probe(text, library: Self.library)
            XCTAssertEqual(draft.lines.count, 2, text)
            XCTAssertNil(draft.gap, text)
            let addition = try XCTUnwrap(draft.selections.last)
            XCTAssertTrue(addition.food.name.lowercased().contains("cream"), text)
            XCTAssertEqual(addition.portion.label, "1 fl oz", text)
        }
        let corn = probe("corn", library: Self.library)
        let name = try XCTUnwrap(corn.selections.first?.food.name).lowercased()
        XCTAssertEqual(FoodSearchText.tokens(name).first, "corn")
        XCTAssertEqual(probe("corn on the cob", library: Self.library).lines.count, 1)
    }

    func testLoggedVariantsAndIngredientAbbreviations() throws {
        for (text, id) in [("milk", "fdc:2705386"), ("rice", "fdc:2708409"),
                           ("chicken breast", "fdc:2705968"), ("150 g greek yogurt", "fdc:330137"),
                           ("a banana", "fdc:1105073"), ("2 tablespoons of guac", "fdc:2709307")] {
            let library = try libraryWithHistory(id)
            if !LocalMealReader.readsLikeMeal(text) {
                XCTAssertEqual(library.search(text, limit: 1).first?.food.id, id, text)
            }
            XCTAssertEqual(LocalMealReader.read(text, library: library).selections.first?.food.id, id, text)
        }
    }

    private func libraryWithHistory(_ id: String) throws -> FoodLibrary {
        let bank = Self.library.bank
        let food = try XCTUnwrap(bank.food(id: id))
        let item = FoodSelection.defaultSelection(of: food).ledgerItem(id: id)
        let meals = (1...4).map { day in
            let when = Self.now.addingTimeInterval(-Double(day) * 86400)
            return LedgerMeal(id: String(day), day: LedgerDay.string(for: when), createdAt: when, updatedAt: when,
                              mealType: "lunch", source: "manual", name: food.name, totals: item.totals,
                              items: [item], provenance: .init(calculator: .device))
        }
        return FoodLibrary(bank: bank, meals: meals, now: Self.now)
    }

    func testWholeEggsAndLoggedPreparations() throws {
        let whites = try libraryWithHistory("fdc:2707169")
        for text in ["2 eggs", "2 eggs, toast with butter, coffee with milk"] {
            let draft = probe(text, library: whites)
            let egg = try XCTUnwrap(draft.selections.first)
            XCTAssertEqual(egg.food.id, "fdc:2707152")
            XCTAssertEqual(egg.grams, 100)
            XCTAssertEqual(egg.totals.calories, 143)
            XCTAssertNil(draft.gap)
        }
        for (text, id) in [("chicken", "fdc:2705935"), ("2 eggs", "fdc:2707154"), ("2 eggs", "fdc:2707155"),
                           ("coffee with milk", "fdc:2705388"), ("oats", "fdc:2346396"), ("oats", "fdc:2346397"),
                           ("butter", "fdc:173410"), ("2 eggs", "fdc:172187"), ("chicken", "fdc:2705938")] {
            let draft = probe(text, library: try libraryWithHistory(id))
            XCTAssertEqual(draft.selections.last?.food.id, id, text)
        }
    }

    func testSeparateFillingsOnBreadAndNamedSandwiches() {
        for (text, expected) in [
            ("bacon and egg on wheat", [2705885, 2707311]), ("ham and cheese on rye", [2705878, 2705704, 2707755]),
            ("peanut butter and honey on wheat", [2707537, 2710281, 2707709]),
            ("chicken and cheese on wheat", [2705932, 2705798]), ("tomato and cheese on wheat", [2709719, 2705798]),
            ("bacon and cheese on white", [2705885, 2705797]), ("sausage and egg on white", [2706190, 2707307]),
            ("salad and cheese on wheat", [2709822, 2705798]), ("coffee and turkey on wheat", [2710375, 2706983]),
            ("a banana and avocado on wheat", [2709224, 2709223, 2707709]),
            ("ham and cheese on wheat", [2706967]), ("turkey and cheese on wheat", [2706984]),
            ("egg and cheese on wheat", [2707312]), ("pb and j on wheat", [2707556])
        ] {
            let draft = probe(text, library: Self.library)
            XCTAssertEqual(draft.lines.map { $0.selection?.food.id }, expected.map { "fdc:\($0)" }, text)
            let separateBread = expected.count == 3
            XCTAssertEqual(draft.lines.filter(\.needsEstimate).count, separateBread ? 1 : 0, text)
            XCTAssertEqual(draft.lines.last?.needsEstimate, separateBread, text)
        }
    }

    func testFriedRiceHistoryAndPlainVariants() throws {
        let fried = try libraryWithHistory("fdc:2708952")
        for (text, grams) in [("rice", 163.0), ("100 g rice", 100.0), ("rice and beans", 163.0)] {
            let draft = probe(text, library: fried)
            XCTAssertEqual(draft.selections.first?.food.id, "fdc:2708403", text)
            XCTAssertEqual(draft.selections.first?.grams, grams, text)
        }
        for (text, id) in [("fried rice", "fdc:2708952"), ("milk", "fdc:2705388"),
                           ("milk", "fdc:2705385"), ("rice", "fdc:2708409")] {
            XCTAssertEqual(probe(text, library: try libraryWithHistory(id)).selections.first?.food.id, id)
        }
    }

    func testDishAbbreviationsAndWholeIngredients() {
        for (text, id) in [("chicken parm", "fdc:2706442"), ("veal parm", "fdc:2706417")] {
            let draft = probe(text, library: Self.library)
            XCTAssertEqual(draft.selections.first?.food.id, id, text)
            XCTAssertNil(draft.gap, text)
        }
        let burger = probe("cheeseburg", library: Self.library)
        XCTAssertTrue(burger.selections.first?.food.name.lowercased().contains("cheeseburger") == true)
        let corn = probe("corn", library: Self.library)
        XCTAssertEqual(corn.selections.first?.food.name, "Corn, raw")
        XCTAssertTrue(probe("boneless", library: Self.library).selections.isEmpty)
    }

    func testPrefixRetryRequiresAnUnfinishedWord() {
        for text in ["pot", "rice with tamari",
                     "mac", "brown", "smooth", "can", "smoke", "c", "co"] {
            let draft = probe(text, library: Self.library)
            XCTAssertNil(draft.lines.last?.selection, text)
            XCTAssertEqual(draft.lines.last?.needsEstimate, true, text)
        }
        for (text, name) in [("chicken parm", "parmigiana"), ("veal parm", "parmigiana"), ("cheeseburg", "cheeseburger"),
                             ("avo", "avocado"), ("mozz", "mozzarella"), ("parm", "parmesan"), ("choc", "chocolate"),
                             ("brocc", "broccoli"), ("corn", "corn, raw")] {
            let draft = probe(text, library: Self.library)
            XCTAssertTrue(draft.selections.first?.food.name.lowercased().contains(name) == true, text)
            XCTAssertNil(draft.gap, text)
        }
    }

    func testCountBeforeJoinedSandwichFillings() {
        for text in ["2 ham and cheese on wheat", "2 ham & cheese on wheat"] {
            let draft = probe(text, library: Self.library)
            XCTAssertEqual(draft.selections.map(\.food.id), ["fdc:2706967"], text)
            XCTAssertEqual(draft.selections.first?.quantity, 2, text)
            XCTAssertNil(draft.gap, text)
        }
        let eggs = probe("2 eggs on wheat", library: Self.library)
        XCTAssertEqual(eggs.selections.map(\.food.id), ["fdc:2707152", "fdc:2707709"])
        XCTAssertEqual(eggs.selections.first?.grams, 100)
        XCTAssertEqual(eggs.lines.last?.needsEstimate, true)
    }

    func testUnitBeforeJoinedFillingsMeasuresTheFirstFilling() {
        for (text, id, grams) in [("2 slices of ham and cheese on wheat", "fdc:2705878", 120.0),
                                  ("2 oz turkey and cheese on wheat", "fdc:2706104", 56.7)] {
            let draft = probe(text, library: Self.library)
            XCTAssertEqual(draft.lines.count, 2, text)
            XCTAssertEqual(draft.lines.first?.selection?.food.id, id, text)
            XCTAssertEqual(draft.lines.first?.selection?.grams, grams, text)
        }
    }

    func testPeanutButterShorthandAndNamedSandwiches() {
        for (text, id) in [("toast with pb", "fdc:2707599"), ("apple with pb", "fdc:2709215"),
                           ("oatmeal with pb", "fdc:2708380")] {
            let draft = probe(text, library: Self.library)
            XCTAssertEqual(draft.selections.map(\.food.id), [id, "fdc:2707537"], text)
            XCTAssertNil(draft.gap, text)
        }
        let wheat = probe("pb on wheat", library: Self.library)
        XCTAssertEqual(wheat.selections.map(\.food.id), ["fdc:2707537", "fdc:2707709"])
        XCTAssertEqual(wheat.gap?.text, "wheat")
        for text in ["a pb", "1 pb", "2 tbsp pb"] {
            let draft = probe(text, library: Self.library)
            XCTAssertEqual(draft.selections.map(\.food.id), ["fdc:2707537"], text)
            XCTAssertNil(draft.gap, text)
            if text == "2 tbsp pb" { XCTAssertEqual(draft.selections.first?.grams, 32) }
        }
        for text in ["pb and j", "pb&j"] {
            let draft = probe(text, library: Self.library)
            XCTAssertEqual(draft.selections.map(\.food.id), ["fdc:2707554"], text)
            XCTAssertEqual(draft.selections.first?.grams, 112, text)
        }
    }

    func testSingleIngredientCompletions() {
        for (text, id) in [("chees", "fdc:2705704"), ("spag", "fdc:2708357"), ("pickle", "fdc:2710097"),
                           ("coco", "fdc:2707500"), ("spa", "fdc:2708357")] {
            let draft = probe(text, library: Self.library)
            XCTAssertEqual(draft.selections.map(\.food.id), [id], text)
            XCTAssertNil(draft.gap, text)
        }
    }

    func testFriedPickleHistoryRequiresAnExplicitFriedPreparation() throws {
        let library = try libraryWithHistory("fdc:2710098")
        XCTAssertEqual(probe("pickle", library: library).selections.map(\.food.id), ["fdc:2710097"])
        XCTAssertEqual(probe("fried pickles", library: library).selections.map(\.food.id), ["fdc:2710098"])
    }

    func testNamedGrilledCheeseIncludesItsBread() {
        let draft = probe("2 grilled cheese on white", library: Self.library)
        XCTAssertEqual(draft.lines.count, 1)
        XCTAssertTrue(draft.selections.first?.food.name.hasPrefix("Grilled cheese sandwich") == true)
        XCTAssertTrue(draft.selections.first?.food.name.contains("on white bread") == true)
        XCTAssertEqual(draft.selections.first?.grams, 232)
        XCTAssertNil(draft.gap)
    }

    func testSourdoughKeepsTheLoggedCustomSlice() {
        let bread = LedgerFood(id: "custom:sourdough", name: "Sourdough bread", source: .user,
                              nutrients: NutrientProfile([.energy: 250]), portions: [FoodPortion(label: "1 slice", grams: 50)],
                              createdAt: Self.now, updatedAt: Self.now)
        let item = FoodSelection.defaultSelection(of: FoodLibrary.food(bread)).ledgerItem(id: "slice")
        let meal = LedgerMeal(id: "lunch", day: LedgerDay.string(for: Self.now), createdAt: Self.now, updatedAt: Self.now,
                              mealType: "lunch", source: "manual", name: bread.name, totals: item.totals,
                              items: [item], provenance: .init(calculator: .device))
        let library = FoodLibrary(bank: Self.library.bank, customFoods: [bread], meals: [meal], now: Self.now)
        for text in ["avocado on 1 slice of sourdough", "sourdough bread"] {
            let draft = probe(text, library: library)
            XCTAssertEqual(draft.selections.last?.food.id, bread.id, text)
            XCTAssertEqual(draft.selections.last?.grams, 50, text)
            XCTAssertNil(draft.gap, text)
        }
    }

    func testSourdoughBankSlices() {
        for (text, grams, review) in [("sourdough", 64.0, false), ("sourdough toast", 64.0, false),
                                      ("2 slices of sourdough", 128.0, false), ("1 large slice of sourdough", 96.0, false),
                                      ("avocado on sourdough", 64.0, true)] {
            let line = probe(text, library: Self.library).lines.last
            XCTAssertEqual(line?.selection?.food.id, "fdc:2707610", text)
            XCTAssertEqual(line?.selection?.grams, grams, text)
            XCTAssertEqual(line?.needsEstimate, review, text)
        }
    }

    func testFillingCountsAndBreadPortions() {
        let counted = probe("2 eggs on wheat", library: Self.library)
        XCTAssertEqual(counted.lines.count, 2)
        XCTAssertEqual(counted.selections.first?.food.id, "fdc:2707152")
        XCTAssertEqual(counted.selections.first?.grams, 100)
        XCTAssertEqual(counted.lines.last?.needsEstimate, true)
        let single = probe("1 egg on wheat", library: Self.library)
        XCTAssertEqual(single.selections.first?.grams, 50)
        XCTAssertEqual(single.lines.last?.needsEstimate, true)
        let blts = probe("2 BLTs on wheat", library: Self.library)
        XCTAssertEqual(blts.lines.count, 1)
        XCTAssertTrue(blts.selections.first?.food.name.lowercased().contains("sandwich on wheat") == true)
        for (text, grams) in [("an egg on wheat", 115.0), ("2 egg sandwiches on wheat", 230.0)] {
            let draft = probe(text, library: Self.library)
            XCTAssertEqual(draft.selections.map(\.food.id), ["fdc:2707311"])
            XCTAssertEqual(draft.selections.first?.grams, grams)
            XCTAssertNil(draft.gap)
        }
        for (text, grams, review, label) in [
            ("avocado on rye", 32.0, true, "1 medium or regular slice"), ("avocado on sourdough", 64.0, true, "1 medium or regular slice"),
            ("avocado on 1 slice of sourdough", 64.0, false, "1 medium or regular slice"),
            ("avocado on 2 slices of wheat bread", 48.0, false, "1 small or thin/very thin slice")
        ] {
            let line = probe(text, library: Self.library).lines.last
            if text.contains("sourdough") { XCTAssertEqual(line?.selection?.food.id, "fdc:2707610", text) }
            XCTAssertEqual(line?.selection?.grams, grams, text)
            XCTAssertEqual(line?.selection?.portion.label, label, text)
            XCTAssertEqual(line?.needsEstimate, review, text)
        }
    }

    func testMealDetectionAndExplicitUnitCounts() {
        for text in ["2 eggs", "a banana", "one egg", "half an avocado", "banana, coffee", "rice with chicken", "rice & chicken", "some rice"] { XCTAssertTrue(LocalMealReader.readsLikeMeal(text), text) }
        for text in ["", "ryce", "olive oil", "scrambled eggs"] { XCTAssertFalse(LocalMealReader.readsLikeMeal(text), text) }
        let draft = LocalMealReader.read("2 tbsp of olive oil & half a cup of rice", library: Self.library, now: Self.now)
        XCTAssertEqual(draft.lines.map { $0.selection?.grams }, [28, 81.5])
        XCTAssertTrue(draft.canAdd)
        for text in ["a plate of rice", "a handful of rice", "a pinch of salt", "some rice"] {
            XCTAssertTrue(LocalMealReader.read(text, library: Self.library).lines.first?.isVague == true, text)
        }
    }
    func testHouseholdCountsUseTheAmountInThePortionLabel() throws {
        let nutrients = NutrientProfile([.energy: 100, .protein: 0, .carbs: 25, .fat: 0])
        let foods = [
            Food(id: "test:toast", name: "Toast", category: "test", source: "test", nutrients: nutrients, portions: [FoodPortion(label: "2 slices", grams: 50)]),
            Food(id: "test:cereal", name: "Cereal", category: "test", source: "test", nutrients: nutrients, portions: [FoodPortion(label: "1/4 cup", grams: 20)]),
            Food(id: "test:chicken", name: "Chicken", category: "test", source: "test", nutrients: nutrients, portions: [FoodPortion(label: "1/2 chicken", grams: 300)])
        ]
        let library = FoodLibrary(bank: try FoodBank(foods: foods, dataVersion: "test"))
        let draft = LocalMealReader.read("2 slices of toast and half a cup of cereal", library: library)
        XCTAssertEqual(draft.lines.map { $0.selection?.grams }, [50, 40])
        XCTAssertEqual(draft.totals.calories, 90)
        XCTAssertEqual(LocalMealReader.read("2 chicken", library: library).selections.first?.grams, 1200)
        XCTAssertEqual(LocalMealReader.read("some chicken", library: library).selections.first?.grams, 300)
    }

    func testMassAndVolumeUseTheFoodDensityAndParseMixedCounts() throws {
        let paste = Food(id: "test:paste", name: "Sesame paste", category: "test", source: "test",
                         nutrients: NutrientProfile([.energy: 500]),
                         portions: [FoodPortion(label: "1 1/2 tablespoons", grams: 27)])
        let library = FoodLibrary(bank: try FoodBank(foods: [paste], dataVersion: "test"))
        for (text, grams) in [("15ml sesame paste", 18.0), ("1½ tsp sesame paste", 9),
                              ("one and a half tablespoons of sesame paste", 27), ("35g sesame paste", 35)] {
            XCTAssertTrue(LocalMealReader.readsLikeMeal(text), text)
            let lines = LocalMealReader.read(text, library: library).lines
            XCTAssertEqual(lines.count, 1)
            XCTAssertEqual(lines.first?.selection?.grams, grams, text)
            XCTAssertEqual(lines.first?.isVague, false, text)
        }
    }

    func testMissingVolumeNeedsConfirmationWithoutMultiplyingAnUnrelatedServing() throws {
        let bar = Food(id: "test:bar", name: "Apricot bar", category: "test", source: "test",
                       nutrients: NutrientProfile([.energy: 350]),
                       portions: [FoodPortion(label: "1 bar", grams: 35)])
        let library = FoodLibrary(bank: try FoodBank(foods: [bar], dataVersion: "test"))
        let line = try XCTUnwrap(LocalMealReader.read("200 ml of apricot bar", library: library).lines.first)
        XCTAssertEqual(line.selection?.grams, 35)
        XCTAssertTrue(line.needsEstimate)
    }

    func testCompoundDishKeepsItsTextAndSeparatelyMeasuredSides() {
        let draft = LocalMealReader.read("1 cup of mac and cheese with 2 tsp of olive oil", library: Self.library)
        XCTAssertEqual(draft.lines.map(\.text), ["1 cup of mac and cheese", "2 tsp of olive oil"])
        XCTAssertEqual(draft.selections.map(\.food.id), ["fdc:2708811", "fdc:2710186"])
        XCTAssertEqual(draft.selections.map(\.grams), [230, 9.3])
        XCTAssertEqual(LocalMealReader.read("six almonds", library: Self.library).selections.first?.grams, 7.2)
    }

    func testGapRequestContainsOnlyGapAndFreeFormRetainsWholeText() throws {
        let text = "a bowl of oatmeal with honey and a banana"
        let draft = LocalMealReader.read(text, library: Self.library)
        XCTAssertEqual(draft.estimatePart(originalText: text)?.text, "a bowl of oatmeal")
        XCTAssertEqual(draft.selections.count, 3)
        let unknown = "a very long rambling description of xyzzy with zzzquux"
        let unmatched = LocalMealReader.read(unknown, library: Self.library)
        XCTAssertFalse(unmatched.canAdd)
        XCTAssertEqual(unmatched.estimatePart(originalText: unknown)?.text, unknown)
        XCTAssertEqual(unmatched.estimatePart(originalText: unknown)?.id, "unmatched-draft")
    }
}

@MainActor
final class LocalMealDraftModelTests: XCTestCase {
    private struct Failure: Error {}
    func testLoggedGreekYogurtCannotReplaceMilkOrSilentlySaveAnUncertainIngredient() async throws {
        let bank = try await FoodBank.shared()
        let now = SwiftUIDevFixtures.referenceDate
        let yogurt = try XCTUnwrap(bank.food(id: "fdc:2705422"))
        let item = FoodSelection.defaultSelection(of: yogurt).ledgerItem(id: "breakfast-yogurt")
        let meal = LedgerMeal(id: "breakfast", day: LedgerDay.string(for: now), createdAt: now, updatedAt: now,
                              mealType: "breakfast", source: "manual", name: yogurt.name, totals: item.totals,
                              items: [item], provenance: .init(calculator: .device))
        let library = FoodLibrary(bank: bank, meals: [meal], now: now)
        let model = FoodLogModel(loadLibrary: { library }, saveMeal: { _, _ in throw Failure() })
        await model.load()
        model.readDescription("2 eggs, toast with butter, coffee with milk")
        let milk = try XCTUnwrap(model.localDraft?.lines.last)
        XCTAssertEqual(milk.selection?.food.id, "fdc:2705384")
        XCTAssertEqual(milk.selection?.grams, 30.5)
        XCTAssertFalse(milk.needsEstimate)
        XCTAssertTrue(model.canSaveDraft)
        model.replaceDraftLine(id: milk.id, selection: try XCTUnwrap(milk.selection))
        XCTAssertTrue(model.canSaveDraft)

        model.readDescription("coffee with boneless")
        let uncertain = try XCTUnwrap(model.localDraft?.lines.last)
        XCTAssertEqual(uncertain.text, "boneless")
        XCTAssertNil(uncertain.selection, "A modifier does not identify a food")
        XCTAssertTrue(uncertain.needsEstimate)
        XCTAssertFalse(model.canSaveDraft)
        XCTAssertFalse(model.addDraft())
    }

    func testDirectDraftSaveAndRetryPreserveReviewedPerception() async throws {
        let library = FoodLibrary(bank: try await FoodBank.shared())
        var plainCalls = 0
        var reviewed: [[ScanReviewItem]] = []
        var ids: [String] = []
        var fail = true
        let model = FoodLogModel(loadLibrary: { library }, saveReviewedMeal: { items, analysis, id in
            reviewed.append(items); ids.append(id)
            XCTAssertEqual(analysis.text, "a bowl of oatmeal")
            if fail { throw Failure() }
            return Meal(id: id, userId: "local", dailyLogId: "2026-10-10", mealType: .snack, name: "x", totals: NutritionTotals(calories: 0, protein: 0, carbs: 0, fat: 0), portionDescription: "", source: .ai, createdAt: "2026-10-10T08:00:00Z")
        }, saveMeal: { _, _ in plainCalls += 1; throw Failure() })
        await model.load()
        model.readDescription("a bowl of oatmeal with honey and a banana")
        XCTAssertEqual(plainCalls, 0, "Typing invokes only the library")
        XCTAssertTrue(reviewed.isEmpty)
        let gap = try XCTUnwrap(model.localDraft?.gap)
        XCTAssertTrue(model.beginEstimate(gap))
        model.query = "banana, coffee"
        XCTAssertEqual(model.query, "a bowl of oatmeal with honey and a banana", "A pending review cannot overwrite a different draft")
        XCTAssertFalse(model.canSave)
        var analysis = ScanDevFixtures.describeAnalysis()
        analysis.text = gap.text
        analysis.items = [PerceivedItem(description: "oatmeal", grams: 180, confidence: 0.8)]
        let items = ScanReviewMatcher.items(for: analysis.items, library: library)
        var unrelated = analysis; unrelated.text = "banana"
        model.acceptEstimate(items, analysis: unrelated, replacing: gap.id)
        XCTAssertTrue(model.isEstimating, "A reply for a different part cannot replace the draft")
        model.acceptEstimate(items, analysis: analysis, replacing: gap.id)
        XCTAssertNil(model.localDraft?.gap)
        XCTAssertEqual(model.draftReviewedCount, 1)
        XCTAssertTrue(model.canSaveDraft)
        let firstSave = await model.saveDraft()
        XCTAssertNil(firstSave)
        XCTAssertEqual(model.localDraft?.selections.count, 3)
        XCTAssertEqual(model.localDraft?.selections.first?.grams, 180)
        XCTAssertTrue(model.basket.isEmpty)
        model.query = "banana, coffee"
        XCTAssertFalse(model.addDraft())
        XCTAssertEqual(model.query, "a bowl of oatmeal with honey and a banana")
        fail = false
        let saved = await model.saveDraft()
        XCTAssertNotNil(saved)
        XCTAssertEqual(reviewed.count, 2)
        XCTAssertEqual(reviewed[0], reviewed[1])
        XCTAssertEqual(ids[0], ids[1])
        XCTAssertEqual(reviewed[0].compactMap(\.perceived), analysis.items)
        XCTAssertEqual(reviewed[0].dropFirst().compactMap(\.perceived), [])
        XCTAssertEqual(plainCalls, 0)
    }
    func testReviewedGapJoinsLocalFoodsAndRetryPreservesPerception() async throws {
        let library = FoodLibrary(bank: try await FoodBank.shared())
        var plainCalls = 0
        var reviewed: [[ScanReviewItem]] = []
        var ids: [String] = []
        var fail = true
        let model = FoodLogModel(loadLibrary: { library }, saveReviewedMeal: { items, analysis, id in
            reviewed.append(items); ids.append(id)
            XCTAssertEqual(analysis.text, "a bowl of oatmeal")
            if fail { throw Failure() }
            return Meal(id: id, userId: "local", dailyLogId: "2026-10-10", mealType: .snack, name: "x", totals: NutritionTotals(calories: 0, protein: 0, carbs: 0, fat: 0), portionDescription: "", source: .ai, createdAt: "2026-10-10T08:00:00Z")
        }, saveMeal: { _, _ in plainCalls += 1; throw Failure() })
        await model.load()
        model.readDescription("a bowl of oatmeal with honey and a banana")
        XCTAssertEqual(plainCalls, 0, "Typing invokes only the library")
        XCTAssertTrue(reviewed.isEmpty)
        let gap = try XCTUnwrap(model.localDraft?.gap)
        XCTAssertTrue(model.beginEstimate(gap))
        model.query = "banana, coffee"
        XCTAssertEqual(model.query, "a bowl of oatmeal with honey and a banana", "A pending review cannot overwrite a different draft")
        XCTAssertFalse(model.canSave)
        var analysis = ScanDevFixtures.describeAnalysis()
        analysis.text = gap.text
        analysis.items = [PerceivedItem(description: "oatmeal", grams: 180, confidence: 0.8)]
        let items = ScanReviewMatcher.items(for: analysis.items, library: library)
        var unrelated = analysis; unrelated.text = "banana"
        model.acceptEstimate(items, analysis: unrelated, replacing: gap.id)
        XCTAssertTrue(model.isEstimating, "A reply for a different part cannot replace the draft")
        model.acceptEstimate(items, analysis: analysis, replacing: gap.id)
        XCTAssertNil(model.localDraft?.gap)
        XCTAssertEqual(model.draftReviewedCount, 1)
        model.addDraft()
        XCTAssertEqual(model.basket.count, 3)
        XCTAssertEqual(model.basket.first?.grams, 180)
        XCTAssertTrue(model.query.isEmpty)
        let firstSave = await model.save()
        XCTAssertNil(firstSave)
        model.remove(id: model.basket[0].id)
        model.query = "banana, coffee"; model.addDraft()
        XCTAssertEqual(model.basket.count, 3, "Uncertain saves freeze all basket changes")
        fail = false
        let saved = await model.save()
        XCTAssertNotNil(saved)
        XCTAssertEqual(reviewed.count, 2)
        XCTAssertEqual(reviewed[0], reviewed[1])
        XCTAssertEqual(ids[0], ids[1])
        XCTAssertEqual(reviewed[0].compactMap(\.perceived), analysis.items)
        XCTAssertEqual(reviewed[0].dropFirst().compactMap(\.perceived), [])
        XCTAssertEqual(plainCalls, 0)
    }
    func testUnmatchedCannotDisappearAndLocalGuessCanBeEdited() async throws {
        let library = FoodLibrary(bank: try await FoodBank.shared())
        let model = FoodLogModel(loadLibrary: { library }, saveMeal: { _, _ in throw Failure() })
        await model.load()
        XCTAssertFalse(model.hasDraft)
        model.readDescription("banana, xyzzy")
        XCTAssertTrue(model.hasDraft)
        model.addDraft()
        XCTAssertTrue(model.basket.isEmpty)
        let unmatched = try XCTUnwrap(model.localDraft?.gap)
        model.removeDraftLine(id: unmatched.id)
        model.addDraft()
        XCTAssertEqual(model.basket.count, 1)
        model.readDescription("some rice")
        let line = try XCTUnwrap(model.localDraft?.lines.first)
        var selection = try XCTUnwrap(line.selection); selection.quantity = 2
        model.replaceDraftLine(id: line.id, selection: selection)
        XCTAssertNil(model.localDraft?.gap)
        XCTAssertEqual(model.localDraft?.selections.first?.grams, 326)
    }
    func testMixedDraftPersistsDeviceNumbersAndOnlyReviewedPerception() async throws {
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/baker-work/mixed-draft-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let bank = try await FoodBank.shared()
        let ledger = LocalLedger(directory: directory)
        let now = SwiftUIDevFixtures.referenceDate
        let service = FoodBankMealService(ledger: ledger, bank: { bank }, now: { now })
        let model = FoodLogModel(service: service, day: "2026-10-14", loggedAt: now)
        await model.load()
        model.readDescription("a bowl of oatmeal with honey and a banana")
        let gap = try XCTUnwrap(model.localDraft?.gap)
        XCTAssertTrue(model.beginEstimate(gap))
        var analysis = ScanDevFixtures.describeAnalysis()
        analysis.text = gap.text
        analysis.items = [PerceivedItem(description: "oatmeal", grams: 180, confidence: 0.8)]
        let reviewed = ScanReviewMatcher.items(for: analysis.items, library: FoodLibrary(bank: bank))
        model.acceptEstimate(reviewed, analysis: analysis, replacing: gap.id)
        let total = try XCTUnwrap(model.localDraft?.totals)
        model.selectMinutesAgo(30)
        model.selectDay("2026-10-12")
        XCTAssertTrue(model.addDraft())
        let saved = await model.save()
        XCTAssertNotNil(saved)
        let document = await (try ledger.open()).snapshot()
        let meal = try XCTUnwrap(document.meals.first)
        XCTAssertEqual(meal.day, "2026-10-12")
        XCTAssertEqual(LedgerDay.string(for: meal.createdAt), meal.day)
        XCTAssertEqual(meal.createdAt, model.loggedAt)
        XCTAssertEqual(meal.items.count, 3)
        XCTAssertEqual(meal.totals, total)
        XCTAssertEqual(meal.items.compactMap(\.perceived), analysis.items)
        XCTAssertEqual(meal.provenance.calculator, .device)
        for item in meal.items {
            let food = try XCTUnwrap(bank.food(id: item.foodId ?? ""))
            XCTAssertEqual(item.per100g, food.per100g)
            XCTAssertEqual(item.totals, LedgerMealItem.totals(per100g: food.per100g, grams: item.grams))
        }
    }

    func testLibraryReloadPreservesReviewedDraftAndCreationResolvesUnknownPart() async throws {
        let bank = try await FoodBank.shared()
        var library = FoodLibrary(bank: bank)
        let model = FoodLogModel(loadLibrary: { library }, saveReviewedMeal: { _, _, _ in throw Failure() }, saveMeal: { _, _ in throw Failure() })
        await model.load()
        model.readDescription("some rice, xyzzy")
        let gap = try XCTUnwrap(model.localDraft?.gap)
        XCTAssertTrue(model.beginEstimate(gap))
        var analysis = ScanDevFixtures.describeAnalysis()
        analysis.text = gap.text
        analysis.items = [PerceivedItem(description: "rice", grams: 120, confidence: 0.8)]
        model.acceptEstimate(ScanReviewMatcher.items(for: analysis.items, library: library), analysis: analysis, replacing: gap.id)
        let before = model.localDraft
        let custom = LedgerFood(id: "custom:xyzzy", name: "Xyzzy", source: .user,
            nutrients: NutrientProfile([.energy: 100, .protein: 0, .carbs: 25, .fat: 0]),
            portions: [FoodPortion(label: "1 serving", grams: 40)], createdAt: Date(), updatedAt: Date())
        library = FoodLibrary(bank: bank, customFoods: [custom])
        await model.reload()
        XCTAssertEqual(model.localDraft, before, "A barcode or created food must not reset reviewed amounts")
        XCTAssertEqual(model.draftReviewedCount, 1)
        let food = try XCTUnwrap(model.food(id: custom.id))
        let choice = try XCTUnwrap(model.draftChoice(for: food))
        XCTAssertEqual(choice.grams, 40)
        model.replaceDraftLine(id: choice.id, selection: choice)
        XCTAssertTrue(model.localDraft?.canAdd == true)
        model.addDraft()
        XCTAssertEqual(model.basket.count, 2)
        XCTAssertEqual(model.basket.first?.grams, 120)
    }
    func testBasketCannotSaveAndDiscardAnUnaddedDraft() async throws {
        let library = FoodLibrary(bank: try await FoodBank.shared())
        var saves = 0
        let model = FoodLogModel(loadLibrary: { library }, saveMeal: { _, _ in saves += 1; throw Failure() })
        await model.load()
        model.add(try XCTUnwrap(model.topMatch("banana")))
        XCTAssertTrue(model.canSave)
        model.readDescription("banana, coffee")
        XCTAssertFalse(model.canSave)
        let attempted = await model.save()
        XCTAssertNil(attempted)
        XCTAssertEqual(saves, 0)
        for id in model.localDraft?.lines.map(\.id) ?? [] { model.removeDraftLine(id: id) }
        XCTAssertNil(model.localDraft)
        XCTAssertTrue(model.canSave)
    }

}

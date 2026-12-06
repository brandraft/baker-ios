import Foundation
import BakerLedger
import BakerNutrition

/// One line of a meal being built: `quantity` × `portion` of `food`. Numbers come from the
/// food's per-100 g values, rounded the way the diary rounds, so what the picker shows is what
/// the diary saves.
public struct FoodSelection: Equatable, Identifiable, Sendable {
    public static let maximumGrams = ManualNutritionInput.correctionGramsLimit

    public var id: String
    public var food: Food
    public var portion: FoodPortion
    public var quantity: Double

    public init(id: String = UUID().uuidString.lowercased(), food: Food, portion: FoodPortion, quantity: Double) {
        self.id = id
        self.food = food
        self.portion = portion
        self.quantity = quantity
    }

    public init(repeating item: LedgerMealItem, library: FoodLibrary?) {
        let food = SavedMealEdit.food(for: item, library: library)
        if let label = item.servingLabel, let quantity = item.servingQuantity, quantity > 0 {
            self.init(food: food, portion: FoodPortion(label: label, grams: item.grams / quantity), quantity: quantity)
        } else {
            self.init(food: food, portion: .hundredGrams, quantity: item.grams / 100)
        }
    }

    /// Kept to 0.1 g, like corrections, so totals and the saved weight agree.
    public var grams: Double { LedgerFoodRounding.grams(portion.grams * quantity) }

    /// A positive, finite amount no heavier than a correction may be.
    public var isValid: Bool {
        quantity.isFinite && quantity > 0 && grams.isFinite && grams > 0 && grams <= Self.maximumGrams
    }

    /// Calories and macros, rounded as saved.
    public var totals: NutritionValues {
        LedgerMealItem.totals(per100g: food.per100g, grams: grams)
    }

    /// Every known nutrient, as saved.
    public var nutrients: NutrientProfile {
        LedgerMealItem.nutrients(per100g: food.nutrients, grams: grams)
    }

    /// The serving a search result remembers, as a selection of `food`.
    public static func remembered(_ serving: FoodServing?, of food: Food) -> FoodSelection {
        guard let serving, serving.quantity > 0 else { return defaultSelection(of: food) }
        // An imported measure's label can refer to different weights across the diary.
        if food.isImported, serving.grams.isFinite, serving.grams > 0 {
            let unitWeight = serving.grams / serving.quantity
            guard serving.label != "100 g", unitWeight.isFinite, unitWeight > 0 else {
                return FoodSelection(food: food, portion: .hundredGrams, quantity: serving.grams / 100)
            }
            let recorded = FoodPortion(label: serving.label, grams: unitWeight)
            return FoodSelection(food: food, portion: recorded, quantity: serving.quantity)
        }
        if let portion = food.portions.first(where: { $0.label == serving.label }) {
            return FoodSelection(food: food, portion: portion, quantity: serving.quantity)
        }
        return FoodSelection(food: food, portion: .hundredGrams, quantity: serving.grams / 100)
    }

    /// One of the food's default portion.
    public static func defaultSelection(of food: Food) -> FoodSelection {
        FoodSelection(food: food, portion: defaultPortion(of: food), quantity: 1)
    }

    /// USDA's standard serving when the food has one (named after a household measure of the
    /// same weight when there is one: `1 tablespoon` rather than `1 serving`), otherwise the
    /// first household measure, otherwise 100 g. A bank's first measure can be a unit such as
    /// `1 cup` of oil or `1 fl oz` of coffee, which is rarely what anyone logs.
    public static func defaultPortion(of food: Food) -> FoodPortion {
        let household = food.portions.filter { $0 != .hundredGrams }
        if let serving = household.first(where: { $0.label == standardServingLabel }) {
            return household.first { $0.grams == serving.grams && $0 != serving } ?? serving
        }
        return household.first ?? .hundredGrams
    }

    static let standardServingLabel = "1 serving"

    /// The diary item for this selection.
    public func ledgerItem(id: String) -> LedgerMealItem {
        let storedFoodID = ScanReviewMatcher.isSyntheticFood(food) ? nil : food.id
        return LedgerMealItem(
            id: id, foodId: storedFoodID, name: food.name, portionBucket: nil,
            grams: grams, gramsSource: FoodBankMealService.gramsSource,
            per100g: food.per100g, totals: totals, confidence: nil,
            servingLabel: portion.label, servingQuantity: quantity,
            nutrientsPer100g: food.nutrients, nutrients: nutrients
        )
    }
}

enum LedgerFoodRounding {
    /// Grams are kept to 0.1 g, like corrections.
    static func grams(_ value: Double) -> Double { (value * 10).rounded() / 10 }
}

/// What the food search reads: the bundled bank, the user's custom foods and their history.
public struct FoodLibrary: Sendable {
    public let bank: FoodBank
    public private(set) var customFoods: [Food]
    public let recipes: [Food]
    private(set) var customDefinitions: [String: LedgerFood]
    private(set) var recipeDefinitions: [String: LedgerRecipe]
    /// The newest occurrence of each of the eight highest-ranked meals.
    public let recentMeals: [Meal]
    private let often: [String: FoodHabit]
    private let rankedAt: Date
    /// Calories already logged on each diary day, for the basket's destination preview.
    let dayCalories: [String: Double]
    /// The saved items behind each Again tile, by meal ID.
    let againItems: [String: [LedgerMealItem]]
    public let history: FoodSearchHistory
    private var ownIndex: FoodBank?

    public init(bank: FoodBank, customFoods: [LedgerFood] = [], recipes: [LedgerRecipe] = [], meals: [LedgerMeal] = [],
                now: Date = Date(), timeZone: TimeZone = .current, photoURL: (LedgerPhoto) -> URL? = { _ in nil }) {
        self.bank = bank
        self.customFoods = customFoods.map(Self.food)
        customDefinitions = Dictionary(customFoods.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        rankedAt = now
        let history = Self.history(from: meals)
        self.history = history
        let habits = MealHabits(meals: meals, now: now, timeZone: timeZone)
        often = habits.foods
        recentMeals = habits.again.map { LocalLedgerMapping.meal($0, photoURL: $0.photo.flatMap(photoURL)) }
        againItems = Dictionary(habits.again.map { ($0.id, $0.items) }, uniquingKeysWith: { first, _ in first })
        dayCalories = meals.reduce(into: [:]) { $0[$1.day, default: 0] += $1.totals.calories }
        var definitions: [String: LedgerRecipe] = [:]
        var dishes: [Food] = []
        for recipe in recipes {
            guard definitions[recipe.id] == nil, let food = try? recipe.asFood() else { continue }
            definitions[recipe.id] = recipe
            dishes.append(food)
        }
        recipeDefinitions = definitions
        func recency(_ id: String) -> Date {
            max(definitions[id]?.updatedAt ?? .distantPast, history.entries[id]?.lastUsed ?? .distantPast)
        }
        self.recipes = dishes.sorted { lhs, rhs in
            let left = recency(lhs.id)
            let right = recency(rhs.id)
            return left != right ? left > right : (lhs.name, lhs.id) < (rhs.name, rhs.id)
        }
        rebuildOwnIndex()
    }

    /// Custom foods and recipes share the bank's index and scoring, so all fold and rank text the same way.
    private mutating func rebuildOwnIndex() {
        let foods = customFoods + recipes
        ownIndex = foods.isEmpty ? nil : try? FoodBank(foods: foods, dataVersion: "own")
    }

    public func removingCustomFood(id: String) -> FoodLibrary {
        var copy = self
        copy.customFoods.removeAll { $0.id == id }
        copy.customDefinitions[id] = nil
        copy.rebuildOwnIndex()
        return copy
    }

    public func isOwnFood(id: String) -> Bool { ownIndex?.food(id: id) != nil }

    public func food(id: String) -> Food? {
        ownIndex?.food(id: id) ?? bank.food(id: id)
    }

    /// Bank and custom foods, best first.
    public func search(_ query: String, limit: Int = 30, now: Date? = nil) -> [FoodSearchResult] {
        search(query, limit: limit, now: now, history: history)
    }

    func search(_ query: String, limit: Int, now: Date?, history: FoodSearchHistory) -> [FoodSearchResult] {
        let now = now ?? rankedAt
        let custom = ownIndex?.search(query, history: history, limit: limit, now: now) ?? []
        let bankResults = bank.search(query, history: history, limit: limit, now: now)
        return (custom + bankResults)
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.food.name.count < $1.food.name.count }
            .prefix(limit)
            .map { $0 }
    }

    /// Foods for a model's description from the bank and custom foods, best first. History
    /// lifts foods the user logs; see `FoodBank.matches(for:)` for how words are relaxed.
    public func matches(for description: String, limit: Int = 5, now: Date? = nil) -> [FoodMatch] {
        let now = now ?? rankedAt
        let custom = ownIndex?.matches(for: description, history: history, limit: limit, now: now) ?? []
        let bankMatches = bank.matches(for: description, history: history, limit: limit, now: now)
        return Array(FoodMatch.ranked(custom + bankMatches).prefix(limit))
    }

    /// Often resolves only foods that still exist in the bank or the user's saved foods.
    public func recents(limit: Int = 12) -> [FoodSearchResult] {
        let rows = often.compactMap { id, habit -> (result: FoodSearchResult, lastUse: Date)? in
            guard let food = food(id: id) else { return nil }
            return (FoodSearchResult(food: food, score: habit.score, lastServing: history[id]?.lastServing), habit.lastUse)
        }
        return rows.sorted { lhs, rhs in
            if lhs.result.score != rhs.result.score { return lhs.result.score > rhs.result.score }
            if lhs.lastUse != rhs.lastUse { return lhs.lastUse > rhs.lastUse }
            return (FoodSearchText.fold(lhs.result.food.name), lhs.result.food.id) < (FoodSearchText.fold(rhs.result.food.name), rhs.result.food.id)
        }.prefix(limit).map { $0.result }
    }

    func yours(excluding often: [FoodSearchResult]) -> [FoodSearchResult] {
        let shown = Set(often.map { $0.food.id })
        return customFoods.filter { !shown.contains($0.id) }
            .sorted { lhs, rhs in
                let a = history.entries[lhs.id]?.lastUsed
                let b = history.entries[rhs.id]?.lastUsed
                if a != b { return (a ?? .distantPast) > (b ?? .distantPast) }
                return (lhs.name, lhs.id) < (rhs.name, rhs.id)
            }
            .prefix(8)
            .map { FoodSearchResult(food: $0, score: 0, lastServing: history.entries[$0.id]?.lastServing) }
    }

    public static func food(_ custom: LedgerFood) -> Food {
        Food(id: custom.id, name: custom.name, aliases: custom.brand.map { ["\($0) \(custom.name)"] } ?? [],
             category: "custom", source: custom.source.rawValue, nutrients: custom.nutrients, portions: custom.portions)
    }

    /// Search history derived from the diary: how often and how recently each food was logged,
    /// and the serving used last time.
    public static func history(from meals: [LedgerMeal]) -> FoodSearchHistory {
        var entries: [String: FoodSearchHistory.Entry] = [:]
        for meal in meals {
            let used = meal.createdAt
            for item in meal.items {
                guard let foodId = item.foodId else { continue }
                var entry = entries[foodId] ?? FoodSearchHistory.Entry(foodId: foodId, count: 0, lastUsed: used)
                entry.count += 1
                if used >= entry.lastUsed {
                    entry.lastUsed = used
                    if let label = item.servingLabel {
                        entry.lastServing = FoodServing(label: label, quantity: item.servingQuantity ?? 1, grams: item.grams)
                    } else {
                        entry.lastServing = FoodServing(label: FoodPortion.hundredGrams.label, quantity: item.grams / 100, grams: item.grams)
                    }
                }
                entries[foodId] = entry
            }
        }
        return FoodSearchHistory(Array(entries.values))
    }
}

private struct FoodHabit {
    var score: Double = 0
    var lastUse: Date = .distantPast
}

private enum RepeatMealIdentity: Hashable {
    case items([String])
    case itemless(name: String, calories: Double)

    init(_ meal: LedgerMeal) {
        func folded(_ name: String) -> String {
            FoodSearchText.fold(name).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if meal.items.isEmpty {
            self = .itemless(name: folded(meal.name), calories: meal.totals.calories.rounded())
        } else {
            self = .items(meal.items.map { $0.foodId ?? folded($0.name) }.sorted())
        }
    }
}

private struct MealHabits {
    var foods: [String: FoodHabit] = [:]
    let again: [LedgerMeal]

    init(meals: [LedgerMeal], now: Date, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = LedgerDay.string(for: now, timeZone: timeZone)
        let start = calendar.date(byAdding: .day, value: -89, to: calendar.startOfDay(for: now))!
        let days = LedgerDay.string(for: start, timeZone: timeZone)...today
        func localHour(_ date: Date) -> Double {
            let clock = calendar.dateComponents([.hour, .minute, .second], from: date)
            return Double(clock.hour!) + Double(clock.minute!) / 60 + Double(clock.second!) / 3_600
        }
        let hour = localHour(now)
        var repeats: [RepeatMealIdentity: (score: Double, newest: LedgerMeal)] = [:]
        for meal in meals where days.contains(meal.day) {
            let difference = abs(localHour(meal.createdAt) - hour)
            let distance = min(difference, 24 - difference) / 1.5
            let ageDays = max(0, now.timeIntervalSince(meal.createdAt) / 86_400)
            let weight = exp(-ageDays / 21) * (0.25 + exp(-distance * distance))
            for item in meal.items {
                guard let id = item.foodId else { continue }
                var habit = foods[id] ?? FoodHabit()
                habit.score += weight
                habit.lastUse = max(habit.lastUse, meal.createdAt)
                foods[id] = habit
            }
            let identity = RepeatMealIdentity(meal)
            var occurrence = repeats[identity] ?? (score: 0, newest: meal)
            occurrence.score += weight
            if (meal.createdAt, meal.id) > (occurrence.newest.createdAt, occurrence.newest.id) {
                occurrence.newest = meal
            }
            repeats[identity] = occurrence
        }
        again = repeats.values.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.newest.createdAt != $1.newest.createdAt { return $0.newest.createdAt > $1.newest.createdAt }
            return (FoodSearchText.fold($0.newest.name), $0.newest.id) < (FoodSearchText.fold($1.newest.name), $1.newest.id)
        }.prefix(8).map { $0.newest }
    }
}

/// Logging from the food bank: search, choose portions, save a multi-item meal; and saving a
/// reviewed photo or description analysis. The numbers are the bank's (or the user's custom
/// food's) per-100 g values scaled on the device.
public struct FoodBankMealService: Sendable {
    static let gramsSource = "food_bank"
    /// Analysed items saved at the model's grams.
    static let modelGramsSource = "model_estimate"
    /// Analysed items whose grams the user changed in review.
    static let reviewedGramsSource = "user_review"
    /// Food-bank meals have no perception prompt.
    static let noPromptVersion = "none"
    /// Analysed meals start from the model's gram estimates.
    public static let modelGramsVersion = "model-grams-v1"

    private let ledger: LocalLedger
    private let loadBank: @Sendable () async throws -> FoodBank
    private let now: @Sendable () -> Date
    private let timeZone: TimeZone

    public init(
        ledger: LocalLedger,
        bank: @escaping @Sendable () async throws -> FoodBank = { try await FoodBank.shared() },
        now: @escaping @Sendable () -> Date = { Date() },
        timeZone: TimeZone = .autoupdatingCurrent
    ) {
        self.ledger = ledger
        loadBank = bank
        self.now = now
        self.timeZone = timeZone
    }

    /// The bank plus the diary's custom foods and history, read once per search session.
    public func library() async throws -> FoodLibrary {
        let bank = try await loadBank()
        let store = try await ledger.open()
        let document = await store.snapshot()
        return FoodLibrary(bank: bank, customFoods: document.customFoods, recipes: document.recipes, meals: document.meals,
                           now: now(), timeZone: timeZone, photoURL: store.photoURL(for:))
    }

    /// Logs a saved meal again, now: the same items, portions and photo under a new ID.
    /// Retrying with the same `id` returns the meal already saved.
    public func repeatMeal(_ sourceID: String, id: String, day: String, loggedAt: Date) async throws -> Meal {
        let store = try await ledger.open()
        guard let original = await store.meal(id: sourceID) else { throw LedgerError.mealNotFound(sourceID) }
        let copy = original.copiedAsNewEntry(id: id, day: day, createdAt: loggedAt, updatedAt: now())
        let saved = try await store.insert(copy)
        return LocalLedgerMapping.meal(saved, photoURL: saved.photo.map { store.photoURL(for: $0) })
    }

    /// Saves the selections as one meal. Retrying with the same `id` and values returns the
    /// stored meal; different values are a conflict, and a deleted ID stays deleted.
    public func save(_ selections: [FoodSelection], id: String, day: String, loggedAt: Date,
                     mealType: MealType = .snack) async throws -> Meal {
        guard LedgerDay.isValid(day) else { throw LocalLedgerError.invalidDay(day) }
        guard !selections.isEmpty, selections.allSatisfy(\.isValid) else { throw FoodBankMealError.invalidSelection }
        let bank = try await loadBank()
        let items = selections.enumerated().map { index, selection in selection.ledgerItem(id: "\(id)-\(index)") }
        let entry = LedgerMeal(
            id: id, day: day, createdAt: loggedAt, updatedAt: now(), mealType: mealType.rawValue,
            source: MealSource.manual.rawValue, name: Self.mealName(for: selections),
            portionDescription: Self.portionDescription(for: items), totals: LedgerMeal.totals(of: items), items: items,
            provenance: LedgerProvenance(calculator: .device, catalogVersions: CatalogVersions(
                nutritionDataVersion: bank.dataVersion, portionModelVersion: bank.dataVersion,
                promptSchemaVersion: Self.noPromptVersion))
        )
        let store = try await ledger.open()
        do {
            return LocalLedgerMapping.meal(try await store.insert(entry), photoURL: nil)
        } catch LedgerError.mealConflict {
            throw LocalLedgerError.mealConflict(id)
        }
    }

    /// Saves a reviewed analysis as one meal: the photo (if any) stored on the device, each item
    /// from its chosen food at the reviewed grams, and beside it what the model said. Retrying
    /// with the same `id` and values returns the stored meal.
    public func saveReviewed(_ items: [ScanReviewItem], analysis: MealAnalysis, id: String, day: String, loggedAt: Date,
                             mealType: MealType = .snack) async throws -> Meal {
        guard LedgerDay.isValid(day) else { throw LocalLedgerError.invalidDay(day) }
        let selections = items.compactMap(\.selection)
        guard !items.isEmpty, selections.count == items.count, selections.allSatisfy(\.isValid) else {
            throw FoodBankMealError.invalidSelection
        }
        let bank = try await loadBank()
        let store = try await ledger.open()
        var photo: LedgerPhoto?
        if let jpeg = analysis.photo { photo = try await store.storePhoto(jpeg, contentType: "image/jpeg") }
        let ledgerItems = zip(items, selections).enumerated().map { index, pair in
            let (item, selection) = pair
            var stored = selection.ledgerItem(id: "\(id)-\(index)")
            if let perceived = item.perceived {
                stored.perceived = perceived
                stored.confidence = perceived.confidence
                stored.gramsSource = abs(selection.grams - perceived.grams) < 0.05 ? Self.modelGramsSource : Self.reviewedGramsSource
            }
            return stored
        }
        let confidences = items.compactMap { $0.perceived?.confidence }
        let entry = LedgerMeal(
            id: id, day: day, createdAt: loggedAt, updatedAt: now(), mealType: mealType.rawValue,
            source: MealSource.ai.rawValue, name: Self.mealName(forReviewed: items, dish: analysis.dish),
            portionDescription: Self.portionDescription(for: ledgerItems),
            confidence: confidences.isEmpty ? nil : confidences.reduce(0, +) / Double(confidences.count),
            totals: LedgerMeal.totals(of: ledgerItems), items: ledgerItems, photo: photo,
            provenance: LedgerProvenance(
                calculator: .device,
                catalogVersions: CatalogVersions(nutritionDataVersion: bank.dataVersion, portionModelVersion: Self.modelGramsVersion,
                                                 promptSchemaVersion: analysis.promptSchemaVersion),
                perceptionModel: analysis.perceptionModel)
        )
        do {
            let saved = try await store.insert(entry)
            return LocalLedgerMapping.meal(saved, photoURL: saved.photo.map { store.photoURL(for: $0) })
        } catch LedgerError.mealConflict {
            throw LocalLedgerError.mealConflict(id)
        }
    }

    // MARK: Editing a saved meal

    /// The saved meal's item operations, written through this diary.
    public func savedMealOperations(mealID: String) -> SavedMealOperations {
        SavedMealOperations(
            load: { try await self.savedMeal(mealID) },
            library: { try await self.library() },
            commit: { draft, original in
                guard draft.id == mealID, original.id == mealID else { throw LedgerError.mealConflict(mealID) }
                return try await self.ledger.open().save(draft, ifStoredIs: original)
            },
            move: { expected, date, now in
                try await self.ledger.open().moveMeal(expected, to: date, now: now)
            }
        )
    }

    func savedMeal(_ id: String) async throws -> SavedMealContents {
        let store = try await ledger.open()
        guard let meal = await store.meal(id: id) else { throw LedgerError.mealNotFound(id) }
        return SavedMealContents(meal: meal, customFoods: await store.customFoods(),
                                 photoURL: meal.photo.map { store.photoURL(for: $0) })
    }

    public func deleteForUndo(id: String) async throws -> @Sendable () async throws -> Meal {
        let store = try await ledger.open()
        let receipt = try await store.deleteForUndo(id: id, at: now())
        return {
            let meal = try await store.restore(receipt)
            return LocalLedgerMapping.meal(meal, photoURL: meal.photo.map { store.photoURL(for: $0) })
        }
    }

    /// The newest custom food saved for `barcode` (a GTIN), if any.
    public func customFood(barcode: String) async throws -> LedgerFood? {
        try await ledger.open().customFood(barcode: barcode)
    }

    /// Adds or replaces a custom food (label scans and barcode lookups use this).
    @discardableResult
    public func saveCustomFood(_ food: LedgerFood) async throws -> LedgerFood {
        try await ledger.open().upsertCustomFood(food)
    }

    public func saveRecipe(_ draft: RecipeDraft) async throws -> Food {
        let date = now()
        guard let recipe = draft.definition(at: date) else { throw FoodBankMealError.invalidSelection }
        let food = try recipe.asFood()
        try await ledger.open().upsertRecipe(recipe)
        return food
    }

    public func deleteRecipe(id: String) async throws {
        try await ledger.open().deleteRecipe(id: id, at: now())
    }

    public func deleteCustomFood(id: String) async throws {
        try await ledger.open().deleteCustomFood(id: id, at: now())
    }

    /// The first food's name, with a count of the rest: "Banana", "Banana + 2 more".
    public static func mealName(for selections: [FoodSelection]) -> String {
        mealName(names: selections.map(\.food.name))
    }

    /// "Banana", "Banana + 2 more", from the foods' names in order.
    public static func mealName(names: [String]) -> String {
        guard let first = names.first else { return "" }
        guard names.count > 1 else { return first }
        return BakerLocalization().text("foods.mealName", values: ["name": first, "count": names.count - 1])
    }

    /// Use the short `dish` name when present and scanned estimates remain; otherwise derive from reviewed selections.
    public static func mealName(forReviewed items: [ScanReviewItem], dish: String? = nil) -> String {
        if let dish {
            let trimmed = dish.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, items.contains(where: { $0.selection?.food.source == ScanReviewMatcher.aiEstimateSource }) {
                return ScanReviewMatcher.displayName(for: trimmed)
            }
        }
        return reviewedMealName(names: items.compactMap { $0.selection?.food.name })
    }

    /// An analysed meal's name from its foods' names: "Chicken thigh, rice".
    public static func reviewedMealName(names: [String]) -> String {
        let heads = names.compactMap { $0.split(separator: ",").first }
            .prefix(2).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let first = heads.first else { return BakerLocalization().text("camera.meal") }
        return ([first] + heads.dropFirst().map { $0.lowercased() }).joined(separator: ", ")
    }

    static func portionDescription(for items: [LedgerMealItem]) -> String {
        "\(NutritionFormatter().number(items.reduce(0) { $0 + $1.grams })) g"
    }
}

public enum FoodBankMealError: Error, Equatable, Sendable {
    case invalidSelection
}

public struct SettingsColophon: Equatable, Sendable {
    public var foodCount: Int
    public var foodNames: String
    public var meals: Int
    public var sessions: Int
    public var photos: Int = 0
    public var estimatedBytes: Int64 = 0

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: estimatedBytes, countStyle: .file)
    }

    /// The backup card's counts as VoiceOver reads them: "412 meals, 38 workouts, 96 photos, ≈ 3.1 MB".
    public func backupAccessibilityLabel(l10n: BakerLocalization = BakerLocalization()) -> String {
        let f = NutritionFormatter()
        return l10n.text("s10.backupCounts", values: ["meals": f.integer(meals), "workouts": f.integer(sessions),
                                                      "photos": f.integer(photos), "size": l10n.text("s10.estimatedSize", values: ["size": formattedSize])])
    }
    public static func names(from names: [String]) -> String {
        // Stable FNV ordering, rather than Swift's process-randomized Hasher.
        func hash(_ value: String) -> UInt64 { value.utf8.reduce(14695981039346656037) { ($0 ^ UInt64($1)) &* 1099511628211 } }
        return Array(Set(names.map { String($0.split(separator: ",").first ?? "").lowercased() }))
            .sorted { hash($0) == hash($1) ? $0 < $1 : hash($0) < hash($1) }.prefix(180).joined(separator: " · ")
    }
}
extension FoodBankMealService {
    public func colophon() async throws -> SettingsColophon {
        let bank = try await loadBank()
        let manifest = try FoodBank.bundledManifest()
        let document = await (try ledger.open()).snapshot()
        let photos = Dictionary(document.meals.compactMap(\.photo).map { ($0.fileName, $0.byteCount) },
                                uniquingKeysWith: { first, _ in first })
        let diaryBytes = try JSONEncoder().encode(document).count
        let estimatedBytes = photos.values.reduce(Int64(diaryBytes)) { $0 + Int64($1) }
        return SettingsColophon(foodCount: manifest.foodCount, foodNames: SettingsColophon.names(from: bank.foods.map(\.name)), meals: document.meals.count, sessions: document.training.workouts.count, photos: photos.count, estimatedBytes: estimatedBytes)
    }
}

/// The daily copies of the last seven days, ending today: a dot for each day a copy was kept.
public struct BackupWeek: Equatable, Sendable {
    public struct Day: Equatable, Identifiable, Sendable {
        public var id: String { day }
        public let day: String
        public let initial: String
        public let saved: Bool
        public let newest: Bool
    }
    public let days: [Day]

    public init(savedDays: Set<String>, today: String, locale: Locale = .current) {
        let keys = (-6...0).compactMap { YouDates.adding($0, to: today) }
        let newest = keys.last { savedDays.contains($0) }
        days = keys.map { key in
            let initial = YouFormat.weekday(key, locale: locale).prefix(1)
            return Day(day: key, initial: String(initial), saved: savedDays.contains(key), newest: key == newest)
        }
    }

    public var savedCount: Int { days.filter(\.saved).count }

    /// When the newest copy was kept: "today 04:12", "yesterday 23:05" or "27 Nov 04:12".
    public static func lastCopy(_ date: Date, now: Date = Date(), timeZone: TimeZone = .current,
                                l10n: BakerLocalization = BakerLocalization(), locale: Locale = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        calendar.timeZone = timeZone
        let time = String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
        if calendar.isDate(date, inSameDayAs: now) { return l10n.text("s10.todayAt", values: ["time": time]) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return l10n.text("s10.yesterdayAt", values: ["time": time])
        }
        let day = "\(calendar.component(.day, from: date)) \(calendar.shortMonthSymbols[calendar.component(.month, from: date) - 1])"
        return day + " " + time
    }

    public func accessibilityLabel(l10n: BakerLocalization = BakerLocalization()) -> String {
        savedCount == 0 ? l10n.text("s10.noCopies") : l10n.text(savedCount == 1 ? "s10.copiesKeptOne" : "s10.copiesKept", values: ["count": String(savedCount)])
    }
}

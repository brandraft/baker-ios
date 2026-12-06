import Foundation
import Observation
import BakerLedger
import BakerNutrition

/// What the item sheets (Weigh one food, Choose food) edit: the review of an analysis before it
/// is saved, or a saved meal's items. One pair of sheets serves both.
@MainActor
public protocol ScanItemEditing: AnyObject {
    var isEditingLocked: Bool { get }
    /// The portion the review applies to the model's grams; a saved meal is as eaten.
    var portion: ReviewPortion { get }
    func item(id: String) -> ScanReviewItem?
    func search(_ query: String, isPrefill: Bool) -> [FoodSearchResult]
    func setGrams(_ grams: Double, for id: String)
    func choose(_ food: Food, for id: String)
    func remove(id: String)
}

extension ScanReviewModel: ScanItemEditing {}

// MARK: - What Edit shows

/// What a saved meal's Edit (the pencil) does.
public enum MealEditMode: Equatable, Sendable {
    /// An itemised meal edits on the page: rows show their remove control, a row opens the item sheet.
    case inPlace
    /// A meal that is one typed value (a Quick add) opens the Quick add form.
    case quickAdd
    /// Nothing on the meal can change (an analysed meal saved without items).
    case none

    public static func mode(itemCount: Int, source: MealSource) -> Self {
        if itemCount > 0 { return .inPlace }
        return source == .manual ? .quickAdd : .none
    }
}

// MARK: - How an edit is written

/// The rules for changing one item of a saved meal. Every number comes from stored per-100 g
/// values (an amount change) or the chosen food's (a food change), never from a model.
public enum SavedMealEdit {
    public enum Failure: Error, Equatable, Sendable {
        case invalidGrams
        case itemNotFound(String)
        /// The meal's numbers were typed (a Quick add), so it has no items to change.
        case notItemised(String)
    }

    /// Items the user corrected after saving carry this grams source and the "corrected" mark.
    public static let correctedGramsSource = "user_corrected"

    /// A weight that is exactly one household portion is written as that portion ("1 banana");
    /// any other weight is written in grams. The portion sheet's rule.
    public static func serving(grams: Double, portions: [FoodPortion]) -> (label: String, quantity: Double) {
        if let portion = portions.first(where: { $0 != .hundredGrams && abs($0.grams - grams) < 0.5 }) {
            return (portion.label, 1)
        }
        return (FoodPortion.hundredGrams.label, (grams * 100).rounded() / 10_000)
    }

    /// The meal with one item at a new weight, recomputed from that item's stored per-100 g
    /// values, written in grams unless the weight is one of `portions`, and marked corrected.
    public static func reweighing(_ meal: LedgerMeal, itemID: String, grams: Double, portions: [FoodPortion],
                                  at date: Date) throws -> LedgerMeal {
        let grams = LedgerFoodRounding.grams(grams)
        guard grams.isFinite, grams > 0, grams <= FoodSelection.maximumGrams else { throw Failure.invalidGrams }
        let original = meal
        var meal = meal
        let index = try itemIndex(in: meal, itemID: itemID)
        var item = meal.items[index]
        let serving = serving(grams: grams, portions: portions)
        item.grams = grams
        item.totals = LedgerMealItem.totals(per100g: item.per100g, grams: grams)
        item.nutrients = item.nutrientsPer100g.map { LedgerMealItem.nutrients(per100g: $0, grams: grams) }
        item.servingLabel = serving.label
        item.servingQuantity = serving.quantity
        item.gramsSource = correctedGramsSource
        meal.items[index] = item
        return recomputed(meal, from: original, at: date)
    }

    /// The meal with one item's food replaced by `food` at the item's weight (written as one
    /// of the new food's portions when it is one). What the model said stays beside it, so a
    /// photo item is still from the photo; the food is the user's choice.
    public static func replacing(_ meal: LedgerMeal, itemID: String, with food: Food, at date: Date) throws -> LedgerMeal {
        let original = meal
        var meal = meal
        let index = try itemIndex(in: meal, itemID: itemID)
        let old = meal.items[index]
        let serving = serving(grams: old.grams, portions: food.portions)
        let portion = food.portions.first { $0.label == serving.label } ?? .hundredGrams
        var item = FoodSelection(id: old.id, food: food, portion: portion, quantity: serving.quantity).ledgerItem(id: old.id)
        item.grams = old.grams
        item.totals = LedgerMealItem.totals(per100g: item.per100g, grams: old.grams)
        item.nutrients = item.nutrientsPer100g.map { LedgerMealItem.nutrients(per100g: $0, grams: old.grams) }
        item.gramsSource = old.gramsSource
        item.perceived = old.perceived
        item.confidence = old.confidence
        meal.items[index] = item
        return recomputed(meal, from: original, at: date)
    }

    /// The meal without one item.
    public static func removing(_ meal: LedgerMeal, itemID: String, at date: Date) throws -> LedgerMeal {
        let original = meal
        var meal = meal
        meal.items.remove(at: try itemIndex(in: meal, itemID: itemID))
        return recomputed(meal, from: original, at: date)
    }

    // MARK: Name and time

    /// The name the app gives a meal from its items: "Banana + 1 more" from search, "Chicken
    /// thigh, rice" from a photo or a description.
    public static func generatedName(for meal: LedgerMeal) -> String {
        let names = meal.items.map(\.name)
        return meal.source == MealSource.ai.rawValue
            ? FoodBankMealService.reviewedMealName(names: names) : FoodBankMealService.mealName(names: names)
    }

    /// The meal under a new name. An empty name falls back to the generated one, which then
    /// follows item edits again; a meal without items keeps its name.
    public static func renaming(_ meal: LedgerMeal, to name: String, at date: Date) -> LedgerMeal {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = typed.isEmpty ? (meal.items.isEmpty ? meal.name : generatedName(for: meal)) : typed
        guard next != meal.name else { return meal }
        var meal = meal
        meal.name = next
        meal.updatedAt = date
        return meal
    }

    /// The hours a meal can move to: its own day, up to now. A meal's day never changes here.
    public static func timeRange(of loggedAt: Date, calendar: Calendar = .current, now: Date) -> ClosedRange<Date> {
        let start = calendar.startOfDay(for: loggedAt)
        let lastMinute = calendar.date(byAdding: .day, value: 1, to: start).map { $0.addingTimeInterval(-60) } ?? start
        return start...max(start, min(lastMinute, now))
    }

    /// Totals are the sum of the items; a generated name and weight follow the new items.
    static func recomputed(_ meal: LedgerMeal, from original: LedgerMeal, at date: Date) -> LedgerMeal {
        var meal = meal
        let oldNames = original.items.map(\.name), newNames = meal.items.map(\.name)
        if !newNames.isEmpty, oldNames != newNames {
            if meal.name == FoodBankMealService.mealName(names: oldNames) {
                meal.name = FoodBankMealService.mealName(names: newNames)
            } else if meal.name == FoodBankMealService.reviewedMealName(names: oldNames) {
                meal.name = FoodBankMealService.reviewedMealName(names: newNames)
            }
        }
        if meal.portionDescription == FoodBankMealService.portionDescription(for: original.items) {
            meal.portionDescription = FoodBankMealService.portionDescription(for: meal.items)
        }
        meal.totals = LedgerMeal.totals(of: meal.items)
        meal.updatedAt = date
        return meal
    }

    static func itemIndex(in meal: LedgerMeal, itemID: String) throws -> Int {
        guard !meal.items.isEmpty else { throw Failure.notItemised(meal.id) }
        guard let index = meal.items.firstIndex(where: { $0.id == itemID }) else { throw Failure.itemNotFound(itemID) }
        return index
    }

    /// The food an item stands for in the item sheets: its stored name and per-100 g values (so
    /// the sheet previews exactly what the diary will save), with the library food's household
    /// portions when the food is still known, else the item's own serving.
    public static func food(for item: LedgerMealItem, library: FoodLibrary?) -> Food {
        var nutrients = item.nutrientsPer100g ?? NutrientProfile()
        nutrients[.energy] = item.per100g.calories
        nutrients[.protein] = item.per100g.protein
        nutrients[.carbs] = item.per100g.carbs
        nutrients[.fat] = item.per100g.fat
        let known = item.foodId.flatMap { library?.food(id: $0) }
        var portions = known?.portions ?? []
        if known == nil, let label = item.servingLabel, label != FoodPortion.hundredGrams.label,
           let quantity = item.servingQuantity, quantity > 0 {
            portions = [FoodPortion(label: label, grams: LedgerFoodRounding.grams(item.grams / quantity))]
        }
        return Food(id: item.foodId ?? "item:\(item.id)", name: item.name, category: known?.category ?? "",
                    source: known?.source ?? "diary", nutrients: nutrients, portions: portions)
    }
}

// MARK: - The saved meal as the editor sees it

/// A saved meal as stored, with what the meal page needs to draw it.
public struct SavedMealContents: Equatable, Sendable {
    public var meal: LedgerMeal
    /// The diary's own foods, so each item shows where its food came from (label, barcode).
    public var customFoods: [LedgerFood]
    public var photoURL: URL?

    public init(meal: LedgerMeal, customFoods: [LedgerFood] = [], photoURL: URL? = nil) {
        self.meal = meal
        self.customFoods = customFoods
        self.photoURL = photoURL
    }

    public init(fixture meal: Meal, items: [MealItem]) {
        func values(_ totals: NutritionTotals) -> NutritionValues {
            NutritionValues(calories: totals.calories, protein: totals.protein, carbs: totals.carbs, fat: totals.fat)
        }
        let date = BakerTimestamp.date(from: meal.createdAt) ?? Date(timeIntervalSince1970: 0)
        let stored = LedgerMeal(
            id: meal.id, day: LedgerDay.string(for: date), createdAt: date, updatedAt: date, mealType: meal.mealType.rawValue,
            source: meal.source.rawValue, name: meal.name, portionDescription: meal.portionDescription,
            confidence: meal.confidence, totals: values(meal.totals),
            items: items.map { item in
                LedgerMealItem(id: item.id, foodId: item.ingredientId, name: item.displayName, portionBucket: nil, grams: item.grams,
                               gramsSource: item.gramsSource, per100g: values(item.per100g), totals: values(item.totals),
                               confidence: item.resolutionConfidence, servingLabel: item.servingLabel,
                               servingQuantity: item.servingQuantity, perceived: item.perceived)
            },
            provenance: LedgerProvenance(calculator: .device, catalogVersions: CatalogVersions(
                nutritionDataVersion: "fixture", portionModelVersion: "fixture", promptSchemaVersion: "fixture"))
        )
        self.init(meal: stored, photoURL: meal.photoURL)
    }

    public var displayMeal: Meal { LocalLedgerMapping.meal(meal, photoURL: photoURL) }
    public var items: [MealItem] {
        meal.items.map { LocalLedgerMapping.mealItem($0, mealId: meal.id, customFoods: customFoods) }
    }
}

/// The diary operations behind a saved meal's editor.
public struct SavedMealOperations: Sendable {
    public var load: @Sendable () async throws -> SavedMealContents
    public var library: @Sendable () async throws -> FoodLibrary
    public var commit: @Sendable (_ draft: LedgerMeal, _ original: LedgerMeal) async throws -> LedgerMeal
    public var move: @Sendable (LedgerMeal, Date, Date) async throws -> LedgerMeal

    /// A meal shown from fixtures (dev routes), edited in memory by the same rules.
    public static func inMemory(_ meal: Meal, items: [MealItem],
                                library: @escaping @Sendable () async throws -> FoodLibrary) -> Self {
        let stored = SavedMealContents(fixture: meal, items: items).meal
        return inMemory(stored, photoURL: meal.photoURL, library: library)
    }

    /// A meal kept in memory: the same edit rules without a diary.
    public static func inMemory(_ meal: LedgerMeal, photoURL: URL? = nil,
                                library: @escaping @Sendable () async throws -> FoodLibrary) -> Self {
        let box = SavedMealBox(meal)
        return SavedMealOperations(
            load: { SavedMealContents(meal: await box.meal, photoURL: photoURL) },
            library: library,
            commit: { draft, original in
                try await box.apply { stored in
                    guard stored == original else { throw LedgerError.mealConflict(original.id) }
                    return draft
                }.saved
            },
            move: { expected, date, now in
                try await box.apply { stored in
                    guard stored == expected else { throw LedgerError.mealConflict(expected.id) }
                    return try LedgerDayOperations.moved(stored, to: date, now: now)
                }.saved
            }
        )
    }
}

private actor SavedMealBox {
    var meal: LedgerMeal
    init(_ meal: LedgerMeal) { self.meal = meal }
    func apply(_ edit: (LedgerMeal) throws -> LedgerMeal) throws -> (original: LedgerMeal, saved: LedgerMeal) {
        let original = meal
        meal = try edit(meal)
        return (original, meal)
    }
}

// MARK: - The editor

/// Loads a saved meal, stages edits through ``SavedMealDraft``, and commits them atomically.
@MainActor @Observable
public final class SavedMealEditor {
    public enum Event: Sendable {
        case detailsChanged
    }

    public private(set) var contents: SavedMealContents?
    public private(set) var items: [ScanReviewItem] = []
    public private(set) var failed = false
    private var library: FoodLibrary?
    private let operations: SavedMealOperations
    private let onEvent: @MainActor (Event) -> Void

    public init(operations: SavedMealOperations, onEvent: @escaping @MainActor (Event) -> Void) {
        self.operations = operations
        self.onEvent = onEvent
    }

    public var repeatBasket: [FoodSelection]? {
        contents?.meal.items.map { FoodSelection(repeating: $0, library: library) }
    }

    public func makeDraft() -> SavedMealDraft? {
        contents.map { SavedMealDraft(meal: $0.meal, library: { self.library }) }
    }

    public func commit(_ draft: LedgerMeal, replacing original: LedgerMeal) async throws {
        let saved = try await operations.commit(draft, original)
        var next = contents ?? SavedMealContents(meal: saved)
        next.meal = saved
        apply(next)
        onEvent(.detailsChanged)
    }

    public var mealItems: [MealItem] { contents?.items ?? [] }

    public func editMode(source: MealSource) -> MealEditMode {
        MealEditMode.mode(itemCount: contents?.meal.items.count ?? 0, source: source)
    }

    /// Reads the meal and shows it at once, then reads the food library (once) and shows the
    /// items again with the library's portions. Safe to call again after an Undo.
    public func load() async {
        do {
            let contents = try await operations.load()
            apply(contents)
            failed = false
            if library == nil, let library = try? await operations.library() {
                self.library = library
                apply(self.contents ?? contents)
            }
        } catch {
            failed = contents == nil
        }
    }

    public func move(_ expected: SavedMealContents, to date: Date, now: Date) async throws -> LedgerMeal {
        var saved = expected
        saved.meal = try await operations.move(expected.meal, date, now)
        apply(saved)
        return saved.meal
    }

    private func apply(_ contents: SavedMealContents) {
        self.contents = contents
        items = contents.meal.items.map { stored in
            let food = SavedMealEdit.food(for: stored, library: library)
            return ScanReviewItem(id: stored.id, perceived: stored.perceived, candidates: [food],
                                  selection: ScanReviewMatcher.selection(of: food, grams: stored.grams, id: stored.id),
                                  amountEdited: true)
        }
    }
}

/// Item changes stay in this sheet's snapshot until its owner commits it.
@MainActor @Observable
public final class SavedMealDraft: ScanItemEditing {
    public let original: LedgerMeal
    public private(set) var meal: LedgerMeal
    public let portion: ReviewPortion = .scanned
    public var isEditingLocked = false
    public private(set) var undoMeal: LedgerMeal?
    public private(set) var failed = false
    private let library: () -> FoodLibrary?

    public init(meal: LedgerMeal, library: @escaping () -> FoodLibrary?) {
        original = meal
        self.meal = meal
        self.library = library
    }

    public func item(id: String) -> ScanReviewItem? {
        guard let stored = meal.items.first(where: { $0.id == id }) else { return nil }
        let food = SavedMealEdit.food(for: stored, library: library())
        return ScanReviewItem(id: stored.id, perceived: stored.perceived, candidates: [food],
                              selection: ScanReviewMatcher.selection(of: food, grams: stored.grams, id: id), amountEdited: true)
    }

    public func search(_ query: String, isPrefill: Bool = false) -> [FoodSearchResult] {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return library()?.search(query, limit: isPrefill ? 5 : 30) ?? []
    }

    public func setGrams(_ grams: Double, for id: String) {
        guard let selection = item(id: id)?.selection, abs(grams - selection.grams) > 0.05 else { return }
        change { try SavedMealEdit.reweighing(meal, itemID: id, grams: grams, portions: selection.food.portions, at: Date()) }
    }

    public func choose(_ food: Food, for id: String) {
        guard item(id: id)?.selection?.food.id != food.id else { return }
        change { try SavedMealEdit.replacing(meal, itemID: id, with: food, at: Date()) }
    }

    public func remove(id: String) {
        change { try SavedMealEdit.removing(meal, itemID: id, at: Date()) }
    }

    public var canAdd: Bool { original.source == MealSource.manual.rawValue && !original.items.isEmpty && library() != nil }

    public func add(_ selection: FoodSelection) {
        guard canAdd, selection.isValid else { return }
        change {
            var next = meal
            next.items.append(selection.ledgerItem(id: UUID().uuidString))
            return SavedMealEdit.recomputed(next, from: meal, at: Date())
        }
    }

    public func undo() {
        guard !isEditingLocked, let undoMeal else { return }
        meal = undoMeal
        self.undoMeal = nil
        failed = false
    }

    private func change(_ edit: () throws -> LedgerMeal) {
        guard !isEditingLocked else { return }
        do {
            let next = try edit()
            undoMeal = meal
            meal = next
            failed = false
        } catch {
            failed = true
        }
    }

    public func submission(name: String?, time: Date, now: Date) throws -> LedgerMeal {
        guard !meal.items.isEmpty else { throw SavedMealEdit.Failure.notItemised(meal.id) }
        var next = meal
        if let name { next = SavedMealEdit.renaming(next, to: name, at: now) }
        if time != original.createdAt {
            guard SavedMealEdit.timeRange(of: original.createdAt, now: now).contains(time) else {
                throw LedgerError.invalidMeal("meal time outside the original day")
            }
            next.createdAt = time
            next.updatedAt = now
        }
        return next
    }
}

import CoreGraphics
import Foundation
import Observation
import BakerLedger
import BakerNutrition

/// Portions relative to what the model estimated, applied to every item whose grams the user
/// has not set.
public enum ReviewPortion: Double, CaseIterable, Identifiable, Sendable {
    case half = 0.5, threeQuarters = 0.75, scanned = 1, oneAndHalf = 1.5, double = 2
    public var id: Double { rawValue }
    public var localizationKey: String {
        switch self {
        case .half: return "scan.portionHalf"
        case .threeQuarters: return "scan.portionThreeQuarters"
        case .scanned: return "scan.portionScanned"
        case .oneAndHalf: return "scan.portionOneAndHalf"
        case .double: return "scan.portionDouble"
        }
    }
}

/// One row of an analysed meal under review.
public struct ScanReviewItem: Identifiable, Equatable, Sendable {
    public var id: String
    /// What the model said. Nil for foods the user added during review.
    public var perceived: PerceivedItem?
    /// The proposed food first, then alternatives; empty when nothing matched.
    public var candidates: [Food]
    /// The food and amount that will be saved. Nil until the user picks a food for an item
    /// with no match.
    public var selection: FoodSelection?
    /// The user set the amount, so portion chips leave this item alone.
    public var amountEdited: Bool

    public init(id: String, perceived: PerceivedItem?, candidates: [Food], selection: FoodSelection?, amountEdited: Bool = false) {
        self.id = id
        self.perceived = perceived
        self.candidates = candidates
        self.selection = selection
        self.amountEdited = amountEdited
    }

    public var isMatched: Bool { selection?.isValid ?? false }

    /// The food the matcher proposed, before any change.
    public var proposedFood: Food? { candidates.first }

    /// The position of the model's item this row came from; nil for foods added in review.
    public var analysisIndex: Int? {
        guard perceived != nil, id.hasPrefix("item-") else { return nil }
        return Int(id.dropFirst(5))
    }
}

/// Converts model items into review rows: when the model supplied direct nutrition (v3),
/// an AI-estimated food is preselected at the model's grams with up to `candidateLimit` food-bank
/// alternatives kept for optional swaps. Legacy items without direct nutrition fall back to the
/// best food-bank match. Deterministic for a given library.
public enum ScanReviewMatcher {
    public static let candidateLimit = 5
    public static let aiEstimateSource = "ai_estimate"

    /// Synthetic foods created for AI estimates (`ai:`) or diary re-edits without a catalog food
    /// (`item:`) should never persist as catalog/custom `foodId` references in the ledger or recipes.
    public static func isSyntheticFood(_ food: Food) -> Bool {
        food.source == aiEstimateSource || food.id.hasPrefix("ai:") || food.id.hasPrefix("item:")
    }

    public static func items(for perceived: [PerceivedItem], library: FoodLibrary, scale: Double = 1,
                             analysisID: String? = nil, now: Date? = nil) -> [ScanReviewItem] {
        let idPrefix = analysisID.map { "ai:\($0):" } ?? "ai:"
        return perceived.enumerated().map { index, item in
            let rowID = "item-\(index)"
            let bankMatches = library.matches(for: item.description, limit: candidateLimit, now: now).map(\.food)
            if let estimated = estimatedFood(for: item, foodID: "\(idPrefix)\(index)") {
                return ScanReviewItem(
                    id: rowID,
                    perceived: item,
                    candidates: [estimated] + bankMatches,
                    selection: selection(of: estimated, grams: item.grams * scale, id: rowID)
                )
            }
            return ScanReviewItem(
                id: rowID, perceived: item, candidates: bankMatches,
                selection: bankMatches.first.map { selection(of: $0, grams: item.grams * scale, id: rowID) }
            )
        }
    }

    /// Synthesizes an editable `Food` from a v3 perceived item's direct nutrition estimate.
    public static func estimatedFood(for item: PerceivedItem, foodID: String) -> Food? {
        guard let per100g = item.per100g else { return nil }
        let name = displayName(for: item.description)
        var portions: [FoodPortion] = [.hundredGrams]
        if let household = item.household?.trimmingCharacters(in: .whitespacesAndNewlines),
           !household.isEmpty,
           household.lowercased() != FoodPortion.hundredGrams.label.lowercased() {
            portions.append(FoodPortion(label: household, grams: max(Perception.minItemGrams, LedgerFoodRounding.grams(item.grams))))
        }
        var profile: [NutrientKey: Double] = [
            .energy: per100g.calories,
            .protein: per100g.protein,
            .carbs: per100g.carbs,
            .fat: per100g.fat,
        ]
        if let alcoholPer100g = item.alcoholPer100g {
            profile[.alcohol] = alcoholPer100g
        }
        return Food(
            id: foodID,
            name: name,
            category: aiEstimateSource,
            source: aiEstimateSource,
            nutrients: NutrientProfile(profile),
            portions: portions
        )
    }

    public static func displayName(for description: String) -> String {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return trimmed }
        return String(first).uppercased() + trimmed.dropFirst()
    }

    /// `grams` of `food`, counted in 100 g so the review and the diary show a plain weight.
    public static func selection(of food: Food, grams: Double, id: String) -> FoodSelection {
        let clampedGrams = grams > 0 ? max(Perception.minItemGrams, LedgerFoodRounding.grams(grams)) : LedgerFoodRounding.grams(grams)
        return FoodSelection(id: id, food: food, portion: .hundredGrams, quantity: clampedGrams / 100)
    }
}

/// The review of an analysed photo or description. Numbers recompute deterministically from each
/// item's per-100 g values (direct AI estimate or swapped food-bank entry); the model's original
/// estimate stays beside the user's choices and is saved with the meal.
@MainActor @Observable
public final class ScanReviewModel {
    public static func gramScaleRange(upper: Double) -> ClosedRange<Double> {
        0...min(upper, FoodSelection.maximumGrams)
    }

    public enum LoadState: Equatable, Sendable { case loading, ready, failed }

    public let analysis: MealAnalysis
    /// One ID per review, so a retried save cannot log the meal twice.
    public let requestID: String
    public private(set) var loadState: LoadState = .loading
    public private(set) var items: [ScanReviewItem] = []
    public private(set) var portion: ReviewPortion = .scanned
    public private(set) var saveState = ScanReviewSaveState<[ScanReviewItem]>()
    /// Totals of the proposed foods at the model's grams: the model column of the review.
    public private(set) var proposedTotals: NutritionValues = .zero
    private var library: FoodLibrary?
    private var addedCount = 0
    private let loadLibrary: @MainActor () async throws -> FoodLibrary
    private let saveMeal: @MainActor ([ScanReviewItem], String) async throws -> Meal

    public init(
        analysis: MealAnalysis,
        requestID: String? = nil,
        loadLibrary: @escaping @MainActor () async throws -> FoodLibrary,
        saveMeal: @escaping @MainActor ([ScanReviewItem], String) async throws -> Meal
    ) {
        self.analysis = analysis
        self.requestID = requestID ?? analysis.id
        self.loadLibrary = loadLibrary
        self.saveMeal = saveMeal
    }

    /// A review saving through `service` to `day` at `loggedAt`.
    public convenience init(analysis: MealAnalysis, service: FoodBankMealService, day: String, loggedAt: Date,
                            mealType: MealType = .snack) {
        self.init(
            analysis: analysis,
            loadLibrary: { try await service.library() },
            saveMeal: { items, id in
                try await service.saveReviewed(items, analysis: analysis, id: id, day: day, loggedAt: loggedAt, mealType: mealType)
            }
        )
    }

    public func load() async {
        guard library == nil else { return }
        loadState = .loading
        do {
            let library = try await loadLibrary()
            self.library = library
            items = ScanReviewMatcher.items(for: analysis.items, library: library, analysisID: analysis.id)
            proposedTotals = Self.totals(of: items)
            loadState = .ready
        } catch {
            loadState = .failed
        }
    }

    // MARK: Reading

    public var unmatchedCount: Int { items.filter { !$0.isMatched }.count }
    public var canSave: Bool { !items.isEmpty && unmatchedCount == 0 && !saveState.isLocked }
    public var isEditingLocked: Bool { saveState.isEditingLocked }
    public var totals: NutritionValues { Self.totals(of: items) }
    public var totalGrams: Double { items.compactMap(\.selection).reduce(0) { $0 + $1.grams } }
    public var modelGrams: Double { analysis.items.reduce(0) { $0 + $1.grams } }

    /// Items whose food or amount differs from what was proposed, plus added and removed ones.
    public var changedCount: Int {
        let removed = analysis.items.count - items.filter { $0.perceived != nil }.count
        let changed = items.filter { item in
            guard let perceived = item.perceived else { return true }
            guard let selection = item.selection else { return false }
            return selection.food.id != item.proposedFood?.id || abs(selection.grams - perceived.grams) > 0.05
        }.count
        return changed + removed
    }

    /// The mean of the model's item confidences, when it gave any.
    public var confidence: Double? {
        let values = items.compactMap { $0.perceived?.confidence }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    public func item(id: String) -> ScanReviewItem? { items.first { $0.id == id } }

    /// Full food search for changing a match or adding a food.
    public func search(_ query: String, isPrefill: Bool = false) -> [FoodSearchResult] {
        guard let library, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return library.search(query, limit: isPrefill ? 5 : 30)
    }

    // MARK: Editing

    /// Scales every item the user has not set to `portion` × the model's grams.
    public func setPortion(_ portion: ReviewPortion) {
        guard !isEditingLocked else { return }
        self.portion = portion
        for index in items.indices where !items[index].amountEdited {
            guard let perceived = items[index].perceived, let food = items[index].selection?.food else { continue }
            items[index].selection = ScanReviewMatcher.selection(of: food, grams: perceived.grams * portion.rawValue, id: items[index].id)
        }
    }

    @discardableResult
    public func setGrams(_ input: GramFieldInput, for id: String) -> Bool {
        guard let grams = input.grams else { return false }
        return applyGrams(grams, for: id)
    }

    /// Sets an item's weight, keeping its food.
    public func setGrams(_ grams: Double, for id: String) {
        _ = applyGrams(grams, for: id)
    }

    private func applyGrams(_ grams: Double, for id: String) -> Bool {
        guard !isEditingLocked, let index = items.firstIndex(where: { $0.id == id }),
              let food = items[index].selection?.food else { return false }
        let next = ScanReviewMatcher.selection(of: food, grams: grams, id: id)
        guard next.isValid else { return false }
        items[index].selection = next
        items[index].amountEdited = true
        return true
    }

    /// Switches an item to `food` at its current weight (the model's grams for an item with no
    /// match yet).
    public func choose(_ food: Food, for id: String) {
        guard !isEditingLocked, let index = items.firstIndex(where: { $0.id == id }) else { return }
        let grams = items[index].selection?.grams ?? (items[index].perceived?.grams ?? 100) * portion.rawValue
        items[index].selection = ScanReviewMatcher.selection(of: food, grams: grams, id: id)
    }

    /// Replaces an item's food and amount with a choice from the portion picker.
    public func replace(_ selection: FoodSelection, for id: String) {
        guard !isEditingLocked, selection.isValid, let index = items.firstIndex(where: { $0.id == id }) else { return }
        var chosen = selection
        chosen.id = id
        items[index].selection = chosen
        items[index].amountEdited = true
    }

    private var lastRemoval: (item: ScanReviewItem, index: Int)?
    public var canUndoRemoval: Bool { !isEditingLocked && lastRemoval != nil }
    public var saveAction: ScanReviewSaveAction { .action(for: items) }

    public func remove(id: String) {
        guard !isEditingLocked, let index = items.firstIndex(where: { $0.id == id }) else { return }
        lastRemoval = (items.remove(at: index), index)
    }

    public func undoRemoval() {
        guard !isEditingLocked, let removal = lastRemoval else { return }
        items.insert(removal.item, at: min(removal.index, items.count))
        lastRemoval = nil
    }

    /// Adds a food the model missed.
    public func add(_ selection: FoodSelection) {
        guard !isEditingLocked, selection.isValid else { return }
        addedCount += 1
        let id = "added-\(addedCount)"
        var chosen = selection
        chosen.id = id
        items.append(ScanReviewItem(id: id, perceived: nil, candidates: [selection.food], selection: chosen, amountEdited: true))
    }

    // MARK: Saving

    /// Saves once. After a failed save the submitted items stay locked and a retry sends that
    /// exact payload with the same ID.
    public func save() async -> Meal? {
        guard !items.isEmpty, unmatchedCount == 0, let submitted = saveState.begin(items) else { return nil }
        do {
            let meal = try await saveMeal(submitted, requestID)
            saveState.finish(errorKey: nil)
            return meal
        } catch {
            saveState.finish(errorKey: "meals.saveFailed")
            return nil
        }
    }

    nonisolated static func totals(of items: [ScanReviewItem]) -> NutritionValues {
        LedgerMeal.totals(of: items.compactMap(\.selection).map { $0.ledgerItem(id: $0.id) })
    }
}

/// An error may arrive after commit. Keep the first payload until an identical retry confirms the save.
public struct ScanReviewSaveState<Payload: Equatable & Sendable>: Equatable, Sendable {
    public private(set) var submittedPayload: Payload?
    public private(set) var isSaving = false
    public private(set) var didSave = false
    public private(set) var errorKey: String?
    public init() {}
    public var isLocked: Bool { isSaving || didSave }
    public var isEditingLocked: Bool { submittedPayload != nil }
    public mutating func begin(_ payload: Payload) -> Payload? {
        guard !isLocked else { return nil }
        if submittedPayload == nil { submittedPayload = payload }
        isSaving = true
        errorKey = nil
        return submittedPayload
    }
    public mutating func finish(errorKey: String?) {
        guard isSaving else { return }
        isSaving = false
        self.errorKey = errorKey
        didSave = errorKey == nil
    }
}

// MARK: - Camera flow layout and rules

/// Where one food sits in the photo it was named in, normalised to the photo: points are
/// fractions of its width and height, the cut-out radius is a fraction of its width.
/// Live perception returns food items without photo regions, so a live review has no regions
/// and its rows fall back to the plate glyph. Offline fixtures carry regions for the bundled photo.
public struct ScanPhotoRegion: Equatable, Sendable {
    /// Where the sticker and its tag sit while the photo is read.
    public var pin: CGPoint
    /// The centre of the circular cut-out.
    public var center: CGPoint
    /// The cut-out radius, as a fraction of the photo's width.
    public var radius: Double
    /// The sticker's tilt in degrees.
    public var tilt: Double

    public init(pin: CGPoint, center: CGPoint, radius: Double, tilt: Double = 0) {
        self.pin = pin
        self.center = center
        self.radius = radius
        self.tilt = tilt
    }

    /// No place in the photo: the whole photo, cover and centred (a saved meal's items, which
    /// keep no regions).
    public static let wholePhoto = ScanPhotoRegion(pin: CGPoint(x: 0.5, y: 0.5), center: CGPoint(x: 0.5, y: 0.5), radius: 0.5)

    /// The cut-out in pixels of a photo `width` × `height`, kept inside the photo.
    public func pixelRect(width: Double, height: Double) -> CGRect {
        let side = min(2 * radius * width, width, height)
        let x = min(max(0, center.x * width - side / 2), width - side)
        let y = min(max(0, center.y * height - side / 2), height - side)
        return CGRect(x: x, y: y, width: side, height: side)
    }

    /// Whether the tag reads to the left of the sticker (the sticker sits on the photo's right).
    public var tagLeads: Bool { pin.x > 0.55 }
}

/// What the review's main button does: save, or take the user to the foods it still needs.
public enum ScanReviewSaveAction: Equatable, Sendable {
    case save
    case choose(count: Int, firstID: String)

    public static func action(for items: [ScanReviewItem]) -> Self {
        let open = items.filter { !$0.isMatched }
        guard let first = open.first else { return .save }
        return .choose(count: open.count, firstID: first.id)
    }

    public var titleKey: String {
        switch self {
        case .save: return "camera.save"
        case .choose(let count, _): return count == 1 ? "camera.chooseOne" : "camera.chooseMany"
        }
    }

    public var isBlocked: Bool { self != .save }
}

/// Where a saved ingredient came from, drawn as small glyphs on the meal screen.
public enum MealItemSource: String, CaseIterable, Sendable {
    case photo, barcode, label, typed, corrected

    public var symbol: String {
        switch self {
        case .photo: return "camera"
        case .barcode: return "barcode"
        case .label: return "doc.text.viewfinder"
        case .typed: return "character.cursor.ibeam"
        case .corrected: return "pencil"
        }
    }

    public var labelKey: String { "camera.source." + rawValue }

    /// The saved item's origin, then a correction mark when the user changed its amount.
    public static func sources(of item: MealItem, mealHasPhoto: Bool) -> [Self] {
        let origin: Self
        if item.perceived != nil {
            origin = mealHasPhoto ? .photo : .typed
        } else if let foodOrigin = item.foodOrigin {
            origin = foodOrigin
        } else if item.ingredientId?.hasPrefix("off:") == true || item.ingredientId?.hasPrefix("custom:barcode-") == true {
            origin = .barcode
        } else {
            origin = .typed
        }
        let corrected = ["user_corrected", "user_review"].contains(item.gramsSource)
        return corrected ? [origin, .corrected] : [origin]
    }

    /// The meal's headline source: a photo when any item came from it, else the first item's
    /// origin (the prototype's `kind`). A meal with no items is one typed value (a Quick add)
    /// when `typedWhenEmpty`.
    public static func headline(of items: [MealItem], mealHasPhoto: Bool, typedWhenEmpty: Bool = false) -> Self? {
        let all = items.flatMap { sources(of: $0, mealHasPhoto: mealHasPhoto) }
        if all.contains(.photo) { return .photo }
        if items.isEmpty, typedWhenEmpty { return .typed }
        return all.first
    }

    /// Where a diary food came from: read from a label, or found by its barcode (Open Food
    /// Facts, or a food the user made for a barcode). Nil for foods typed in by hand.
    public static func origin(of food: LedgerFood?) -> Self? {
        guard let food else { return nil }
        switch food.source {
        case .imported: return nil
        case .labelScan: return .label
        case .openFoodFacts: return .barcode
        case .user: return food.barcode == nil ? nil : .barcode
        }
    }
}

/// The weigh sheet's ruler: fine steps for small amounts, coarse for plates.
public struct ScanWeighScale: Equatable, Sendable {
    public let step: Double
    public let maximum: Double

    public init(grams: Double, estimate: Double?) {
        let small = max(grams, estimate ?? 0) < 90
        step = small ? 1 : 5
        maximum = max(small ? 200 : 600, (max(grams, estimate ?? 0) / step).rounded(.up) * step)
    }
}


/// A coarse perception label, never a calibrated percentage or nutrition accuracy claim.
public enum ScanConfidenceLevel: String, Equatable, Sendable {
    case low, medium, high

    public init(confidence: Double) {
        self = confidence >= 0.85 ? .high : confidence >= 0.65 ? .medium : .low
    }

    public var bars: Int {
        switch self { case .low: 1; case .medium: 2; case .high: 3 }
    }

    public var reviewKey: String {
        switch self { case .low: "camera.rough"; case .medium: "camera.fair"; case .high: "camera.sure" }
    }

    public var localizationKey: String {
        switch self {
        case .low: return "scan.confidenceLow"
        case .medium: return "scan.confidenceMedium"
        case .high: return "scan.confidenceHigh"
        }
    }
}

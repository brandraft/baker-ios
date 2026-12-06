import Foundation
import Observation
import BakerLedger
import BakerNutrition

extension DevRouteSeed {
    /// Use the diary already on Today to place the Log tools before the food bank is ready.
    public var hasRecentMealsForLog: Bool {
        if !todayMeals.isEmpty { return true }
        guard let first = YouDates.adding(-89, to: todayLog.date) else { return false }
        return weekLogs.contains { (first...todayLog.date).contains($0.date) && weekMealsByLogId[$0.id]?.isEmpty == false }
    }
}

/// The local day and clock carried by one open Log sheet.
public struct FoodLogMoment: Equatable, Sendable {
    public let day: String
    public let time: Date

    public init(day: String, time: Date) {
        self.day = day
        self.time = time
    }

    /// A relative time choice cannot cross midnight on the selected day.
    public static func earlier(than time: Date, minutes: Int) -> Date {
        max(Calendar.current.startOfDay(for: time), time.addingTimeInterval(-Double(minutes * 60)))
    }

    public static func label(_ day: String, today: String, l10n: BakerLocalization) -> String {
        if day == today { return l10n.text("history.today") }
        if day == YouDates.adding(-1, to: today) { return l10n.text("history.yesterday") }
        let short = YouFormat.dayMonth(day)
        return day.prefix(4) == today.prefix(4) ? short : "\(short) \(day.prefix(4))"
    }
}

/// The food search flow: recents and results, a basket of selections, and one save.
/// Numbers shown and saved come from `FoodSelection`, never from typed nutrition.
@MainActor @Observable
public final class FoodLogModel {
    public enum LoadState: Equatable, Sendable { case loading, ready, failed }

    public private(set) var loadState: LoadState = .loading
    public private(set) var recents: [FoodSearchResult] = []
    public private(set) var results: [FoodSearchResult] = []
    /// "Again": saved meals that one tap logs again.
    public var recentMeals: [Meal] { repeatAction == nil ? [] : library?.recentMeals ?? [] }
    /// The meal being logged again; set until it saves, kept after a failure so only it can retry.
    public private(set) var repeatingID: String?
    public private(set) var repeatFailed = false
    private var repeatAction: (@MainActor (String, String, FoodLogMoment) async throws -> Meal)?
    /// Its own ID, so a repeat can never collide with this sheet's meal being built.
    private let repeatRequestID = UUID().uuidString.lowercased()

    /// Logs `meal` again. One at a time; a failed repeat can be retried with the same ID.
    public func repeatMeal(_ meal: Meal) async -> Meal? {
        guard let repeatAction, !hasDraft, !saveState.isEditingLocked,
              repeatingID == nil || (repeatFailed && repeatingID == meal.id) else { return nil }
        repeatingID = meal.id
        repeatFailed = false
        do {
            let saved = try await repeatAction(meal.id, repeatRequestID, moment)
            repeatingID = nil
            return saved
        } catch {
            repeatFailed = true
            return nil
        }
    }
    public var customFoods: [Food] { library?.customFoods ?? [] }
    public var recipes: [Food] { library?.recipes ?? [] }
    public var recipeShelf: [FoodSearchResult] {
        recipes.prefix(8).map { FoodSearchResult(food: $0, score: 0, lastServing: library?.history.entries[$0.id]?.lastServing) }
    }
    /// Every saved recipe, without the 8-row inline shelf cap, for the full Recipes sheet.
    public var allRecipeResults: [FoodSearchResult] {
        recipes.map { FoodSearchResult(food: $0, score: 0, lastServing: library?.history.entries[$0.id]?.lastServing) }
    }
    public func recipe(id: String) -> LedgerRecipe? { library?.recipeDefinitions[id] }
    public func customDefinition(id: String) -> LedgerFood? { library?.customDefinitions[id] }
    private var recipeService: FoodBankMealService?

    public func saveRecipe(_ draft: RecipeDraft) async throws {
        guard let recipeService else { throw FoodBankMealError.invalidSelection }
        let food = try await recipeService.saveRecipe(draft)
        let ingredients = Set(draft.ingredients.map(\.id))
        if !draft.isEditing, let first = basket.firstIndex(where: { ingredients.contains($0.id) }) {
            basket.removeAll { ingredients.contains($0.id) }
            basket.insert(.defaultSelection(of: food), at: first)
            basketReviews = basketReviews.filter { !ingredients.contains($0.key) }
            if basketReviews.isEmpty { basketAnalysis = nil }
            clearRemoval()
        }
        await reload()
    }

    public func deleteRecipe(id: String) async throws {
        guard let recipeService else { throw FoodBankMealError.invalidSelection }
        try await recipeService.deleteRecipe(id: id)
        await reload()
    }

    public private(set) var deletionFailed = false
    public private(set) var isDeleting = false
    public private(set) var basket: [FoodSelection]
    public private(set) var saveState = ScanReviewSaveState<[FoodSelection]>()
    private var estimatingPart: LocalMealLine?
    public var isEstimating: Bool { estimatingPart != nil }
    public var hasDraft: Bool { !basket.isEmpty || localDraft != nil }
    public private(set) var localDraft: LocalMealDraft?
    private var draftReviews: [String: ScanReviewItem] = [:]
    private var basketReviews: [String: ScanReviewItem] = [:]
    private var draftAnalysis: MealAnalysis?
    private var basketAnalysis: MealAnalysis?
    public var draftReviewedCount: Int {
        localDraft?.lines.filter { draftReviews[$0.id] != nil }.count ?? 0
    }
    private var queryValue = ""
    public var query: String {
        get { queryValue }
        set {
            guard !isEstimating, !saveState.isEditingLocked, newValue != queryValue else { return }
            queryValue = newValue
            refreshResults()
        }
    }

    /// How many foods the bundled bank holds ("5 of 11,800").
    public private(set) var bankMatchCount = 0
    public var ownResults: [FoodSearchResult] { results.filter { library?.isOwnFood(id: $0.food.id) == true } }
    public var bankResults: [FoodSearchResult] { results.filter { library?.isOwnFood(id: $0.food.id) != true } }
    public var bankFoodCount: Int { library?.bank.foods.count ?? 0 }

    /// The meal time choices, in minutes before the sheet opened.
    public static let mealTimes = [0, 30, 60, 120]
    /// The selected preset in minutes ago, or `nil` when a custom clock time was picked.
    public private(set) var minutesAgo: Int? = 0
    public private(set) var moment: FoodLogMoment
    public var destinationDay: String { moment.day }
    public var loggedAt: Date { moment.time }
    public let today: String
    private var timeBeforeOffset: Date
    public var destinationCalories: Double { library?.dayCalories[destinationDay] ?? 0 }

    public func selectDay(_ day: String, now: Date = Date(), timeZone: TimeZone = .current) {
        guard day != destinationDay, LedgerDay.isValid(day), day <= today,
              !saveState.isEditingLocked, repeatingID == nil, !isEstimating else { return }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let date = YouDates.date(day),
              let localDay = calendar.date(from: YouDates.calendar.dateComponents([.year, .month, .day], from: date)) else { return }
        func moveClock(_ date: Date) -> Date {
            let clock = calendar.dateComponents([.hour, .minute, .second], from: date)
            let moved = calendar.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0,
                                      second: clock.second ?? 0, of: localDay) ?? localDay
            return calendar.isDate(moved, inSameDayAs: localDay) ? moved : localDay
        }
        let ceiling = day == LedgerDay.string(for: now, timeZone: timeZone) ? now : .distantFuture
        moment = FoodLogMoment(day: day, time: min(moveClock(loggedAt), ceiling))
        timeBeforeOffset = min(moveClock(timeBeforeOffset), ceiling)
    }

    public func selectMinutesAgo(_ minutes: Int) {
        guard Self.mealTimes.contains(minutes), !saveState.isEditingLocked, repeatingID == nil else { return }
        minutesAgo = minutes
        let time = FoodLogMoment.earlier(than: timeBeforeOffset, minutes: minutes)
        moment = FoodLogMoment(day: destinationDay, time: time)
    }

    /// The clock range allowed for the destination day: 00:00 through 23:59:59 on past days,
    /// or 00:00 through the current time on today.
    public func timeRange(now: Date = Date(), timeZone: TimeZone = .current) -> ClosedRange<Date> {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let start: Date = {
            if let date = YouDates.date(destinationDay),
               let localDay = calendar.date(from: YouDates.calendar.dateComponents([.year, .month, .day], from: date)) {
                return localDay
            }
            return calendar.startOfDay(for: loggedAt)
        }()
        // End at 23:59:59 (1 s before next midnight) so timestamps in the final minute (e.g. 23:59:30)
        // stay within bounds instead of causing DatePicker to clamp on presentation.
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: start).map { $0.addingTimeInterval(-1) } ?? start
        let ceiling: Date
        if destinationDay == LedgerDay.string(for: now, timeZone: timeZone) {
            // Live today: advance the upper bound as minutes pass while the sheet is open.
            ceiling = min(endOfDay, max(now, timeBeforeOffset))
        } else if destinationDay == today {
            // Fixture clock or midnight rollover: cap at the sheet's opening time on its own `today`.
            ceiling = min(endOfDay, timeBeforeOffset)
        } else {
            ceiling = endOfDay
        }
        return start...max(start, ceiling)
    }

    /// Sets an arbitrary meal time on the destination day, clamped to `timeRange`.
    public func selectTime(_ time: Date, now: Date = Date(), timeZone: TimeZone = .current) {
        guard !saveState.isEditingLocked, repeatingID == nil else { return }
        let range = timeRange(now: now, timeZone: timeZone)
        let clamped = min(max(time, range.lowerBound), range.upperBound)
        minutesAgo = nil
        moment = FoodLogMoment(day: destinationDay, time: clamped)
    }

    public private(set) var yours: [FoodSearchResult] = []

    private var library: FoodLibrary?
    private let loadLibrary: @MainActor () async throws -> FoodLibrary
    private let deleteFood: (@MainActor (String) async throws -> Void)?
    private let saveReviewedMeal: (@MainActor ([ScanReviewItem], MealAnalysis, String, FoodLogMoment) async throws -> Meal)?
    private let saveMeal: @MainActor ([FoodSelection], String, FoodLogMoment) async throws -> Meal
    /// One ID per meal being built, so a retried save cannot log the meal twice.
    public let requestID: String

    public convenience init(
        basket: [FoodSelection] = [],
        requestID: String = UUID().uuidString.lowercased(),
        loadLibrary: @escaping @MainActor () async throws -> FoodLibrary,
        deleteFood: (@MainActor (String) async throws -> Void)? = nil,
        saveReviewedMeal: (@MainActor ([ScanReviewItem], MealAnalysis, String) async throws -> Meal)? = nil,
        saveMeal: @escaping @MainActor ([FoodSelection], String) async throws -> Meal
    ) {
        let now = Date()
        let today = YouDates.today(now: now)
        self.init(basket: basket, requestID: requestID, moment: FoodLogMoment(day: today, time: now), today: today,
                  loadLibrary: loadLibrary, deleteFood: deleteFood,
                  saveReviewedMeal: saveReviewedMeal.map { save in { items, analysis, id, _ in try await save(items, analysis, id) } },
                  saveMeal: { selections, id, _ in try await saveMeal(selections, id) })
    }

    init(
        basket: [FoodSelection] = [],
        requestID: String = UUID().uuidString.lowercased(),
        moment: FoodLogMoment, today: String,
        loadLibrary: @escaping @MainActor () async throws -> FoodLibrary,
        deleteFood: (@MainActor (String) async throws -> Void)? = nil,
        saveReviewedMeal: (@MainActor ([ScanReviewItem], MealAnalysis, String, FoodLogMoment) async throws -> Meal)? = nil,
        saveMeal: @escaping @MainActor ([FoodSelection], String, FoodLogMoment) async throws -> Meal
    ) {
        self.moment = moment
        self.today = today
        self.timeBeforeOffset = moment.time
        self.basket = basket
        self.requestID = requestID
        self.loadLibrary = loadLibrary
        self.saveMeal = saveMeal
        self.saveReviewedMeal = saveReviewedMeal
        self.deleteFood = deleteFood
    }

    /// A model over `service` saving to `day` at `loggedAt`.
    public convenience init(service: FoodBankMealService, day: String, loggedAt: Date, mealType: MealType = .snack,
                            basket: [FoodSelection] = [], today: String = YouDates.today()) {
        let destination = LedgerDay.isValid(day) ? min(day, today) : today
        let time = MealEntryDate.initialDate(selectedDay: destination, now: loggedAt)
        self.init(
            basket: basket, moment: FoodLogMoment(day: destination, time: time), today: today,
            loadLibrary: { try await service.library() },
            deleteFood: { try await service.deleteCustomFood(id: $0) },
            saveReviewedMeal: { items, analysis, id, moment in
                try await service.saveReviewed(items, analysis: analysis, id: id, day: moment.day, loggedAt: moment.time, mealType: mealType)
            },
            saveMeal: { selections, id, moment in
                try await service.save(selections, id: id, day: moment.day, loggedAt: moment.time, mealType: mealType)
            }
        )
        recipeService = service
        repeatAction = { source, id, moment in
            try await service.repeatMeal(source, id: id, day: moment.day, loggedAt: moment.time)
        }
    }

    public var newFoodName: String { results.isEmpty ? query.trimmingCharacters(in: .whitespacesAndNewlines) : "" }

    public var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public func load() async {
        guard library == nil else { return }
        loadState = .loading
        do {
            let library = try await loadLibrary()
            self.library = library
            recents = library.recents()
            yours = library.yours(excluding: recents)
            loadState = .ready
            refreshResults()
        } catch {
            loadState = .failed
        }
    }

    /// Reads the library again (after a custom food was saved) without a loading state.
    public func reload() async {
        guard let library = try? await loadLibrary() else { return }
        self.library = library
        recents = library.recents()
        yours = library.yours(excluding: recents)
        loadState = .ready
        refreshResults(preservingDraft: true)
    }

    public func canDelete(_ food: Food) -> Bool {
        deleteFood != nil && customFoods.contains { $0.id == food.id } && !isDeleting && !saveState.isEditingLocked
    }

    public func delete(_ food: Food) async {
        guard canDelete(food), let deleteFood else { return }
        isDeleting = true
        deletionFailed = false
        defer { isDeleting = false }
        do {
            try await deleteFood(food.id)
            library = library?.removingCustomFood(id: food.id)
            recents = library?.recents() ?? []
            yours = library?.yours(excluding: recents) ?? []
            refreshResults()
        } catch { deletionFailed = true }
    }

    public func search(_ query: String) -> [FoodSearchResult] { library?.search(query) ?? [] }

    public func food(id: String) -> Food? { library?.food(id: id) }

    /// The top result for `query` as a selection; dev routes and fixtures build from this.
    public func topMatch(_ query: String, portion: String? = nil, quantity: Double = 1) -> FoodSelection? {
        guard let food = library?.search(query, limit: 1).first?.food else { return nil }
        let chosen = portion.flatMap { label in food.portions.first { $0.label == label } } ?? FoodSelection.defaultPortion(of: food)
        return FoodSelection(food: food, portion: chosen, quantity: quantity)
    }

    /// Describe reads its words like the search does, and also when they name a single food
    /// the search would only list ("banana"), so the describe screen always has a draft.
    public func readDescription(_ words: String) {
        guard !isEstimating, !saveState.isEditingLocked else { return }
        query = words
        if localDraft == nil, isSearching, let library {
            localDraft = LocalMealReader.read(words, library: library)
        }
    }

    private func refreshResults(preservingDraft: Bool = false) {
        let keepDraft = preservingDraft && localDraft != nil && isSearching
        if !keepDraft {
            draftReviews = [:]
            draftAnalysis = nil
            localDraft = nil
        }
        guard let library, isSearching else {
            results = []
            bankMatchCount = 0
            return
        }
        bankMatchCount = library.bank.matchCount(query)
        results = library.search(query)
    }

    /// A newly created/confirmed food can resolve an unknown part without duplicating it.
    public func draftChoice(for food: Food) -> FoodSelection? {
        guard let library else { return nil }
        for line in localDraft?.lines ?? [] where line.selection == nil {
            if var selection = LocalMealReader.read(line.text, library: library).selections.first,
               selection.food.id == food.id {
                selection.id = line.id
                return selection
            }
        }
        return nil
    }

    public func replaceDraftLine(id: String, selection: FoodSelection) {
        guard !isEstimating, !saveState.isEditingLocked, selection.isValid, let index = localDraft?.lines.firstIndex(where: { $0.id == id }) else { return }
        var chosen = selection; chosen.id = id
        localDraft?.lines[index].selection = chosen
        localDraft?.lines[index].isVague = false
        if var review = draftReviews[id] { review.selection = chosen; review.amountEdited = true; draftReviews[id] = review }
    }

    public func removeDraftLine(id: String) {
        guard !isEstimating, !saveState.isEditingLocked else { return }
        localDraft?.lines.removeAll { $0.id == id }
        draftReviews[id] = nil
        if localDraft?.lines.isEmpty == true { query = "" }
    }

    #if DEBUG
    /// Seeds the already analysed whole-description route without running the local matcher.
    public func prepareDescriptionReviewFixture(_ words: String) -> LocalMealLine? {
        queryValue = words
        let line = LocalMealLine(id: "unmatched-draft", text: words, selection: nil, isVague: false)
        localDraft = LocalMealDraft(lines: [line])
        estimatingPart = line
        return line
    }
    #endif

    /// Freezes the exact local draft while the explicitly requested gap is being reviewed.
    /// Any line that still needs an estimate can be the gap, so describe can estimate a vague
    /// portion while another line still waits for its food.
    public func beginEstimate(_ part: LocalMealLine) -> Bool {
        guard !isEstimating, !saveState.isEditingLocked, saveReviewedMeal != nil,
              localDraft?.estimatePart(originalText: query) == part
                || (part.needsEstimate && localDraft?.lines.contains(part) == true) else { return false }
        estimatingPart = part
        return true
    }

    public func cancelEstimate() { estimatingPart = nil }

    /// Only confirmed review items can replace a gap. Nothing is persisted here.
    public func acceptEstimate(_ items: [ScanReviewItem], analysis: MealAnalysis, replacing id: String) {
        guard let pending = estimatingPart, pending.id == id,
              analysis.source == .description,
              pending.text.trimmingCharacters(in: .whitespacesAndNewlines) == analysis.text?.trimmingCharacters(in: .whitespacesAndNewlines),
              saveReviewedMeal != nil, !saveState.isEditingLocked, !items.isEmpty, items.allSatisfy(\.isMatched),
              let draft = localDraft,
              let index = id == "unmatched-draft" ? (draft.selections.isEmpty ? 0 : nil) : draft.lines.firstIndex(where: { $0.id == id }) else { return }
        let lines = items.enumerated().map { offset, item -> LocalMealLine in
            let newID = "\(id)-review-\(offset)"
            var review = item; review.id = newID; review.selection?.id = newID
            draftReviews[newID] = review
            return LocalMealLine(id: newID, text: item.perceived?.description ?? item.selection?.food.name ?? "", selection: review.selection, isVague: false)
        }
        if id == "unmatched-draft" { localDraft?.lines = lines }
        else { localDraft?.lines.replaceSubrange(index...index, with: lines) }
        draftAnalysis = analysis
        estimatingPart = nil
    }

    @discardableResult
    public func addDraft() -> Bool {
        guard !isEstimating, !saveState.isEditingLocked, let draft = localDraft, draft.canAdd else { return false }
        for line in draft.lines {
            guard var selection = line.selection else { continue }
            let newID = UUID().uuidString.lowercased(); selection.id = newID
            basket.append(selection)
            if var review = draftReviews[line.id] {
                review.id = newID; review.selection = selection; basketReviews[newID] = review
            }
        }
        if let draftAnalysis { basketAnalysis = draftAnalysis }
        query = ""
        return true
    }

    public var canSaveDraft: Bool {
        basket.isEmpty && localDraft?.canAdd == true && localDraft?.gap == nil && !isEstimating
    }

    public func saveDraft() async -> Meal? {
        guard canSaveDraft, let draft = localDraft else { return nil }
        return await submit(draft.selections, reviews: draftReviews, analysis: draftAnalysis)
    }

    /// Again uses the saved portion snapshot even if the library definition changed or disappeared.
    public func editAndRepeat(_ meal: Meal) -> Bool {
        guard !hasDraft, !saveState.isEditingLocked, repeatingID == nil,
              let items = library?.againItems[meal.id] else { return false }
        basket = items.map { FoodSelection(repeating: $0, library: library) }
        return true
    }

    // MARK: Basket

    public var basketTotals: NutritionValues {
        LedgerMeal.totals(of: basket.enumerated().map { $1.ledgerItem(id: "\($0)") })
    }

    public var basketGrams: Double { basket.reduce(0) { $0 + $1.grams } }

    public func stageConfirmedProduct(_ food: Food, grams: Double) {
        guard ProductPortion.canAdd(grams: grams) else { return }
        if let line = draftChoice(for: food) {
            replaceDraftLine(id: line.id, selection: line.weighing(grams))
        } else {
            add(FoodSelection.defaultSelection(of: food).weighing(grams))
        }
    }

    public var canSaveSingleFood: Bool {
        !hasDraft && !isEstimating && repeatingID == nil && !saveState.isEditingLocked
    }

    /// Only an uncertain write needs a basket. Retry uses the original portion and request ID.
    public func saveSingleFood(_ selection: FoodSelection) async -> Meal? {
        guard canSaveSingleFood, selection.isValid else { return nil }
        let meal = await submit([selection], reviews: [:], analysis: nil)
        if meal == nil { basket = [selection] }
        return meal
    }

    public func add(_ selection: FoodSelection) {
        guard selection.isValid, !saveState.isEditingLocked else { return }
        basket.append(selection)
    }

    public func updateBasketLine(_ selection: FoodSelection) {
        guard selection.isValid, !saveState.isEditingLocked,
              let index = basket.firstIndex(where: { $0.id == selection.id }) else { return }
        basket[index] = selection
        basketReviews[selection.id]?.selection = selection
        basketReviews[selection.id]?.amountEdited = true
    }

    private var lastRemoval: (index: Int, line: FoodSelection, review: ScanReviewItem?)?
    public var removedName: String? { lastRemoval?.line.food.name }

    public func remove(id: String) {
        guard !saveState.isEditingLocked, let index = basket.firstIndex(where: { $0.id == id }) else { return }
        lastRemoval = (index, basket.remove(at: index), basketReviews.removeValue(forKey: id))
    }

    public func undoRemoval() {
        guard let lastRemoval, !saveState.isEditingLocked else { return }
        basket.insert(lastRemoval.line, at: min(lastRemoval.index, basket.count))
        basketReviews[lastRemoval.line.id] = lastRemoval.review
        self.lastRemoval = nil
    }

    public func clearRemoval() { lastRemoval = nil }

    public var canSave: Bool { !isEstimating && localDraft == nil && !basket.isEmpty && !saveState.isLocked }

    /// Saves the basket once. After a failed save the submitted basket stays locked and a retry
    /// sends that exact payload with the same ID.
    public func save() async -> Meal? {
        guard canSave else { return nil }
        return await submit(basket, reviews: basketReviews, analysis: basketAnalysis)
    }

    private func submit(_ selections: [FoodSelection], reviews: [String: ScanReviewItem], analysis: MealAnalysis?) async -> Meal? {
        guard let submitted = saveState.begin(selections) else { return nil }
        do {
            let meal: Meal
            if let analysis, let saveReviewedMeal, !reviews.isEmpty {
                let items = submitted.map { selection in
                    reviews[selection.id] ?? ScanReviewItem(id: selection.id, perceived: nil, candidates: [selection.food], selection: selection, amountEdited: true)
                }
                meal = try await saveReviewedMeal(items, analysis, requestID, moment)
            } else {
                meal = try await saveMeal(submitted, requestID, moment)
            }
            saveState.finish(errorKey: nil)
            return meal
        } catch {
            saveState.finish(errorKey: "meals.saveFailed")
            return nil
        }
    }
}

/// How a saved or chosen serving reads: `1 cup`, `1.5 × 1 cup`, `150 g`.
public enum FoodServingText {
    public static func serving(label: String, quantity: Double, formatter: NutritionFormatter = NutritionFormatter()) -> String {
        if label == FoodPortion.hundredGrams.label {
            return "\(formatter.number(quantity * 100)) g"
        }
        return quantity == 1 ? label : "\(formatter.number(quantity)) × \(label)"
    }

    /// The serving with its weight, e.g. `1.5 × 1 cup · 237 g`; just the weight when there is
    /// no serving or the serving is already a weight.
    public static func detail(label: String?, quantity: Double?, grams: Double, formatter: NutritionFormatter = NutritionFormatter()) -> String {
        let weight = "\(formatter.number(grams)) g"
        guard let label, label != FoodPortion.hundredGrams.label else { return weight }
        return "\(serving(label: label, quantity: quantity ?? 1, formatter: formatter)) · \(weight)"
    }

    /// Steps of half a serving, never below a quarter.
    public static func stepped(_ quantity: Double, by direction: Int) -> Double {
        let step = 0.5
        let next = ((quantity / step).rounded(direction > 0 ? .down : .up) + Double(direction.signum())) * step
        return max(0.25, next)
    }
}

// MARK: - Log screens (S4)

/// The portion sheet's scale. It weighs in grams, or counts a household portion when a
/// portion's weight falls between gram steps ("1 banana" is 118 g, off the 5 g step).
/// Every number comes from the food's per-100 g values and the grams, never from a model.
public struct PortionScale: Equatable, Sendable {
    public enum Unit: Hashable, Sendable {
        case grams
        case portion(FoodPortion)
    }

    public struct Ruler: Equatable, Sendable {
        public let range: ClosedRange<Double>
        public let step: Double
        public let major: Int
    }

    /// A household amount offered as a chip: `quantity` × `portion`.
    public struct Chip: Equatable, Hashable, Sendable {
        public let portion: FoodPortion
        public let quantity: Double
        public var grams: Double { portion.grams * quantity }
    }

    public let food: Food
    public private(set) var unit: Unit
    /// Grams in `.grams`, a count of the portion otherwise.
    public private(set) var value: Double
    /// The portion the food is usually logged in, for the gram ruler's length.
    private let usualGrams: Double

    /// From a search row the scale opens on the grams; from a line already in the meal it
    /// keeps the line's household portion.
    public init(selection: FoodSelection, startInGrams: Bool) {
        food = selection.food
        usualGrams = FoodSelection.defaultSelection(of: selection.food).grams
        if startInGrams || selection.portion == .hundredGrams {
            unit = .grams
            value = selection.grams
        } else {
            unit = .portion(selection.portion)
            value = selection.quantity
        }
    }

    public var grams: Double {
        switch unit {
        case .grams: return LedgerFoodRounding.grams(value)
        case .portion(let portion): return LedgerFoodRounding.grams(portion.grams * value)
        }
    }

    public var ruler: Ruler { Self.ruler(for: unit, usualGrams: usualGrams, value: value) }

    /// Grams: 5 g steps up to three usual portions (at least 300 g), 10 g steps past 800 g.
    /// Household portions: quarters, halves for countable things, eighths of a cup.
    public static func ruler(for unit: Unit, usualGrams: Double, value: Double) -> Ruler {
        switch unit {
        case .grams:
            let longest = max(300, (usualGrams * 3 / 100).rounded(.up) * 100, (value / 100).rounded(.up) * 100)
            let upper = min(FoodSelection.maximumGrams, longest)
            return Ruler(range: 0...upper, step: upper > 800 ? 10 : 5, major: 10)
        case .portion(let portion):
            let words = FoodSearchText.tokens(portion.label)
            if words.contains(where: { $0.hasPrefix("tbsp") || $0.hasPrefix("tablespoon") }) {
                return Ruler(range: 0...16, step: 0.5, major: 4)
            }
            if words.contains(where: { $0.hasPrefix("cup") }) { return Ruler(range: 0...4, step: 0.125, major: 8) }
            if words.contains(where: { ["egg", "eggs", "slice", "slices", "date", "dates", "pat", "pats"].contains($0) }) {
                return Ruler(range: 0...10, step: 0.5, major: 2)
            }
            return Ruler(range: 0...6, step: 0.25, major: 4)
        }
    }

    /// The usual portion first, then each other household portion once, then 100 g.
    public var chips: [Chip] {
        let usual = FoodSelection.defaultSelection(of: food)
        var out = [Chip(portion: usual.portion, quantity: usual.quantity)]
        for portion in food.portions where portion != .hundredGrams && portion != usual.portion {
            out.append(Chip(portion: portion, quantity: 1))
        }
        if usual.portion != .hundredGrams { out.append(Chip(portion: .hundredGrams, quantity: 1)) }
        return out
    }

    /// A chip is on when the scale weighs exactly its grams.
    public func isOn(_ chip: Chip) -> Bool { abs(chip.grams - grams) < 0.5 }

    /// The household words for the weight ("1 banana") when it matches a household chip.
    public var household: Chip? {
        if case .portion(let portion) = unit { return Chip(portion: portion, quantity: value) }
        return chips.first { $0.portion != .hundredGrams && isOn($0) }
    }

    /// Drag or VoiceOver: a new value in the current unit.
    public mutating func set(_ newValue: Double) {
        value = min(ruler.range.upperBound, max(0, newValue))
    }

    /// Typed grams always weigh, whatever the unit was.
    public mutating func setGrams(_ grams: Double) {
        unit = .grams
        value = min(FoodSelection.maximumGrams, max(0, grams))
    }

    /// A chip stays on the gram scale when its weight lands on a gram step; otherwise the
    /// scale switches to counting that portion.
    public mutating func choose(_ chip: Chip) {
        if chip.portion == .hundredGrams || unit == .grams && Self.isOnStep(chip.grams, ruler: Self.ruler(for: .grams, usualGrams: usualGrams, value: chip.grams)) {
            setGrams(chip.grams)
        } else {
            unit = .portion(chip.portion)
            value = chip.quantity
        }
    }

    static func isOnStep(_ grams: Double, ruler: Ruler) -> Bool {
        let steps = grams / ruler.step
        return abs(steps - steps.rounded()) < 1e-6
    }

    /// The line to add: a household portion when the weight is one, so the diary keeps
    /// "1 banana"; otherwise grams.
    public func selection(id: String) -> FoodSelection {
        if let chip = household {
            return FoodSelection(id: id, food: food, portion: chip.portion, quantity: chip.quantity)
        }
        return FoodSelection(id: id, food: food, portion: .hundredGrams, quantity: grams / 100)
    }
}

/// How search results read: which words are bold and which spelling was used.
public enum LogSearchText {
    /// Each query word is bolded where a word of the name starts with it, first match only.
    public static func highlights(in name: String, tokens: [String]) -> [Range<String.Index>] {
        let words = wordRanges(name)
        var out: [Range<String.Index>] = []
        for token in tokens where !token.isEmpty {
            for word in words {
                let folded = FoodSearchText.fold(String(name[word]))
                guard folded.hasPrefix(token), !out.contains(where: { $0.overlaps(word) }) else { continue }
                let end = name.index(word.lowerBound, offsetBy: min(token.count, name.distance(from: word.lowerBound, to: word.upperBound)))
                out.append(word.lowerBound..<end)
                break
            }
        }
        return out.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// The query as the search read it ("ryce" → "rice") when a word was only matched by its
    /// one-letter correction in the top result's name; nil when every word matched as typed.
    public static func correction(query: String, topName: String?) -> String? {
        guard let topName else { return nil }
        let tokens = FoodSearchText.tokens(query)
        let words = FoodSearchText.tokens(topName)
        var changed = false
        let fixed = tokens.map { token -> String in
            guard token.count >= 3, !words.contains(where: { $0.hasPrefix(token) || FoodSearchText.stem($0) == FoodSearchText.stem(token) }),
                  let word = words.first(where: { oneEdit(token, $0) }) else { return token }
            changed = true
            return word
        }
        return changed ? fixed.joined(separator: " ") : nil
    }

    static func oneEdit(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs), b = Array(rhs)
        guard a != b, abs(a.count - b.count) <= 1 else { return false }
        var i = 0, j = 0, edits = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] { i += 1; j += 1; continue }
            edits += 1
            if edits > 1 { return false }
            if a.count > b.count { i += 1 } else if a.count < b.count { j += 1 } else { i += 1; j += 1 }
        }
        return edits + (a.count - i) + (b.count - j) <= 1
    }

    private static func wordRanges(_ text: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        var start: String.Index?
        for index in text.indices {
            let isWord = text[index].isLetter || text[index].isNumber
            if isWord, start == nil { start = index }
            if !isWord, let begin = start { out.append(begin..<index); start = nil }
        }
        if let begin = start { out.append(begin..<text.endIndex) }
        return out
    }
}

/// A gram field keeps the amount it showed on focus until the user enters a replacement.
public struct GramFieldInput: Equatable, Sendable {
    public private(set) var text: String
    public private(set) var prompt: String?
    private var typed = false
    private var wasTyped = false
    private var editedSinceFocus = false

    public init(_ text: String) { self.text = text }

    public var amount: String { text.isEmpty && !editedSinceFocus ? prompt ?? "" : text }

    public var grams: Double? {
        guard let grams = BakerDecimalParser.parse(amount), grams > 0,
              grams <= FoodSelection.maximumGrams else { return nil }
        return grams
    }

    public func selection(on scale: PortionScale, id: String) -> FoodSelection? {
        guard let grams else { return nil }
        var draft = scale
        if draft.grams != grams { draft.setGrams(grams) }
        var selection = draft.selection(id: id)
        // The ruler highlights nearby household portions. Saving typed grams needs an exact match.
        if selection.grams != draft.grams {
            selection = FoodSelection(id: id, food: draft.food, portion: .hundredGrams, quantity: draft.grams / 100)
        }
        return selection.isValid ? selection : nil
    }

    public mutating func focus() {
        editedSinceFocus = false
        wasTyped = typed
        let entry = TrainingFieldEntry.focused(text, typed: typed)
        prompt = text
        text = entry.text
    }

    public mutating func edit(_ value: String) {
        guard value != text else { return }
        text = value
        editedSinceFocus = true
        typed = !value.isEmpty || wasTyped
    }

    public mutating func end(formatted: String? = nil) {
        if let formatted, let grams, BakerDecimalParser.parse(formatted) == LedgerFoodRounding.grams(grams) {
            text = formatted
        } else {
            text = amount
        }
        prompt = nil
    }
}

/// Quick add: calories typed on a keypad, or macros the calories follow from (4/4/9).
public struct QuickAddEntry: Equatable, Sendable {
    public enum Field: Hashable, Sendable { case calories, protein, carbs, fat }

    public var calories = ""
    public var protein = ""
    public var carbs = ""
    public var fat = ""
    public var active: Field = .calories

    public init(calories: Double = 0, protein: Double = 0, carbs: Double = 0, fat: Double = 0) {
        func text(_ value: Double) -> String { value > 0 ? CustomFoodDraft.format(value) : "" }
        self.calories = text(calories)
        self.protein = text(protein)
        self.carbs = text(carbs)
        self.fat = text(fat)
    }

    public var nutritionTexts: [String] { [calories, protein, carbs, fat] }

    public func text(_ field: Field) -> String {
        switch field {
        case .calories: calories
        case .protein: protein
        case .carbs: carbs
        case .fat: fat
        }
    }

    public func number(_ field: Field) -> Double { BakerDecimalParser.parse(text(field)) ?? 0 }

    /// Typed calories, or the calories of the typed macros.
    public var total: Double {
        ManualNutritionInput.quickEnergy(calories: number(.calories), protein: number(.protein), carbs: number(.carbs), fat: number(.fat))
    }

    /// No calories typed, so the hero shows what the macros add up to.
    public var isFromMacros: Bool { number(.calories) == 0 && total > 0 }

    public var canSave: Bool {
        let fields: [(String, Double)] = [(calories, ManualNutritionInput.caloriesRange.upperBound),
                                          (protein, ManualNutritionInput.proteinRange.upperBound),
                                          (carbs, ManualNutritionInput.carbsRange.upperBound),
                                          (fat, ManualNutritionInput.fatRange.upperBound)]
        return total > 0 && fields.allSatisfy { text, limit in
            text.isEmpty || BakerDecimalParser.parse(text).map { $0 <= limit } == true
        }
    }

    /// One keypad press on the active field. Returns false when the key does nothing.
    @discardableResult
    public mutating func press(_ key: String) -> Bool {
        let limit: Double
        switch active {
        case .calories: limit = ManualNutritionInput.caloriesRange.upperBound
        case .protein: limit = ManualNutritionInput.proteinRange.upperBound
        case .carbs: limit = ManualNutritionInput.carbsRange.upperBound
        case .fat: limit = ManualNutritionInput.fatRange.upperBound
        }
        guard let next = ManualNutritionInput.keypadText(text(active), pressing: key, decimal: active != .calories, limit: limit) else { return false }
        switch active {
        case .calories: calories = next
        case .protein: protein = next
        case .carbs: carbs = next
        case .fat: fat = next
        }
        return true
    }
}

extension FoodLogModel {
    public static func hasHundredGramBasis(_ results: [FoodSearchResult]) -> Bool {
        !results.isEmpty && results.allSatisfy {
            FoodSelection.remembered($0.lastServing, of: $0.food).grams == 100
        }
    }
}

extension FoodLogModel {
    /// The whole recipe as the editor would save it (reference 35's total line), or nil while a value is invalid.
    public static func recipeTotals(_ draft: RecipeDraft, at date: Date = Date()) -> NutritionValues? {
        guard let recipe = draft.definition(at: date) else { return nil }
        return recipe.ingredients.reduce(NutritionValues(calories: 0, protein: 0, carbs: 0, fat: 0)) { sum, item in
            let factor = item.grams / 100
            return NutritionValues(calories: sum.calories + item.per100g.calories * factor,
                                   protein: sum.protein + item.per100g.protein * factor,
                                   carbs: sum.carbs + item.per100g.carbs * factor,
                                   fat: sum.fat + item.per100g.fat * factor)
        }
    }
}

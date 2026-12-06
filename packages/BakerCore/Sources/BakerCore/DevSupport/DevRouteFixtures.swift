import Foundation
import BakerNutrition

/// Review states dev routes and screenshots can open directly.
public enum ScanReviewDevStage: String, CaseIterable, Sendable {
    /// The first item's sheet: alternatives, search, grams and remove.
    case changeMatch = "ScanChangeMatch"
    case weigh = "ScanItem"
    case photoReview = "ScanReviewPhoto"
}


/// Food search stages that dev routes and screenshots can open directly. Raw values are
/// the screen names.
public enum FoodSearchStage: String, CaseIterable, Sendable {
    case recents = "FoodSearch"
    case results = "FoodResults"
    case typo = "FoodTypo"
    case localList = "FoodLocalList"
    case reviewedList = "FoodReviewedList"
    case localEdit = "FoodLocalEdit"
    case localPortion = "FoodLocalPortion"
    case gapReview = "FoodGapReview"
    case vagueList = "FoodVagueList"
    case noProvider = "FoodNoProvider"
    case cameraPlate = "FoodCameraPlate"
    case cameraDraft = "FoodCameraDraft"
    case cameraDetected = "FoodCameraDetected"
    case typeNumber = "FoodTypeNumber"
    case portion = "FoodPortion"
    /// The search with a filled basket bar.
    case basket = "FoodBasket"
    /// The basket opened for review.
    case basketReview = "FoodBasketReview"
    case basketCrossing = "FoodBasketCrossing"
    case recipes = "RecipeShelf"
    case recipeEditor = "RecipeEditor"
    /// "Describe a meal" opened with a typed description.
    case describe = "DescribeMeal"
    /// The review of a described meal, over an offline fixture analysis.
    case describePartReview = "DescribePartReview"
    case describeReview = "DescribeReview"
    /// The barcode screen with a number typed (`FoodFactsDevFixtures.foundCode`), not yet looked up.
    case barcode = "BarcodeEntry"
    /// The Open Food Facts confirm screen for the fixture product.
    case barcodeFound = "BarcodeFound"
    /// A barcode Open Food Facts does not know, offering a label scan.
    case barcodeNotFound = "BarcodeNotFound"
    /// The food form prefilled from fixture label OCR (US Nutrition Facts).
    case labelScan = "LabelScan"
    /// "Create food": the same form, empty.
    case createFood = "CreateFood"
    /// The barcode cover with the fixture packet's bars read and the product card risen.
    case barcodeScan = "BarcodeScan"
    /// The label cover reading the fixture US Nutrition Facts panel on this iPhone.
    case labelRead = "LabelRead"

    /// Barcode code the stage types or looks up.
    public var devBarcode: String? {
        switch self {
        case .barcode, .barcodeFound, .barcodeScan: return FoodFactsDevFixtures.foundCode
        case .barcodeNotFound, .labelScan, .labelRead: return FoodFactsDevFixtures.notFoundCode
        default: return nil
        }
    }
}

/// Queries the food search dev stages run against the bundled bank, so captures show real
/// food-bank rows and numbers.
public enum FoodSearchDevFixtures {
    public static let resultsQuery = "rice"
    public static let portionQuery = "banana"
    /// Meals seeded into the throwaway dev diary so Recent foods has rows: query, portion
    /// label (nil for the default), quantity.
    public static let recentMeals: [[(query: String, portion: String?, quantity: Double)]] = [
        [("greek yogurt", nil, 1), ("blueberries", nil, 0.5), ("honey", nil, 1)],
        [("oatmeal", nil, 1), ("banana", nil, 1)],
        [("coffee", nil, 1)],
    ]
    public static let basket: [(query: String, portion: String?, quantity: Double)] = [
        ("rice", nil, 1), ("chicken breast", nil, 1), ("olive oil", nil, 1),
    ]
    /// The basket for the crossing proof: the same meal with a second plate of rice and more
    /// oil, enough to pass the populated day's target before Save.
    public static let crossingBasket: [(query: String, portion: String?, quantity: Double)] = basket + [
        ("rice", nil, 1), ("olive oil", nil, 1),
    ]
}


public enum DevRouteState: String, Codable, Sendable {
    case empty
    case firstEntry = "first-entry"
    case populated
    case selectedPreviousDay = "selected-previous-day"
    case permissionDenied = "permission-denied"
    case cameraUnavailable = "camera-unavailable"
    case cameraReady = "camera-ready"
    case capturing
    case cameraFailed = "camera-failed"
    case validating
    case loading
    case error

    public static func parse(_ rawValue: String) -> DevRouteState? {
        switch rawValue {
        case "submitting":
            return .loading
        case "failed":
            return .error
        case "success":
            return .populated
        default:
            return DevRouteState(rawValue: rawValue)
        }
    }
}

public struct DevRouteSeed: Equatable, Sendable {
    public var profile: Profile
    public var todayLog: DailyLog
    public var todayMeals: [Meal]
    public var mealItemsByMealId: [String: [MealItem]]
    public var weekLogs: [DailyLog]
    public var weekMealsByLogId: [String: [Meal]]
    public var state: DevRouteState
    public var isLoading: Bool
    public var todayErrorMessage: String?

    public init(
        profile: Profile,
        todayLog: DailyLog,
        todayMeals: [Meal],
        mealItemsByMealId: [String: [MealItem]],
        weekLogs: [DailyLog],
        weekMealsByLogId: [String: [Meal]] = [:],
        state: DevRouteState = .empty,
        isLoading: Bool = false,
        todayErrorMessage: String? = nil
    ) {
        self.profile = profile
        self.todayLog = todayLog
        self.todayMeals = todayMeals
        self.mealItemsByMealId = mealItemsByMealId
        self.weekLogs = weekLogs
        self.weekMealsByLogId = weekMealsByLogId
        self.state = state
        self.isLoading = isLoading
        self.todayErrorMessage = todayErrorMessage
    }
}

public struct DevRouteRequest: Equatable, Sendable {
    public var screenName: String
    public var appearance: BakerAppearance
    public var state: String?
    public var dataState: DevRouteState

    public init(
        screenName: String,
        appearance: BakerAppearance,
        state: String? = nil,
        dataState: DevRouteState? = nil
    ) {
        self.screenName = screenName
        self.appearance = appearance
        self.state = state
        self.dataState = dataState ?? state.flatMap(DevRouteState.parse) ?? .empty
    }
}

public enum TrainingScreens {
    public static let names: Set<String> = ["Training", "ExercisePicker", "Workout", "WorkoutProgress", "WorkoutFinished", "WorkoutRest", "WorkoutAll", "WorkoutComparison", "WorkoutLoad", "LoadBreakdown", "WorkoutHistory", "WorkoutDetail", "Routine", "RoutineEditor", "ExerciseLibrary", "WorkoutFinish", "WorkoutFinishClimb", "WorkoutTimed", "TrainingExercise", "WorkoutEditor", "WorkoutEditorNoHistory", "RoutineEditorNoHistory", "RoutineEditorOpenSession", "WorkoutReorder", "WorkoutTime", "WorkoutKeyboard"]
}

public enum DevRouteParser {
    public static let legacyHistoryScreenName = "History"
    /// Proof route: a manually logged meal's detail, with its portion line.
    private static let manualPortionScreenName = "ManualPortionProof"
    /// Floor (05) with no pace that clears the floor: maintenance itself sits below it.
    static let floorNoPaceScreenName = "GoalValidationNoPace"
    /// About you as setup opened from inside the app (D1).
    static let setupFromAppScreenName = "BodyFromApp"
    /// Meal detail of a meal logged from the food bank, with servings.
    public static let foodMealDetailScreenName = "FoodMealDetail"

    public static func parse(url: URL) -> DevRouteRequest? {
        guard url.scheme == "baker",
              url.host == "dev" else {
            return nil
        }

        let screenName = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !screenName.isEmpty,
              isSupportedScreenName(screenName),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }

        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
            item.value.map { (item.name, $0) }
        })

        let appearance = query["theme"].flatMap(BakerAppearance.init(rawValue:)) ?? .light
        let state = query["state"]

        return DevRouteRequest(
            screenName: screenName,
            appearance: appearance,
            state: state
        )
    }

    private static let directModalScreens: Set<String> = [
        "CameraCapture", "ScanProcessing", "ScanConsent", "ScanResult", "ManualEntry", "MealDetail", "EditProfile", "Settings"
    ]

    public static func isSupportedScreenName(_ screenName: String) -> Bool {
        #if DEBUG
        if screenName == "Primitives" { return true }
        #endif
        return YouDevFixtures.names.contains(screenName) || TrainingScreens.names.contains(screenName) || SettingsPage.devScreenNames.contains(screenName) || ["DashboardSix", "NutrientsSample", "NutrientsWide"].contains(screenName) || SwiftUIDevFixtures.todaySampleScreens.contains(screenName) || screenName == "Welcome" || screenName == "AppLoading" || screenName == floorNoPaceScreenName || screenName == setupFromAppScreenName ||
            OnboardingRoute(rawValue: screenName) != nil ||
            AppBranch(rawValue: screenName) != nil ||
            directModalScreens.contains(screenName) ||
            FoodSearchStage(rawValue: screenName) != nil ||
            ScanReviewDevStage(rawValue: screenName) != nil ||
            screenName == manualPortionScreenName || screenName == foodMealDetailScreenName ||
            screenName == legacyHistoryScreenName
    }

    public static func rootDestination(for request: DevRouteRequest) -> RootDestination? {
        if ["CalendarGaps", "CalendarSample", "PastSample", legacyHistoryScreenName].contains(request.screenName) {
            let previousDay = request.screenName == "PastSample" ? "2026-11-27" : nil
            return .app(AppRoute(branch: .calendar, path: AppBranch.calendar.path(previousDay: previousDay)))
        }
        if request.screenName == "GoalClamp" || request.screenName == "GoalPace" { return .onboarding(.goal) }
        if request.screenName == floorNoPaceScreenName { return .onboarding(.goalValidation) }
        if request.screenName == setupFromAppScreenName { return .onboarding(.gender) }
        if request.screenName == "ProfilePaceEdit" { return .app(AppRoute(branch: .profile, sheet: .editProfile)) }
        if request.screenName.hasPrefix("Profile"), YouDevFixtures.names.contains(request.screenName) { return .app(AppRoute(branch: .profile)) }
        if SettingsPage.devScreenNames.contains(request.screenName) {
            return .app(AppRoute(branch: .today, path: SettingsPage.path(opening: request.screenName)))
        }
        if ["DashboardSix", "NutrientsSample", "NutrientsWide"].contains(request.screenName) || SwiftUIDevFixtures.todaySampleScreens.contains(request.screenName) { return .app(AppRoute(branch: .today)) }
        if TrainingScreens.names.contains(request.screenName) { return .app(AppRoute(branch: .today)) }
        if request.screenName == "Welcome" {
            return .welcome
        }
        // App Loading (14): the root's launch hold, which the real app shows while the diary opens.
        if request.screenName == "AppLoading" { return .loading }
        if let route = OnboardingRoute(rawValue: request.screenName) {
            return .onboarding(route)
        }
        if let branch = AppBranch(rawValue: request.screenName) {
            let previousDay = request.dataState == .selectedPreviousDay ? "2026-10-13" : nil
            return .app(AppRoute(branch: branch, path: branch.path(previousDay: previousDay)))
        }
        if let stage = FoodSearchStage(rawValue: request.screenName) {
            return .app(AppRoute(branch: .today, sheet: .manualEntry(ManualEntryPayload(foodStage: stage))))
        }
        if let stage = ScanReviewDevStage(rawValue: request.screenName) {
            return .app(AppRoute(branch: .today, cover: .scanResult(ScanReviewPayload(
                analysis: ScanDevFixtures.annotatedPhotoAnalysis(), imageURI: ScanDevFixtures.photoURI, devStage: stage,
                regions: ScanDevFixtures.locationFreeProof ? [:] : ScanDevFixtures.annotatedPhotoRegions))))
        }
        if request.screenName == manualPortionScreenName {
            return .app(AppRoute(branch: .today, path: [.entryDetail(id: "manual-portion")]))
        }
        if request.screenName == foodMealDetailScreenName {
            return .app(AppRoute(branch: .today, path: [.entryDetail(id: SwiftUIDevFixtures.meals[1].id)]))
        }
        switch request.screenName {
        case "CameraCapture":
            return .app(AppRoute(branch: .today, cover: .cameraCapture))
        case "ScanProcessing", "ScanConsent":
            return .app(AppRoute(branch: .today, cover: .scanProcessing(localImageID: "mock://meal-photo.jpg")))
        case "ScanResult":
            return .app(AppRoute(branch: .today, cover: .scanResult(ScanReviewPayload(analysis: ScanDevFixtures.photoAnalysis(), imageURI: ScanDevFixtures.photoURI))))
        case "ManualEntry":
            let seed = SwiftUIDevFixtures.seed(for: request)
            let payload = seed.state == .populated
                ? ScanDevFixtures.quickAddPrefill(dailyLogId: seed.todayLog.id, date: seed.todayLog.date)
                : ManualEntryPayload()
            return .app(AppRoute(branch: .today, sheet: .manualEntry(payload)))
        case "MealDetail":
            return .app(AppRoute(branch: .today, path: [.entryDetail(id: SwiftUIDevFixtures.meals[0].id)]))
        case "EditProfile":
            return .app(AppRoute(branch: .profile, sheet: .editProfile))
        case "Settings":
            return .app(AppRoute(branch: .today, path: SettingsPage.path(opening: nil)))
        default:
            return nil
        }
    }
}

public enum SwiftUIDevFixtures {
    /// Screens over the prototype's sample day (Sunday 29 November, target 2,140): Today under and over
    /// target, the past Friday and the calendar. Their training fixture is `TrainingLogic.todayFixture`.
    public static let todaySampleScreens: Set<String> = ["TodaySample", "TodayOver", "PastSample", "CalendarSample"]
    /// The sample's clock: 17:00 on its Sunday.
    public static let todaySampleDay = "2026-11-29"
    public static var todaySampleDate: Date { YouDates.date(todaySampleDay)!.addingTimeInterval(17 * 3600) }

    /// A sample meal time on `day` in the device's time zone, so Today prints the prototype's "7:40".
    static func sampleClock(_ day: String, _ time: String, timeZone: TimeZone = .current) -> String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = timeZone
        parser.dateFormat = "yyyy-MM-dd HH:mm"
        let date = parser.date(from: "\(day) \(time)") ?? Date(timeIntervalSince1970: 0)
        let output = ISO8601DateFormatter()
        output.timeZone = timeZone
        return output.string(from: date)
    }

    /// Every offline screenshot is anchored to the same day, independent of the host clock.
    public static let referenceDate = Date(timeIntervalSince1970: 1_791_964_800)

    public static func seed(for request: DevRouteRequest) -> DevRouteSeed {
        let emptyLog = DailyLog(
            id: "mock-log",
            userId: "mock-user",
            date: "2026-10-14",
            totals: NutritionTotals(calories: 0, protein: 0, carbs: 0, fat: 0),
            scanCount: 0
        )
        let populatedLog = DailyLog(
            id: "mock-log",
            userId: "mock-user",
            date: "2026-10-14",
            totals: NutritionTotals(calories: 1120, protein: 82, carbs: 118, fat: 34),
            scanCount: 1
        )
        let state = request.dataState
        var todayMeals: [Meal]
        var todayLog: DailyLog

        switch state {
        case .empty, .validating, .error, .permissionDenied, .cameraUnavailable, .cameraFailed:
            todayMeals = []
            todayLog = emptyLog
        case .firstEntry:
            todayMeals = Array(meals.prefix(1))
            todayLog = DailyLog(
                id: populatedLog.id,
                userId: populatedLog.userId,
                date: populatedLog.date,
                totals: meals.first?.totals ?? populatedLog.totals,
                scanCount: 1
            )
        case .populated, .selectedPreviousDay, .loading, .cameraReady, .capturing:
            todayMeals = meals
            todayLog = populatedLog
        }

        if request.screenName == "DashboardSix" {
            todayMeals = (0..<7).map { index in
                var meal = meals[index % meals.count]
                meal.id = "pile-\(index)"
                meal.createdAt = "2026-10-14T\(String(format: "%02d", 7 + index)):00:00Z"
                meal.name = ["Oats & berries", "Coffee", "Chicken kabsa", "Apple", "Yogurt", "Toast", "Dinner"][index]
                meal.photoURL = index == 6 ? meals.first(where: { $0.photoURL != nil })?.photoURL : nil
                meal.totals.calories = [410, 0, 710, 95, 180, 160, 540][index]
                return meal
            }
            todayLog = TodaySurfaceComposer.dailyLog(populatedLog, reflecting: todayMeals)
        }
        let hasLoggedFixture = state != .empty
            && state != .validating
            && state != .error
            && state != .permissionDenied
            && state != .cameraUnavailable
            && state != .cameraFailed

        var chosenProfile = profile(theme: request.appearance == .dark ? .dark : .light)
        if todaySampleScreens.contains(request.screenName) {
            chosenProfile.name = "Sam"
            chosenProfile.calorieGoal = 2140
            chosenProfile.proteinGoal = 150
            chosenProfile.carbsGoal = 220
            chosenProfile.fatGoal = 72
            let samples: [(String, String, Double, Double, Double, Double)] = [
                ("Oats, berries", "07:40", 412, 16, 64, 10),
                ("Chicken, rice", "13:05", 642, 52, 68, 15),
                ("Flat white", "16:20", 118, 7, 9, 6),
                ("Pasta, parmesan", "20:30", 1105, 38, 148, 40)
            ]
            todayMeals = state == .empty ? [] : samples.prefix(request.screenName == "TodayOver" ? 4 : 3).enumerated().map { index, sample in
                var meal = meals[index % meals.count]
                meal.id = "sample-\(index)"
                meal.name = sample.0
                meal.createdAt = sampleClock(todaySampleDay, sample.1)
                meal.photoURL = ["oats", "chicken-rice", nil, "pasta"][index].flatMap { URL(string: "asset://fixture-" + $0) }
                meal.portionDescription = ["350 g", "430 g", "200 g", "450 g"][index]
                meal.totals = NutritionTotals(calories: sample.2, protein: sample.3, carbs: sample.4, fat: sample.5)
                return meal
            }
            todayLog = TodaySurfaceComposer.dailyLog(populatedLog, reflecting: todayMeals)
            todayLog.date = todaySampleDay
        }
        if request.screenName.contains("Suggested") {
            let goals = NutritionGoalCalculator.calculate(input: OnboardingDraft(profile: chosenProfile).calorieInput!, currentYear: 2026)
            chosenProfile.calorieGoal = goals.calorieGoal; chosenProfile.proteinGoal = goals.proteinGoal; chosenProfile.carbsGoal = goals.carbsGoal; chosenProfile.fatGoal = goals.fatGoal
            chosenProfile.calorieTargetCustomised = false
        }
        if request.screenName.hasPrefix("ProfilePace") || request.screenName == "GoalPace" {
            // A pace chosen in onboarding: stored, so the target is the calculation for it.
            chosenProfile.weeklyWeightChangeKg = YouDevFixtures.storedPaceKg
            let goals = NutritionGoalCalculator.calculate(input: CalorieInput(profile: chosenProfile), currentYear: 2026)
            chosenProfile.calorieGoal = goals.calorieGoal; chosenProfile.proteinGoal = goals.proteinGoal; chosenProfile.carbsGoal = goals.carbsGoal; chosenProfile.fatGoal = goals.fatGoal
            chosenProfile.calorieTargetCustomised = false; chosenProfile.suggestedCalorieGoal = goals.calorieGoal
        }
        if request.screenName.contains("NoWeight") { chosenProfile.weightEntries = [] }
        // Floor (05) shows only when the floor holds the target, so its route carries a body it holds.
        if request.screenName == "GoalClamp" || request.screenName == "GoalValidation" {
            chosenProfile.gender = .female; chosenProfile.birthYear = 2006; chosenProfile.heightCm = 150; chosenProfile.weightKg = 45; chosenProfile.activityLevel = .sedentary; chosenProfile.goal = .lose
        }
        // 140 cm, 35 kg, sedentary: maintenance 1,157, below the floor, so no loss pace clears it.
        if request.screenName == DevRouteParser.floorNoPaceScreenName {
            chosenProfile.gender = .female; chosenProfile.birthYear = 2006; chosenProfile.heightCm = 140; chosenProfile.weightKg = 35; chosenProfile.activityLevel = .sedentary; chosenProfile.goal = .lose
        }
        if request.screenName == "CalendarGaps" {
            todayMeals = YouDevFixtures.october.meals.filter { $0.day == "2026-10-14" }.map { LocalLedgerMapping.meal($0, photoURL: nil) }
            todayLog = TodaySurfaceComposer.dailyLog(populatedLog, reflecting: todayMeals)
        }
        for index in todayMeals.indices {
            switch todayMeals[index].id {
            case "mock-1": todayMeals[index].itemNutrients = mealItems.map { $0.totals.macroProfile }
            case "mock-2":
                todayMeals[index].itemNutrients = request.screenName == "NutrientsSample"
                    ? foodBankItemNutrients : foodBankMealItems.map { $0.totals.macroProfile }
            default: break
            }
        }
        if request.screenName == "NutrientsSample" {
            todayLog = TodaySurfaceComposer.dailyLog(populatedLog, reflecting: todayMeals)
        }
        var seed = DevRouteSeed(
            profile: chosenProfile,
            todayLog: todayLog,
            todayMeals: todayMeals,
            mealItemsByMealId: ["mock-1": mealItems, "mock-2": foodBankMealItems],
            weekLogs: hasLoggedFixture ? weekLogs(todayLog: todayLog) : [],
            weekMealsByLogId: hasLoggedFixture ? weekMealsByLogId(todayLog: todayLog, todayMeals: todayMeals) : [:],
            state: state,
            isLoading: state == .loading,
            todayErrorMessage: state == .error ? BakerLocalization().text("dashboard.refreshFailed") : nil
        )
        // A two-digit coverage fraction beside a wide milligram value at AX5.
        if request.screenName == "NutrientsWide", let lunch = todayMeals.first, lunch.id == "mock-1" {
            for index in 0..<3 {
                var copy = lunch
                copy.id = "soup-\(index)"
                copy.itemNutrients = mealItems.enumerated().map { position, item in
                    var profile = item.totals.macroProfile
                    profile[.sodium] = [125, 550, 64, 78][position] - (index == 0 && position == 0 ? 0.25 : 0)
                    return profile
                }
                seed.mealItemsByMealId[copy.id] = mealItems.map { item in
                    var copyItem = item
                    copyItem.mealId = copy.id
                    return copyItem
                }
                seed.todayMeals.append(copy)
            }
            seed.todayMeals.removeAll { $0.id == lunch.id }
            seed.todayLog = TodaySurfaceComposer.dailyLog(todayLog, reflecting: seed.todayMeals)
            seed.weekMealsByLogId[todayLog.id] = seed.todayMeals
        }
        if request.screenName == "CalendarGaps" {
            let meals = Dictionary(grouping: YouDevFixtures.october.meals, by: \.day)
            seed.weekLogs = meals.keys.sorted(by: >).map { LocalLedgerMapping.dailyLog(day: $0, meals: meals[$0]!) }
            seed.weekMealsByLogId = meals.mapValues { $0.map { LocalLedgerMapping.meal($0, photoURL: nil) } }
        }
        if todaySampleScreens.contains(request.screenName) {
            let history: [(Int, [Int])] = [(28,[455,710,240,690]), (27,[412,586,118,880]), (25,[380,720,900]), (24,[455,642,236,760]), (23,[520,1100,640]), (22,[412,720,950]), (21,[455,642,900]), (20,[380,810,700])]
            seed.weekLogs = [todayLog]
            seed.weekMealsByLogId = [todayLog.id: todayMeals]
            for (day, calories) in history {
                let key = "2026-11-\(day)"
                let rows = calories.enumerated().map { index, energy in
                    var meal = meals[index % meals.count]
                    meal.id = "sample-\(day)-\(index)"
                    meal.dailyLogId = key
                    meal.createdAt = sampleClock(key, ["07:50", "12:40", "15:30", "20:10"][index])
                    meal.name = ["Oats, berries", "Falafel bowl", "Flat white", "Sandwich, falafel"][index]
                    meal.photoURL = ["oats", "bowl", nil, "sandwich"][index].flatMap { URL(string: "asset://fixture-" + $0) }
                    meal.portionDescription = ["350 g", "420 g", "200 g", "320 g"][index]
                    meal.totals = NutritionTotals(calories: Double(energy), protein: [16,22,7,28][index], carbs: [64,74,9,98][index], fat: [10,21,6,42][index])
                    return meal
                }
                var log = TodaySurfaceComposer.dailyLog(todayLog, reflecting: rows)
                log.id = key
                log.date = key
                seed.weekMealsByLogId[key] = rows
                if request.screenName == "PastSample" && day == 27 { seed.weekLogs.insert(log, at: 1) }
                else { seed.weekLogs.append(log) }
            }
            if request.screenName == "PastSample" { seed.state = .selectedPreviousDay }
        }
        if request.screenName == "ManualPortionProof" {
            var meal = meals[1]
            meal.id = "manual-portion"
            meal.name = "Chicken shawarma wrap"
            meal.portionDescription = "1 wrap"
            seed.todayMeals.append(meal)
        }
        if request.screenName == "MealDetail", !seed.todayMeals.contains(where: { $0.id == meals[0].id }) {
            seed.todayMeals.append(meals[0])
            seed.todayLog = TodaySurfaceComposer.dailyLog(seed.todayLog, reflecting: seed.todayMeals)
        }
        if request.screenName == DevRouteParser.foodMealDetailScreenName, !seed.todayMeals.contains(where: { $0.id == meals[1].id }) {
            seed.todayMeals.append(meals[1])
            seed.todayLog = TodaySurfaceComposer.dailyLog(seed.todayLog, reflecting: seed.todayMeals)
        }
        return seed
    }

    public static func profile(theme: ThemePreference) -> Profile {
        Profile(
            id: "mock-user",
            name: "Sam",
            gender: .male,
            birthYear: 1995,
            heightCm: 175,
            weightKg: 80,
            activityLevel: .moderate,
            goal: .lose,
            calorieGoal: 1850,
            proteinGoal: 135,
            carbsGoal: 185,
            fatGoal: 58,
            onboardingComplete: true,
            theme: theme, calorieTargetCustomised: true, suggestedCalorieGoal: 2203,
            weightEntries: YouDevFixtures.weights()
        )
    }

    public static func weekLogs(todayLog: DailyLog) -> [DailyLog] {
        [
            todayLog,
            DailyLog(
                id: "mock-log-yesterday",
                userId: todayLog.userId,
                date: "2026-10-13",
                totals: NutritionTotals(calories: 1_640, protein: 118, carbs: 164, fat: 52),
                scanCount: 2
            ),
            DailyLog(
                id: "mock-log-gap",
                userId: todayLog.userId,
                date: "2026-10-12",
                totals: NutritionTotals(calories: 0, protein: 0, carbs: 0, fat: 0),
                scanCount: 0
            ),
            DailyLog(
                id: "mock-log-older",
                userId: todayLog.userId,
                date: "2026-10-11",
                totals: NutritionTotals(calories: 1_920, protein: 126, carbs: 202, fat: 63),
                scanCount: 1
            ),
            DailyLog(
                id: "mock-log-week-start",
                userId: todayLog.userId,
                date: "2026-10-08",
                totals: NutritionTotals(calories: 1_430, protein: 96, carbs: 148, fat: 44),
                scanCount: 1
            ),
        ]
    }

    public static func weekMealsByLogId(todayLog: DailyLog, todayMeals: [Meal]) -> [String: [Meal]] {
        [
            todayLog.id: todayMeals,
            "mock-log-yesterday": [
                Meal(
                    id: "mock-yesterday-1",
                    userId: todayLog.userId,
                    dailyLogId: "mock-log-yesterday",
                    scanEventId: "mock-scan-yesterday",
                    mealType: .lunch,
                    name: "Grilled fish with rice",
                    totals: NutritionTotals(calories: 1_020, protein: 72, carbs: 105, fat: 31),
                    portionDescription: "Balanced lunch plate",
                    source: .ai,
                    confidence: 0.89,
                    createdAt: "2026-10-13T12:20:00Z"
                ),
                Meal(
                    id: "mock-yesterday-2",
                    userId: todayLog.userId,
                    dailyLogId: "mock-log-yesterday",
                    mealType: .snack,
                    name: "Dates and laban",
                    totals: NutritionTotals(calories: 620, protein: 46, carbs: 59, fat: 21),
                    portionDescription: "Post-workout snack",
                    source: .manual,
                    createdAt: "2026-10-13T17:10:00Z"
                ),
            ],
            "mock-log-older": [
                Meal(
                    id: "mock-older-1",
                    userId: todayLog.userId,
                    dailyLogId: "mock-log-older",
                    scanEventId: "mock-scan-older",
                    mealType: .dinner,
                    name: "Beef and vegetable bowl",
                    totals: NutritionTotals(calories: 1_920, protein: 126, carbs: 202, fat: 63),
                    portionDescription: "Large meal",
                    source: .ai,
                    confidence: 0.86,
                    createdAt: "2026-10-11T19:05:00Z"
                ),
            ],
            "mock-log-week-start": [
                Meal(
                    id: "mock-week-start-1",
                    userId: todayLog.userId,
                    dailyLogId: "mock-log-week-start",
                    scanEventId: "mock-scan-week-start",
                    mealType: .breakfast,
                    name: "Eggs and bread",
                    totals: NutritionTotals(calories: 1_430, protein: 96, carbs: 148, fat: 44),
                    portionDescription: "Filling breakfast",
                    source: .ai,
                    confidence: 0.88,
                    createdAt: "2026-10-08T08:35:00Z"
                ),
            ],
        ]
    }

    public static let meals: [Meal] = [
        Meal(
            id: "mock-1",
            userId: "mock-user",
            dailyLogId: "mock-log",
            scanEventId: nil,
            mealType: .lunch,
            name: "Chicken, rice",
            photoURL: URL(string: "asset://ChickenKabsaFixture"),
            totals: NutritionTotals(calories: 721, protein: 56.1, carbs: 72.5, fat: 20.3),
            portionDescription: "470 g",
            source: .ai,
            confidence: 0.7,
            createdAt: "2026-10-14T12:00:00Z"
        ),
        Meal(
            id: "mock-2",
            userId: "mock-user",
            dailyLogId: "mock-log",
            scanEventId: nil,
            mealType: .snack,
            name: "Yogurt, Greek, plain, whole milk + 2 more",
            photoURL: nil,
            totals: NutritionTotals(calories: 262, protein: 15.5, carbs: 34.8, fat: 7.7),
            portionDescription: "260 g",
            source: .manual,
            confidence: nil,
            createdAt: "2026-10-14T16:00:00Z"
        ),
    ]

    /// Items of `mock-1`, the photo fixture analysed and matched against the food bank
    /// (`ScanDevFixtures.photoItems`); `ScanFixtureTests` pins these values to the bank.
    public static let mealItems: [MealItem] = [
        MealItem(
            id: "mock-1-0", mealId: "mock-1", ingredientId: "fdc:2705932",
            displayName: "Chicken, baked, broiled, or roasted", grams: 180, gramsSource: "model_estimate",
            per100g: NutritionTotals(calories: 165, protein: 27.3, carbs: 0, fat: 5.32),
            totals: NutritionTotals(calories: 297, protein: 49.1, carbs: 0, fat: 9.6),
            resolutionConfidence: 0.85, servingLabel: "100 g", servingQuantity: 1.8,
            perceived: ScanDevFixtures.photoItems[0]
        ),
        MealItem(
            id: "mock-1-1", mealId: "mock-1", ingredientId: "fdc:2708402",
            displayName: "Rice, cooked", grams: 250, gramsSource: "model_estimate",
            per100g: NutritionTotals(calories: 129, protein: 2.67, carbs: 28, fat: 0.28),
            totals: NutritionTotals(calories: 323, protein: 6.7, carbs: 70, fat: 0.7),
            resolutionConfidence: 0.8, servingLabel: "100 g", servingQuantity: 2.5,
            perceived: ScanDevFixtures.photoItems[1]
        ),
        MealItem(
            id: "mock-1-2", mealId: "mock-1", ingredientId: "fdc:2710180",
            displayName: "Vegetable oil", grams: 10, gramsSource: "model_estimate",
            per100g: NutritionTotals(calories: 900, protein: 0, carbs: 0, fat: 100),
            totals: NutritionTotals(calories: 90, protein: 0, carbs: 0, fat: 10),
            resolutionConfidence: 0.55, servingLabel: "100 g", servingQuantity: 0.1,
            perceived: ScanDevFixtures.photoItems[2]
        ),
        MealItem(
            id: "mock-1-3", mealId: "mock-1", ingredientId: "fdc:2709795",
            displayName: "Onions, raw", grams: 30, gramsSource: "model_estimate",
            per100g: NutritionTotals(calories: 38, protein: 0.86, carbs: 8.46, fat: 0.08),
            totals: NutritionTotals(calories: 11, protein: 0.3, carbs: 2.5, fat: 0),
            resolutionConfidence: 0.6, servingLabel: "100 g", servingQuantity: 0.3,
            perceived: ScanDevFixtures.photoItems[3]
        ),
    ]

    /// One meal has full food-bank profiles; the other keeps its older four-macro items.
    private static let foodBankItemNutrients: [NutrientProfile] = {
        let bank = try? FoodBank.loadBundled()
        return foodBankMealItems.map { item in
            item.ingredientId.flatMap { bank?.nutrients(for: $0, grams: item.grams) } ?? item.totals.macroProfile
        }
    }()

    /// Items of `mock-2`, logged from the food bank with household servings. Values are
    /// per-100 g USDA figures scaled to the serving, rounded as the diary rounds.
    public static let foodBankMealItems: [MealItem] = [
        MealItem(
            id: "mock-2-0", mealId: "mock-2", ingredientId: "fdc:2259794", displayName: "Yogurt, Greek, plain, whole milk",
            grams: 170, gramsSource: "food_bank",
            per100g: NutritionTotals(calories: 94.5, protein: 8.78, carbs: 4.75, fat: 4.39),
            totals: NutritionTotals(calories: 161, protein: 14.9, carbs: 8.1, fat: 7.5),
            resolutionConfidence: nil, servingLabel: "1 serving", servingQuantity: 1
        ),
        MealItem(
            id: "mock-2-1", mealId: "mock-2", ingredientId: "fdc:2346411", displayName: "Blueberries, raw",
            grams: 70, gramsSource: "food_bank",
            per100g: NutritionTotals(calories: 57.4, protein: 0.703, carbs: 14.6, fat: 0.306),
            totals: NutritionTotals(calories: 40, protein: 0.5, carbs: 10.2, fat: 0.2),
            resolutionConfidence: nil, servingLabel: "1 serving", servingQuantity: 0.5
        ),
        MealItem(
            id: "mock-2-2", mealId: "mock-2", ingredientId: "fdc:2710281", displayName: "Honey",
            grams: 20, gramsSource: "food_bank",
            per100g: NutritionTotals(calories: 304, protein: 0.3, carbs: 82.4, fat: 0),
            totals: NutritionTotals(calories: 61, protein: 0.1, carbs: 16.5, fat: 0),
            resolutionConfidence: nil, servingLabel: "1 tablespoon", servingQuantity: 1
        ),
    ]
}

/// Offline analyses for dev routes and screenshots. Their items are matched against the real
/// bundled bank at runtime, so captures show what production would show for the same model
/// output.
public enum ScanDevFixtures {
    /// The bundled CC0 meal photo (rice with roast chicken).
    public static let photoURI = "asset://ChickenKabsaFixture"

    public static let photoItems: [PerceivedItem] = [
        PerceivedItem(description: "chicken, roasted", grams: 180, household: "1 leg quarter", confidence: 0.85),
        PerceivedItem(description: "basmati rice, cooked", grams: 250, household: "1.5 cup", confidence: 0.8),
        PerceivedItem(description: "vegetable oil", grams: 10, household: "2 tsp", confidence: 0.55),
        PerceivedItem(description: "onion, raw", grams: 30, household: nil, confidence: 0.6),
    ]

    public static let describeText = "2 eggs scrambled with butter, a slice of toast and a pinch of za'atar"

    /// The DescribeMeal route's words: matched parts and one vague part ("a handful of nuts") that
    /// offers an estimate, so the route shows the provider's sign as the prototype does.
    public static let describeMealText = "2 scrambled eggs, toast with butter, flat white, a handful of nuts"

    /// Includes an item the bank cannot match ("za'atar"), so the review shows "No match". The butter
    /// is not its own item: "egg, scrambled" already includes cooking fat (prompt v2.0.1).
    public static let describeItems: [PerceivedItem] = [
        PerceivedItem(description: "egg, scrambled", grams: 120, household: "2 large", confidence: 0.8),
        PerceivedItem(description: "bread, white, toasted", grams: 28, household: "1 slice", confidence: 0.75),
        PerceivedItem(description: "za'atar", grams: 2, household: "1 tsp", confidence: 0.4),
    ]

    public static func photoAnalysis(provider: PhotoAnalysisProvider = .cloud) -> MealAnalysis {
        MealAnalysis(id: "30000000-0000-0000-0000-0000000000aa", source: .photo, items: photoItems, provider: provider,
                     model: model(for: provider), createdAt: SwiftUIDevFixtures.referenceDate)
    }

    /// The bundled photo as the design shows it: five foods, one the bank cannot name.
    public static func annotatedPhotoAnalysis(provider: PhotoAnalysisProvider = .cloud) -> MealAnalysis {
        var analysis = photoAnalysis(provider: provider)
        analysis.items = [
            PerceivedItem(description: "roast chicken leg", grams: 160, household: "1 leg", confidence: 0.92),
            PerceivedItem(description: "basmati rice", grams: 220, household: "1 cup", confidence: 0.74),
            PerceivedItem(description: "red onion rings", grams: 35, household: "1 slice", confidence: 0.9),
            PerceivedItem(description: "yogurt sauce", grams: 60, household: "1 tbsp", confidence: 0.7),
            PerceivedItem(description: "daqqus", grams: 40, household: "1 tbsp", confidence: 0.45),
        ]
        if locationFreeProof {
            analysis.items.append(contentsOf: describeItems.prefix(2))
        }
        return analysis
    }

    /// Where the annotated items sit in the bundled photo (a 2:3 portrait), by item position.
    public static let annotatedPhotoRegions: [Int: ScanPhotoRegion] = {
        func region(_ pin: (Double, Double), _ crop: (Double, Double, Double), _ tilt: Double) -> ScanPhotoRegion {
            ScanPhotoRegion(pin: CGPoint(x: pin.0 / 800, y: pin.1 / 1200), center: CGPoint(x: crop.0 / 800, y: crop.1 / 1200),
                            radius: crop.2 / 800, tilt: tilt)
        }
        return [
            0: region((470, 760), (470, 735, 118), -5),
            1: region((300, 1000), (245, 585, 88), 4),
            2: region((322, 600), (425, 597, 118), -3),
            3: region((640, 330), (650, 300, 112), 5),
            4: region((180, 310), (170, 300, 108), -4),
        ]
    }()

    public static var locationFreeProof: Bool {
        #if DEBUG
        CommandLine.arguments.contains("-proofUnlocated")
        #else
        false
        #endif
    }

    public static func describeAnalysis(provider: PhotoAnalysisProvider = .cloud) -> MealAnalysis {
        MealAnalysis(id: "30000000-0000-0000-0000-0000000000bb", source: .description, items: describeItems, provider: provider,
                     model: model(for: provider), text: describeText, createdAt: SwiftUIDevFixtures.referenceDate)
    }

    static func model(for provider: PhotoAnalysisProvider) -> String {
        provider == .apple ? "system-language-model" : "claude-haiku-5-5"
    }

    /// Quick add opened with typed values, for the populated ManualEntry route.
    public static func quickAddPrefill(dailyLogId: String, date: String) -> ManualEntryPayload {
        ManualEntryPayload(prefill: NewMeal(
            dailyLogId: dailyLogId, mealType: .snack, name: "Chicken shawarma wrap",
            totals: NutritionTotals(calories: 540, protein: 32, carbs: 48, fat: 22),
            portionDescription: "1 wrap", source: .manual, id: "mock-quick-add"
        ), loggedAt: "\(date)T12:30:00Z")
    }
}


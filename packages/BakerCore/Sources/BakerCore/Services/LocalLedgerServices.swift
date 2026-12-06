import Foundation
import BakerCloud
import BakerLedger
import BakerNutrition

/// The on-device diary as the app's data source: profile, days and meals are read from and
/// written to `BakerLedger`, with no account or network.
///
/// The store is opened on first use rather than at launch, so a diary that is briefly
/// unreadable (for example before first unlock) fails that request and is retried later,
/// instead of being replaced by an empty one.
public actor LocalLedger {
    /// The diary belongs to the device, not to an account.
    public static let userId = "local"

    private let locate: @Sendable () throws -> URL
    private var store: LedgerStore?

    public init(directory: URL) {
        locate = { directory }
    }

    private init(locate: @escaping @Sendable () throws -> URL) {
        self.locate = locate
    }

    /// The diary in `Application Support/BakerLedger`, which device backups include.
    public static func onDevice() -> LocalLedger {
        LocalLedger {
            try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("BakerLedger", isDirectory: true)
        }
    }

    public func open() throws -> LedgerStore {
        if let store { return store }
        let trace = LocalDiagnosticsStore.shared.trace()
        trace.record(.ledgerOpen, .started)
        let opened: LedgerStore
        do {
            opened = try LedgerStore(directory: try locate())
            trace.record(.ledgerOpen, .succeeded)
        } catch {
            trace.record(.ledgerOpen, .failed, error: error)
            throw error
        }
        store = opened
        return opened
    }
}

public enum LocalLedgerError: Error, Equatable, Sendable {
    case invalidDay(String)
    case invalidProfile(String)
    /// Scanned meals change only through item grams corrections, on the device.
    case scannedMealNotEditable(String)
    /// A retried save carried different values for an existing meal ID.
    case mealConflict(String)
}

public extension LedgerFood {
    var isImported: Bool { source == .imported }
}

public extension Food {
    var isImported: Bool { source == LedgerFood.Source.imported.rawValue }
}

/// Converts between the diary's storage types and the app's models.
public enum LocalLedgerMapping {
    /// Diaries from the bilingual releases may also carry a `language` preference; it is ignored.
    static let themeKey = "theme"

    public static func profile(_ stored: LedgerProfile, preferences: [String: String]) throws -> Profile {
        guard let gender = Gender(rawValue: stored.gender),
              let activityLevel = ActivityLevel(rawValue: stored.activityLevel),
              let goal = Goal(rawValue: stored.goal) else {
            throw LocalLedgerError.invalidProfile("\(stored.gender)/\(stored.activityLevel)/\(stored.goal)")
        }
        return Profile(
            id: LocalLedger.userId,
            name: stored.name,
            gender: gender,
            birthYear: stored.birthYear,
            heightCm: stored.heightCm,
            weightKg: stored.weightKg,
            activityLevel: activityLevel,
            goal: goal,
            calorieGoal: stored.calorieGoal,
            proteinGoal: stored.proteinGoal,
            carbsGoal: stored.carbsGoal,
            fatGoal: stored.fatGoal,
            onboardingComplete: stored.onboardingComplete,
            theme: preferences[themeKey].flatMap(ThemePreference.init(rawValue:)) ?? .system,
            calorieTargetCustomised: stored.calorieTargetCustomised,
            suggestedCalorieGoal: stored.suggestedCalorieGoal,
            weightEntries: stored.weightEntries, createdAt: stored.createdAt,
            weeklyWeightChangeKg: GoalValidationPolicy.storedWeeklyChangeKg(stored.weeklyWeightChangeKg, for: goal)
        )
    }

    /// Only a finished profile maps (D1): one whose body gives a calculation. A skipped diary's
    /// in-memory `Profile.withoutReference` has none, so it throws instead of reaching the ledger.
    public static func ledgerProfile(_ profile: Profile, updatedAt: Date) throws -> LedgerProfile {
        guard profile.onboardingComplete, let input = OnboardingDraft(profile: profile).calorieInput else {
            throw LocalLedgerError.invalidProfile("incomplete")
        }
        let calculated = NutritionGoalCalculator.calculate(input: input).calorieGoal
        return LedgerProfile(
            name: profile.name,
            gender: profile.gender.rawValue,
            birthYear: profile.birthYear,
            heightCm: profile.heightCm,
            weightKg: profile.weightKg,
            activityLevel: profile.activityLevel.rawValue,
            goal: profile.goal.rawValue,
            calorieGoal: profile.calorieGoal,
            proteinGoal: profile.proteinGoal,
            carbsGoal: profile.carbsGoal,
            fatGoal: profile.fatGoal,
            onboardingComplete: profile.onboardingComplete,
            updatedAt: updatedAt, createdAt: profile.createdAt,
            calorieTargetCustomised: profile.calorieTargetCustomised ?? (profile.calorieGoal != calculated),
            suggestedCalorieGoal: profile.suggestedCalorieGoal ?? calculated,
            weightEntries: profile.weightEntries ?? [],
            weeklyWeightChangeKg: GoalValidationPolicy.storedWeeklyChangeKg(profile.weeklyWeightChangeKg, for: profile.goal)
        )
    }

    /// Day logs are derived from meals, so a day's ID is the day itself.
    public static func dailyLog(day: String, meals: [LedgerMeal]) -> DailyLog {
        DailyLog(
            id: day,
            userId: LocalLedger.userId,
            date: day,
            totals: NutritionTotals(
                calories: meals.reduce(0) { $0 + $1.totals.calories },
                protein: meals.reduce(0) { $0 + $1.totals.protein },
                carbs: meals.reduce(0) { $0 + $1.totals.carbs },
                fat: meals.reduce(0) { $0 + $1.totals.fat }
            ),
            scanCount: meals.filter { $0.source == MealSource.ai.rawValue }.count,
            mealCount: meals.count
        )
    }

    public static func meal(_ stored: LedgerMeal, photoURL: URL?) -> Meal {
        var meal = Meal(
            id: stored.id,
            userId: LocalLedger.userId,
            dailyLogId: stored.day,
            scanEventId: stored.provenance.legacyScanEventId,
            mealType: MealType(rawValue: stored.mealType) ?? .snack,
            name: stored.name,
            photoURL: photoURL,
            totals: totals(stored.totals),
            portionDescription: stored.portionDescription,
            source: MealSource(rawValue: stored.source) ?? .manual,
            confidence: stored.confidence,
            createdAt: BakerTimestamp.string(from: stored.createdAt)
        )
        meal.itemNutrients = stored.items.map { $0.nutrients ?? totals($0.totals).macroProfile }
        return meal
    }

    public static func mealItem(_ stored: LedgerMealItem, mealId: String, customFoods: [LedgerFood] = []) -> MealItem {
        var item = MealItem(
            id: stored.id,
            mealId: mealId,
            ingredientId: stored.foodId,
            displayName: stored.name,
            grams: stored.grams,
            gramsSource: stored.gramsSource,
            per100g: totals(stored.per100g),
            totals: totals(stored.totals),
            resolutionConfidence: stored.confidence,
            servingLabel: stored.servingLabel,
            servingQuantity: stored.servingQuantity,
            perceived: stored.perceived
        )
        item.foodOrigin = MealItemSource.origin(of: stored.foodId.flatMap { id in customFoods.first { $0.id == id } })
        return item
    }

    static func totals(_ values: NutritionValues) -> NutritionTotals {
        NutritionTotals(calories: values.calories, protein: values.protein, carbs: values.carbs, fat: values.fat)
    }

    static func values(_ totals: NutritionTotals) -> NutritionValues {
        NutritionValues(calories: totals.calories, protein: totals.protein, carbs: totals.carbs, fat: totals.fat)
    }
}

public struct LocalLedgerProfileService: ProfileService, StoredProfileLoading {
    private let ledger: LocalLedger
    private let now: @Sendable () -> Date

    public init(ledger: LocalLedger, now: @escaping @Sendable () -> Date = { Date() }) {
        self.ledger = ledger
        self.now = now
    }

    /// The stored profile, or `nil` before onboarding has saved one.
    public func storedProfile() async throws -> Profile? {
        let store = try await ledger.open()
        guard let stored = await store.profile() else { return nil }
        return try LocalLedgerMapping.profile(stored, preferences: await store.snapshot().preferences)
    }

    public func onboardingSkipped() async throws -> Bool {
        let store = try await ledger.open()
        return await store.preference(OnboardingSkip.preferenceKey) == OnboardingSkip.skipped
    }

    /// Ready's Start (D1): the preference only. A zeroed profile would fail validation, seed a 0 kg
    /// weigh-in and break the mapping, so `document.profile` stays nil.
    public func markOnboardingSkipped() async throws {
        let store = try await ledger.open()
        try await store.setPreference(OnboardingSkip.preferenceKey, to: OnboardingSkip.skipped)
    }

    public func fetchProfile() async throws -> Profile {
        guard let profile = try await storedProfile() else { throw LocalLedgerError.invalidProfile("missing") }
        return profile
    }

    public func saveProfile(_ profile: Profile) async throws -> Profile {
        // Validated before the ledger opens, so a refused profile stores nothing.
        let stored = try LocalLedgerMapping.ledgerProfile(profile, updatedAt: now())
        let store = try await ledger.open()
        let preferences = [LocalLedgerMapping.themeKey: profile.theme.rawValue]
        // A rename used to serialize the entire meal history three times and
        // re-fetch the result. Persist once before reporting success to the UI.
        try await store.saveProfile(stored, preferences: preferences)
        return try LocalLedgerMapping.profile(await store.profile()!, preferences: preferences)
    }
}

public struct LocalLedgerDailyLogService: DailyLogService {
    private let ledger: LocalLedger
    private let now: @Sendable () -> Date

    public init(ledger: LocalLedger, now: @escaping @Sendable () -> Date = { Date() }) {
        self.ledger = ledger
        self.now = now
    }

    /// The user's local calendar day, as in live mode.
    public func fetchToday() async throws -> DailyLog {
        try await fetchDay(date: LedgerDay.string(for: now()))
    }

    public func fetchDay(date: String) async throws -> DailyLog {
        guard LedgerDay.isValid(date) else { throw LocalLedgerError.invalidDay(date) }
        let store = try await ledger.open()
        return LocalLedgerMapping.dailyLog(day: date, meals: await store.meals(on: date))
    }

    /// Today plus the most recent days that have meals, newest first, derived from the diary.
    public func fetchRecentLogs(days: Int) async throws -> [DailyLog] {
        let store = try await ledger.open()
        let mealsByDay = Dictionary(grouping: await store.snapshot().meals, by: \.day)
        let today = LedgerDay.string(for: now())
        let recentDays = Set(mealsByDay.keys).union([today]).sorted(by: >).prefix(max(days, 1))
        return recentDays.map { LocalLedgerMapping.dailyLog(day: $0, meals: mealsByDay[$0] ?? []) }
    }
}

public struct LocalLedgerMealService: MealService {
    private let ledger: LocalLedger
    private let now: @Sendable () -> Date
    private let makeID: @Sendable () -> String

    public init(
        ledger: LocalLedger,
        now: @escaping @Sendable () -> Date = { Date() },
        makeID: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() }
    ) {
        self.ledger = ledger
        self.now = now
        self.makeID = makeID
    }

    public func fetchMeals(dailyLogId: String) async throws -> [Meal] {
        guard LedgerDay.isValid(dailyLogId) else { throw LocalLedgerError.invalidDay(dailyLogId) }
        let store = try await ledger.open()
        return await store.meals(on: dailyLogId).map { mapped($0, store: store) }
    }

    /// Manual meals only, on the device: nutrition is the user's own entry. Saving the same
    /// meal again (a retried save) returns the stored copy; different values are a conflict.
    public func addMeal(_ meal: NewMeal) async throws -> Meal {
        guard LedgerDay.isValid(meal.dailyLogId) else { throw LocalLedgerError.invalidDay(meal.dailyLogId) }
        let store = try await ledger.open()
        let date = now()
        let entry = LedgerMeal(
            id: meal.id ?? makeID(),
            day: meal.dailyLogId,
            createdAt: meal.createdAt.flatMap(BakerTimestamp.date(from:)) ?? date,
            updatedAt: date,
            mealType: meal.mealType.rawValue,
            source: MealSource.manual.rawValue,
            name: meal.name,
            portionDescription: meal.portionDescription,
            totals: LocalLedgerMapping.values(meal.totals),
            provenance: LedgerProvenance(calculator: .userEntered)
        )
        if let existing = await store.meal(id: entry.id) {
            guard Self.sameEntry(existing, entry) else { throw LocalLedgerError.mealConflict(entry.id) }
            return mapped(existing, store: store)
        }
        return mapped(try await store.save(entry), store: store)
    }

    /// Edits a manual meal's editable fields. Its day and photo stay as saved.
    public func updateMeal(_ meal: Meal) async throws -> Meal {
        let store = try await ledger.open()
        guard var entry = await store.meal(id: meal.id) else { throw LedgerError.mealNotFound(meal.id) }
        guard entry.source == MealSource.manual.rawValue else { throw LocalLedgerError.scannedMealNotEditable(meal.id) }
        entry.mealType = meal.mealType.rawValue
        entry.name = meal.name
        entry.portionDescription = meal.portionDescription
        let totals = LocalLedgerMapping.values(meal.totals)
        if entry.totals != totals {
            // Direct nutrition edits replace calculation with user-entered values;
            // editing only the name or time preserves the nutrition audit trail.
            entry.items = []
            entry.provenance = LedgerProvenance(calculator: .userEntered)
            entry.dishSlug = nil
        }
        entry.totals = totals
        entry.createdAt = BakerTimestamp.date(from: meal.createdAt) ?? entry.createdAt
        entry.updatedAt = now()
        return mapped(try await store.save(entry), store: store)
    }

    public func deleteMeal(id: String) async throws {
        try await ledger.open().deleteMeal(id: id, at: now())
    }

    private func mapped(_ meal: LedgerMeal, store: LedgerStore) -> Meal {
        LocalLedgerMapping.meal(meal, photoURL: meal.photo.map { store.photoURL(for: $0) })
    }

    /// A retry matches when everything the user entered is unchanged; timestamps are the store's.
    private static func sameEntry(_ stored: LedgerMeal, _ retry: LedgerMeal) -> Bool {
        stored.source == retry.source && stored.day == retry.day && stored.mealType == retry.mealType
            && stored.name == retry.name && stored.dishSlug == retry.dishSlug
            && stored.portionDescription == retry.portionDescription && stored.totals == retry.totals
    }
}

/// Copies of the whole on-device diary, photos and nutrition provenance included, as a
/// `.bakerbackup` file the user keeps or moves to another device.
public struct LocalLedgerBackupService: Sendable {
    private let ledger: LocalLedger
    private let exportDirectory: URL
    private let now: @Sendable () -> Date

    public init(
        ledger: LocalLedger,
        exportDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("BakerExports", isDirectory: true),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.ledger = ledger
        self.exportDirectory = exportDirectory
        self.now = now
    }

    /// Writes a unique backup so another export cannot invalidate an active share sheet.
    public func exportBackup(settings: AppSettings? = nil) async throws -> URL {
        try await LocalDiagnosticsStore.shared.trace().step(.backupExport) {
            try await writeBackup(settings: settings)
        }
    }

    private func writeBackup(settings: AppSettings?) async throws -> URL {
        let store = try await ledger.open()
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        if let settings {
            let encoded = try JSONEncoder().encode(settings)
            try await store.setPreference("appSettings", to: String(decoding: encoded, as: UTF8.self))
        }
        let date = now()
        let url = Self.exportURL(in: exportDirectory, date: date)
        try await store.export(to: url, exportedAt: date)
        return url
    }

    /// The export name's date: Gregorian and POSIX whatever the phone's calendar and language,
    /// so the name stays ASCII and a Buddhist or Japanese calendar can't change its year.
    static func exportDateFormatter(timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "d MMM yyyy"
        return formatter
    }

    /// The file the share sheet shows, named for people: "baker 30 Nov 2026.bakerbackup", then
    /// "baker 30 Nov 2026 (2)…" while an earlier export of the day is still there. Import reads
    /// any name, so files exported under the older "baker <day> <UUID>" name still import.
    static func exportURL(in directory: URL, date: Date, timeZone: TimeZone = .current) -> URL {
        let base = "baker \(exportDateFormatter(timeZone: timeZone).string(from: date))"
        var url = directory.appendingPathComponent("\(base).\(LedgerArchive.fileExtension)")
        var copy = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(base) (\(copy)).\(LedgerArchive.fileExtension)")
            copy += 1
        }
        return url
    }

    /// Merges a backup into the diary. Nothing changes unless the whole file validates.
    public func importBackup(from url: URL, preserving settings: AppSettings? = nil) async throws -> LedgerImportSummary {
        try await LocalDiagnosticsStore.shared.trace().step(.backupImport) {
            try await restoreBackup(from: url, preserving: settings)
        }
    }

    private func restoreBackup(from url: URL, preserving settings: AppSettings?) async throws -> LedgerImportSummary {
        var preferences: [String: String] = [:]
        if let settings {
            let encoded = try JSONEncoder().encode(settings)
            preferences["appSettings"] = String(decoding: encoded, as: UTF8.self)
        }
        return try await ledger.open().importArchive(at: url, preservingPreferences: preferences)
    }

    public func importedSettings() async throws -> AppSettings? {
        let preferences = try await ledger.open().snapshot().preferences
        guard let raw = preferences["appSettings"] else { return nil }
        return try? JSONDecoder().decode(AppSettings.self, from: Data(raw.utf8))
    }

    /// Erases all meals, workouts, routines, custom foods, recipes, profile and photos on this device.
    public func eraseAllData(preserving settings: AppSettings? = nil) async throws {
        var preferences: [String: String] = [
            OnboardingSkip.preferenceKey: OnboardingSkip.skipped,
        ]
        if let settings {
            let encoded = try JSONEncoder().encode(settings)
            preferences["appSettings"] = String(decoding: encoded, as: UTF8.self)
            preferences[LocalLedgerMapping.themeKey] = settings.theme.rawValue
        }
        try await ledger.open().eraseAllData(preservingPreferences: preferences)
    }

    /// The message for a failed import: a newer backup asks for an app update.
    public static func importFailureKey(for error: any Error) -> String {
        switch error {
        case LedgerArchiveError.newerFormat:
            return "settings.importNewerVersion"
        default:
            return "settings.importFailed"
        }
    }
}

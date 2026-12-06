import Foundation

/// Immutable snapshot of the Today surface for a given selected day.
///
/// Produced by ``TodaySurfaceComposer`` from a ``DevRouteSeed`` (mock/dev mode)
/// or a live day payload plus the runtime overlays (locally saved meals and
/// locally deleted entry ids). The native Today view renders directly from this
/// value; no SwiftUI or platform types leak in, so the composition is unit
/// tested in BakerCore.
public struct TodaySurfaceSnapshot: Equatable, Sendable {
    public var dateString: String
    public var log: DailyLog
    public var isSelectedToday: Bool
    public var meals: [Meal]
    public var summary: DashboardSummary

    /// The selected day in a fixed English pattern, e.g. "EEEE d MMMM" → "Sunday 29 November".
    public func dateLabel(_ pattern: String) -> String {
        guard let date = YouDates.date(dateString) else { return dateString }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = YouDates.calendar.timeZone
        format.dateFormat = pattern
        return format.string(from: date)
    }

    public init(
        dateString: String,
        log: DailyLog,
        isSelectedToday: Bool,
        meals: [Meal],
        summary: DashboardSummary
    ) {
        self.dateString = dateString
        self.log = log
        self.isSelectedToday = isSelectedToday
        self.meals = meals
        self.summary = summary
    }
}

public extension TodaySurfaceSnapshot {

    /// Today reads "Today" beside the full date; a past day reads its weekday beside day and month.
    func header(todayTitle: String) -> (title: String, date: String) {
        isSelectedToday
            ? (todayTitle, dateLabel("EEEE d MMMM"))
            : (dateLabel("EEEE"), dateLabel("d MMMM"))
    }
}

/// A restored meal stays hidden until the refreshed diary and score are published together.
struct TodayMealVisibility {
    private(set) var hidden: Set<String> = []
    private var awaitingRestore: Set<String> = []
    private(set) var mutation = 0

    mutating func reset() {
        hidden.removeAll()
        awaitingRestore.removeAll()
    }

    mutating func hide(_ id: String) {
        awaitingRestore.remove(id)
        hidden.insert(id)
        mutation += 1
    }

    mutating func didRestore(_ id: String) {
        awaitingRestore.insert(id)
    }

    /// The next publish brings a hidden meal back (an Undo).
    var isRestoring: Bool { !awaitingRestore.isEmpty }

    mutating func publishedSeed(mealChanged: Bool = false) {
        if mealChanged || !awaitingRestore.isEmpty { mutation += 1 }
        hidden.subtract(awaitingRestore)
        awaitingRestore.removeAll()
    }
}

/// Pure composition of the Today surface.
///
/// Extracted out of `NativeRootView` (the ~11k-line god view) so the seed +
/// runtime-overlay merge that drives the dashboard, a past day and the
/// entry-detail lookups lives in one tested place. Every function is a pure
/// static function of its inputs; the view layer keeps only the SwiftUI glue.
public enum TodaySurfaceComposer {
    // MARK: Log arithmetic

    static func mealTotals(_ meals: [Meal], addingTo initial: NutritionTotals = NutritionTotals(calories: 0, protein: 0, carbs: 0, fat: 0)) -> NutritionTotals {
        meals.reduce(initial) { partial, meal in
            NutritionTotals(
                calories: partial.calories + meal.totals.calories,
                protein: partial.protein + meal.totals.protein,
                carbs: partial.carbs + meal.totals.carbs,
                fat: partial.fat + meal.totals.fat
            )
        }
    }

    /// Fold `meals` onto `log`'s existing totals (used when adding freshly saved
    /// meals to a fixture log that already carries baseline totals).
    public static func dailyLog(_ log: DailyLog, adding meals: [Meal]) -> DailyLog {
        let totals = mealTotals(meals, addingTo: log.totals)
        let scanCount = log.scanCount + meals.filter { $0.source == .ai }.count
        return DailyLog(id: log.id, userId: log.userId, date: log.date, totals: totals, scanCount: scanCount, mealCount: (log.mealCount ?? 0) + meals.count)
    }

    /// Recompute `log`'s totals purely from `meals` (used when the visible meal
    /// set fully determines the day — after deletes/edits).
    public static func dailyLog(_ log: DailyLog, reflecting meals: [Meal]) -> DailyLog {
        let totals = mealTotals(meals)
        let scanCount = meals.filter { $0.source == .ai }.count
        return DailyLog(id: log.id, userId: log.userId, date: log.date, totals: totals, scanCount: scanCount, mealCount: meals.count)
    }

    // MARK: Visible-meal filtering

    public static func visibleMeals(_ meals: [Meal], deletedEntryIDs: Set<String>) -> [Meal] {
        guard !deletedEntryIDs.isEmpty else {
            return meals
        }
        return meals.filter { !deletedEntryIDs.contains($0.id) }
    }

    public static func historyMealsByLogId(
        seed: DevRouteSeed,
        deletedEntryIDs: Set<String>
    ) -> [String: [Meal]] {
        if !seed.weekMealsByLogId.isEmpty {
            return seed.weekMealsByLogId.mapValues { visibleMeals($0, deletedEntryIDs: deletedEntryIDs) }
        }
        guard !seed.todayMeals.isEmpty else {
            return [:]
        }
        return [seed.todayLog.id: visibleMeals(seed.todayMeals, deletedEntryIDs: deletedEntryIDs)]
    }

    // MARK: Selected-day resolution

    public static func defaultSelectedDateString(for seed: DevRouteSeed) -> String {
        if seed.state == .selectedPreviousDay,
           let previousLog = seed.weekLogs.first(where: { $0.id != seed.todayLog.id }) {
            return previousLog.date
        }
        return seed.todayLog.date
    }

    /// Whether the user has ever logged anything before the given day.
    ///
    /// Drives the dashboard's void rule (design slice D2): a brand-new "day one"
    /// user (no history) gets the full plate hero; an empty day for a user with
    /// history collapses to the compact daylight+lens hero. History = any week
    /// log other than the selected day carrying meals or nonzero calories, or any
    /// non-selected-day meals in the fixture map.
    public static func hasLoggingHistory(
        seed: DevRouteSeed,
        selectedDateString: String,
        deletedEntryIDs: Set<String> = []
    ) -> Bool {
        let mealsByLogId = historyMealsByLogId(seed: seed, deletedEntryIDs: deletedEntryIDs)
        let selectedLogIds = Set(seed.weekLogs.filter { $0.date == selectedDateString }.map(\.id))
            .union(seed.todayLog.date == selectedDateString ? [seed.todayLog.id] : [])

        for (logId, meals) in mealsByLogId where !selectedLogIds.contains(logId) {
            if !meals.isEmpty {
                return true
            }
        }

        for log in seed.weekLogs where log.date != selectedDateString {
            if log.totals.calories > 0 {
                return true
            }
        }

        return false
    }

    public static func emptyDailyLog(dateString: String, profile: Profile) -> DailyLog {
        DailyLog(
            id: "empty-\(dateString)",
            userId: profile.id,
            date: dateString,
            totals: NutritionTotals(calories: 0, protein: 0, carbs: 0, fat: 0),
            scanCount: 0
        )
    }

    // MARK: Snapshot

    /// Compose the snapshot for the currently selected day, merging the seed's
    /// fixture meals with runtime overlays (saved meals win over fixtures with
    /// the same id; deleted ids are removed everywhere).
    public static func snapshot(
        seed: DevRouteSeed,
        selectedDateString: String?,
        locallySavedMeals: [Meal],
        deletedEntryIDs: Set<String>
    ) -> TodaySurfaceSnapshot {
        let dateString = selectedDateString ?? defaultSelectedDateString(for: seed)
        let logs = seed.weekLogs.isEmpty ? [seed.todayLog] : seed.weekLogs
        let selectedLog = logs.first { $0.date == dateString }
            ?? emptyDailyLog(dateString: dateString, profile: seed.profile)
        let mealsByLogId = historyMealsByLogId(seed: seed, deletedEntryIDs: deletedEntryIDs)
        let isTodayFixture = selectedLog.id == seed.todayLog.id
        let savedMeals = visibleMeals(
            locallySavedMeals.filter { $0.dailyLogId == selectedLog.id },
            deletedEntryIDs: deletedEntryIDs
        )
        let savedMealIDs = Set(locallySavedMeals.map(\.id))
        let dayFixtures = visibleMeals(
            isTodayFixture ? seed.todayMeals : (mealsByLogId[selectedLog.id] ?? []),
            deletedEntryIDs: deletedEntryIDs
        )
        let fixtureMeals = dayFixtures.filter { !savedMealIDs.contains($0.id) }
        let meals = (savedMeals + fixtureMeals).sorted { lhs, rhs in
            let first = BakerTimestamp.date(from: lhs.createdAt) ?? .distantPast
            let second = BakerTimestamp.date(from: rhs.createdAt) ?? .distantPast
            return (first, lhs.id) < (second, rhs.id)
        }
        let displayLog = (deletedEntryIDs.isEmpty && savedMeals.isEmpty && fixtureMeals.count == dayFixtures.count)
            ? selectedLog
            : dailyLog(selectedLog, reflecting: meals)
        let summary = DailySurfaceContentPresenter.dashboardSummary(
            profile: seed.profile,
            todayLog: displayLog,
            meals: meals
        )

        return TodaySurfaceSnapshot(
            dateString: dateString,
            log: selectedLog,
            isSelectedToday: dateString == seed.todayLog.date,
            meals: meals,
            summary: summary
        )
    }

    /// A zero-calorie meal still makes a logged day; an empty derived log does not.
    public static func loggedDates(_ logs: [DailyLog]) -> Set<String> {
        Set(logs.filter { log in
            if let count = log.mealCount { return count > 0 }
            return log.totals.calories > 0 || log.scanCount > 0
        }.map(\.date))
    }

    // MARK: Entry lookup

    public static func mealForEntryDetail(
        _ entryID: String,
        seed: DevRouteSeed,
        locallySavedMeals: [Meal],
        deletedEntryIDs: Set<String>
    ) -> Meal? {
        if let meal = visibleMeals(locallySavedMeals, deletedEntryIDs: deletedEntryIDs)
            .first(where: { $0.id == entryID }) {
            return meal
        }
        if let meal = visibleMeals(seed.todayMeals, deletedEntryIDs: deletedEntryIDs)
            .first(where: { $0.id == entryID }) {
            return meal
        }
        for meals in historyMealsByLogId(seed: seed, deletedEntryIDs: deletedEntryIDs).values {
            if let meal = meals.first(where: { $0.id == entryID }) {
                return meal
            }
        }
        return nil
    }
}

/// Minimal UTC `yyyy-MM-dd` arithmetic shared by the Today composition. Kept
/// separate (and platform-free) so both the composer and the view use one
/// calendar definition.
public enum TodayDateArithmetic {
    public static var gregorianCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }

    public static var dayFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = gregorianCalendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = gregorianCalendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    public static func parse(_ dateString: String) -> Date? {
        dayFormatter.date(from: dateString)
    }

    public static func isValidDayString(_ dateString: String) -> Bool {
        parse(dateString) != nil
    }
}

/// Recent destinations use calendar days so daylight-saving changes never skip a row.
enum TodayTransferDates {
    static func recent(source: String, today: String) -> [String] {
        (0...3).compactMap { YouDates.adding(-$0, to: today) }.filter { $0 != source }.prefix(3).map { $0 }
    }
}

extension YouHistory {
    /// Include the prior month's days at the start of a calendar page so its last week reaches Monday.
    func diaryWeeks(month: String, today: String) -> [CalendarLedgerWeek] {
        var weeks = weeks(month: month, today: today)
        guard let oldest = weeks.last, let monday = oldest.monday,
              monday < oldest.startDay else { return weeks }
        var days = oldest.days
        var previous = YouDates.adding(-1, to: oldest.startDay)
        while let key = previous, key >= monday {
            days.append(day(key))
            previous = YouDates.adding(-1, to: key)
        }
        weeks[weeks.count - 1] = CalendarLedgerWeek(startDay: monday, days: days, intake: oldest.intake)
        return weeks
    }
}

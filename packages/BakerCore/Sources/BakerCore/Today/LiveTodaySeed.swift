import Foundation
import BakerLedger

/// A live daily payload fetched through the ``DailyLogService`` / ``MealService``
/// protocols. Platform-free so it is assembled and tested in BakerCore, then
/// rendered by the native Today surface through ``LiveTodaySeedBuilder``.
public struct LiveTodayPayload: Equatable, Sendable {
    public var profile: Profile
    public var todayLog: DailyLog
    public var todayMeals: [Meal]
    public var recentLogs: [DailyLog]
    public var recentMealsByLogId: [String: [Meal]]

    public init(
        profile: Profile,
        todayLog: DailyLog,
        todayMeals: [Meal],
        recentLogs: [DailyLog] = [],
        recentMealsByLogId: [String: [Meal]] = [:]
    ) {
        self.profile = profile
        self.todayLog = todayLog
        self.todayMeals = todayMeals
        self.recentLogs = recentLogs
        self.recentMealsByLogId = recentMealsByLogId
    }
}

public extension LiveTodayPayload {
    /// Today, the most recent logged days, and any day the user has opened that those miss:
    /// a day picked from the Calendar can sit further back than the recent window.
    static func fetch(
        profile: Profile,
        dailyLogService: any DailyLogService,
        mealService: any MealService,
        recentDayCount: Int,
        openedDays: Set<String> = []
    ) async throws -> LiveTodayPayload {
        let todayLog = try await dailyLogService.fetchToday()
        let todayMeals = try await mealService.fetchMeals(dailyLogId: todayLog.id)

        var recentLogs: [DailyLog] = []
        var recentMealsByLogId: [String: [Meal]] = [:]
        if recentDayCount > 0 {
            recentLogs = (try? await dailyLogService.fetchRecentLogs(days: recentDayCount)) ?? []
        }
        let loadedDays = Set(recentLogs.map(\.date)).union([todayLog.date])
        for day in openedDays.subtracting(loadedDays).sorted(by: >) {
            if let log = try? await dailyLogService.fetchDay(date: day) { recentLogs.append(log) }
        }
        for log in recentLogs where log.id != todayLog.id {
            if let meals = try? await mealService.fetchMeals(dailyLogId: log.id) {
                recentMealsByLogId[log.id] = meals
            }
        }
        recentMealsByLogId[todayLog.id] = todayMeals

        return LiveTodayPayload(
            profile: profile,
            todayLog: todayLog,
            todayMeals: todayMeals,
            recentLogs: recentLogs,
            recentMealsByLogId: recentMealsByLogId
        )
    }
}

/// The past days pushed from the Calendar. Live Today keeps them loaded beside its recent window,
/// because a day further back than that window would otherwise open empty.
public struct LiveTodayOpenedDays: Equatable, Sendable {
    public private(set) var days: Set<String> = []

    public init() {}

    /// Records `day`; true when the loaded seed lacks it and a fresh read is needed.
    public mutating func open(_ day: String, loaded seed: DevRouteSeed?) -> Bool {
        guard days.insert(day).inserted else { return false }
        return seed?.weekLogs.contains { $0.date == day } != true
    }
}

/// Bridges a live daily payload onto the ``DevRouteSeed`` shape the Today
/// surface already renders from. The dashboard/calendar composition
/// (``TodaySurfaceComposer``) is agnostic to whether the seed came from
/// fixtures (mock mode) or from the local diary (live mode); this keeps mock rendering
/// byte-for-byte unchanged while giving live mode a real backing seed.
public enum LiveTodaySeedBuilder {
    /// Sort meals newest-first by `createdAt` (falling back to id) so the live
    /// ledger orders like the fixtures do.
    public static func sortedMeals(_ meals: [Meal]) -> [Meal] {
        meals.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt > rhs.createdAt
            }
            return lhs.id > rhs.id
        }
    }

    public static func seed(
        from payload: LiveTodayPayload,
        isLoading: Bool = false,
        errorMessage: String? = nil
    ) -> DevRouteSeed {
        let todayMeals = sortedMeals(payload.todayMeals)
        let recentMeals = payload.recentMealsByLogId.mapValues(sortedMeals)
        let hasLogged = !todayMeals.isEmpty || payload.todayLog.scanCount > 0

        var recentLogs = payload.recentLogs
        if recentLogs.first(where: { $0.id == payload.todayLog.id }) == nil {
            recentLogs.insert(payload.todayLog, at: 0)
        }

        return DevRouteSeed(
            profile: payload.profile,
            todayLog: payload.todayLog,
            todayMeals: todayMeals,
            mealItemsByMealId: [:],
            weekLogs: recentLogs,
            weekMealsByLogId: recentMeals,
            state: hasLogged ? .populated : .empty,
            isLoading: isLoading,
            todayErrorMessage: errorMessage
        )
    }

    /// Empty loading seed for a live launch before the diary's first read lands (or an
    /// empty fallback seed in non-live dev runs once an onboarding route completes).
    /// Avoids pulling offline dev fixtures into the live path.
    public static func loadingSeed(profile: Profile?, date: Date = Date(), isLoading: Bool = true) -> DevRouteSeed {
        let day = LedgerDay.string(for: date)
        let resolvedProfile = profile ?? Profile(
            id: "local-profile",
            name: "",
            gender: .male,
            birthYear: 1995,
            heightCm: 175,
            weightKg: 75,
            activityLevel: .moderate,
            goal: .maintain,
            calorieGoal: 2000,
            proteinGoal: 150,
            carbsGoal: 200,
            fatGoal: 65,
            onboardingComplete: false,
            theme: .system
        )
        let todayLog = DailyLog(
            id: day,
            userId: resolvedProfile.id,
            date: day,
            totals: .zero,
            scanCount: 0,
            mealCount: 0
        )
        return DevRouteSeed(
            profile: resolvedProfile,
            todayLog: todayLog,
            todayMeals: [],
            mealItemsByMealId: [:],
            weekLogs: [todayLog],
            weekMealsByLogId: [day: []],
            state: .empty,
            isLoading: isLoading
        )
    }
}

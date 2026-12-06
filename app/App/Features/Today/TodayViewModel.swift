import Foundation
import Observation
import SwiftUI
import UIKit

/// Owns the live-data lifecycle for the Today surface.
///
/// In mock/dev mode this model stays dormant (`liveSeed == nil`) and the Today
/// surface renders from the existing `DevRouteSeed` fixtures exactly as before —
/// the screenshot matrix depends on that byte-for-byte stability. In live mode
/// it reads today's `DailyLog` + `[Meal]` (with the recent days, and any older day
/// pushed from the Calendar) through the BakerCore `DailyLogService` / `MealService` protocols and
/// republishes them as a `DevRouteSeed` the surface already understands (via
/// `LiveTodaySeedBuilder`). Refreshes are re-run after a save, an edit or a delete.
@MainActor
@Observable
final class TodayViewModel {
    /// The live-backed seed the Today surface renders from. `nil` in mock mode
    /// (fixtures render instead) and until the first live read lands. Loading and
    /// error affordances are carried on the seed itself (`isLoading` /
    /// `todayErrorMessage`), matching how the fixtures drive those states, so no
    /// separate phase enum is needed.
    var visibility = TodayMealVisibility()
    private(set) var liveSeed: DevRouteSeed?

    private let dailyLogService: (any DailyLogService)?
    private let mealService: (any MealService)?
    private let recentDayCount: Int
    private var loadTask: Task<Void, Never>?
    private var hasLoadedOnce = false
    /// Past days pushed from the Calendar; each refresh keeps them loaded beside the recent window.
    private var openedDays = LiveTodayOpenedDays()

    /// True when the model is backed by live services (i.e. not mock mode).
    var isLive: Bool {
        dailyLogService != nil && mealService != nil
    }

    init(
        dailyLogService: (any DailyLogService)? = nil,
        mealService: (any MealService)? = nil,
        recentDayCount: Int = DailySurfaceContentPresenter.historyDayCount
    ) {
        self.dailyLogService = dailyLogService
        self.mealService = mealService
        self.recentDayCount = recentDayCount
    }

    /// Load today's data if we're live and haven't yet. Safe to call on every
    /// `onAppear`; it no-ops in mock mode and after the first successful load.
    func loadIfNeeded(profile: Profile?) {
        guard isLive, !hasLoadedOnce else {
            return
        }
        refresh(profile: profile)
    }

    /// A past day was pushed: read it when the recent window doesn't already hold it.
    func open(day: String, profile: Profile?) {
        guard isLive, openedDays.open(day, loaded: liveSeed) else { return }
        refresh(profile: profile)
    }

    /// Force a fresh read (pull-to-refresh, or after a mutation).
    func refresh(profile: Profile?, mealChanged: Bool = false) {
        guard let dailyLogService, let mealService else {
            return
        }
        // A skipped setup (D1) has no profile; its days still load, with no reference target.
        let profile = profile ?? .withoutReference

        loadTask?.cancel()
        let showLoadingOverlay = liveSeed == nil
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let payload = try await LiveTodayPayload.fetch(
                    profile: profile,
                    dailyLogService: dailyLogService,
                    mealService: mealService,
                    recentDayCount: recentDayCount,
                    openedDays: self.openedDays.days
                )
                if Task.isCancelled { return }
                // A publish that brings a meal back (an Undo) is animated as a whole, so what sits
                // below the list (Training) moves with it; only the list carries Today's own
                // animation, and the card would otherwise jump a row ahead of it.
                let restoring = self.visibility.isRestoring
                let reduceMotion = UIAccessibility.isReduceMotionEnabled
                withAnimation(restoring ? BakerMotion.resolved(BakerMotion.settle, reduceMotion: reduceMotion) : nil) {
                    self.apply(payload: payload)
                    self.visibility.publishedSeed(mealChanged: mealChanged)
                }
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                self.applyFailure(showLoadingOverlay: showLoadingOverlay, profile: profile)
            }
        }
    }

    /// Await the in-flight refresh (so SwiftUI's `.refreshable` keeps the
    /// spinner up until the live read settles).
    func awaitCurrentLoad() async {
        await loadTask?.value
    }

    func saveManualMeal(_ meal: Meal, isEditing: Bool, dateString: String) async throws -> Meal {
        guard let mealService else { throw URLError(.notConnectedToInternet) }
        if isEditing { return try await mealService.updateMeal(meal) }
        guard let dailyLogService else { throw URLError(.notConnectedToInternet) }
        let log = try await dailyLogService.fetchDay(date: dateString)
        return try await mealService.addMeal(NewMeal(
            dailyLogId: log.id, mealType: meal.mealType, name: meal.name,
            totals: meal.totals, portionDescription: meal.portionDescription, source: .manual,
            id: meal.id, createdAt: meal.createdAt
        ))
    }

    // MARK: - Apply

    private func apply(payload: LiveTodayPayload) {
        liveSeed = LiveTodaySeedBuilder.seed(
            from: payload
        )
        hasLoadedOnce = true
    }

    private func applyFailure(showLoadingOverlay: Bool, profile: Profile) {
        let message = BakerLocalization().text("dashboard.refreshFailed")
        if showLoadingOverlay || liveSeed == nil {
            // No prior data to fall back on — surface the error state.
            liveSeed = LiveTodaySeedBuilder.seed(
                from: LiveTodayPayload(
                    profile: profile,
                    todayLog: TodaySurfaceComposer.emptyDailyLog(
                        dateString: TodayDateArithmetic.dayFormatter.string(from: Date()),
                        profile: profile
                    ),
                    todayMeals: []
                ),
                errorMessage: message
            )
        } else {
            liveSeed?.todayErrorMessage = message
        }
    }
}

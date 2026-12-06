import SwiftUI
import BakerLedger
import UIKit

extension NativeRootView {
    @ViewBuilder
    func pushedEntryDetailScreen(
        entryID: String,
        appearance: BakerAppearance,
        palette: BakerPalette,
        l10n: BakerLocalization,
        formatter: NutritionFormatter
    ) -> some View {
        let seed = appRouteSeed(for: .today, appearance: appearance)
        let meal = mealForEntryDetail(entryID, seed: seed)

        if let meal {
            NativeMealDetailView(
                meal: meal,
                when: { entryDetailWhen($0, snapshot: todaySnapshot(for: seed), l10n: l10n) },
                initialItems: fixtureItems(for: meal, seed: seed),
                l10n: l10n,
                formatter: formatter,
                dayActions: dayOperations(seed, source: todaySnapshot(for: seed)),
                operations: savedMealOperations(for: meal, seed: seed),
                onEditQuickAdd: { appRouter.present(manualEntrySheet(forEditing: meal)) },
                onItemsEdited: { event in mealItemsEdited(event) },
                onSaved: { saved in
                    // Over fixtures, Today shows the edited meal (its name, numbers and place by time).
                    guard !todayModel.isLive else { return }
                    locallySavedMeals.removeAll { $0.id == saved.id }
                    locallySavedMeals.insert(saved, at: 0)
                    todayMutation += 1
                },
                onRepeat: { basket, source in
                    appRouter.present(.manualEntry(.init(repeatBasket: basket, prefill: basket.isEmpty ? NewMeal(prefilling: source) : nil)))
                },
                deleteUndoes: !(DevRouteGate.isEnabled && CommandLine.arguments.contains("-proofDeleteAlert")),
                onDelete: { await deleteEntry(meal) },
                // The zoom has landed: a deleted meal's row goes now. (`onDisappear` is a second,
                // later event; whichever comes first hides the row, once.)
                onLeft: { finishLeaving(meal.id) }
            )
            .environment(\.detailMealCopy, DetailMealCopy(meal: meal, operations: dayOperations(seed, source: todaySnapshot(for: seed))))
            .mealZoomDestination(id: meal.id, namespace: mealZoom)
            .onDisappear { finishLeaving(meal.id) }
        } else {
            BakerEmptyStateView(title: l10n.text("meals.detailTitle"), message: l10n.text("dashboard.noMeals"))
                .bakerPaperGround()
            .bakerPageTitle(l10n.text("meals.detailTitle"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    func manualEntrySheet(forEditing meal: Meal) -> BakerSheet {
        .manualEntry(ManualEntryPayload(prefill: NewMeal(prefilling: meal), editingMealId: meal.id, loggedAt: meal.createdAt))
    }

    func fixtureItems(for meal: Meal, seed: DevRouteSeed) -> [MealItem] {
        repeatedFixtureItems[meal.id] ?? seed.mealItemsByMealId[meal.id] ?? []
    }

    /// The saved meal's item edits: through the diary when live, in memory over fixtures.
    func savedMealOperations(for meal: Meal, seed: DevRouteSeed) -> SavedMealOperations? {
        guard let foodService else { return nil }
        if todayModel.isLive { return foodService.savedMealOperations(mealID: meal.id) }
        return .inMemory(meal, items: fixtureItems(for: meal, seed: seed), library: { try await foodService.library() })
    }

    /// Edit meal (37) stages its changes and commits once; Undo lives in the sheet, so Today only refreshes.
    func mealItemsEdited(_ event: SavedMealEditor.Event) {
        switch event {
        case .detailsChanged: todayModel.refresh(profile: environment.profile, mealChanged: true)
        }
    }

    /// Deletes local meals first and only then hides them, so a refused or
    /// failed request leaves the meal on screen with an error.
    @MainActor
    func deleteEntry(_ meal: Meal, undoingSave: Bool = false) async -> Bool {
        let day = appRouter.selectedDay ?? noticeToday
        var restore: (@Sendable () async throws -> Meal)?
        if todayModel.isLive {
            guard let foodService else { return false }
            do {
                restore = try await foodService.deleteForUndo(id: meal.id)
            } catch { return false }
        }

        if !undoingSave {
            undoReflow = true
            raiseNotice(.deleted(meal, wasOverlay: locallySavedMeals.contains { $0.id == meal.id }), on: day, restore: restore)
            BakerHaptic.warning.fire()
        }
        let hide = {
            locallySavedMeals.removeAll { $0.id == meal.id }
            // One animated update for the row, the list's height and Today's offset: hidden outside an
            // animation, the content shrinks at once and Today, scrolled to its end, jumps a row.
            if !deletedEntryIDs.contains(meal.id) { todayModel.visibility.hide(meal.id) }
            if todayModel.isLive { todayModel.refresh(profile: environment.profile) }
        }
        guard case .entryDetail(let shown) = appRouter.path.last, shown == meal.id else {
            hide()
            return true
        }
        // The meal's page zooms back into its row still showing the meal (hidden now, the page
        // would fall back to an empty state mid-zoom). The row takes no tap from here on, and
        // goes once the zoom has landed (`finishLeaving`), unless Undo already put it back.
        leavingMeals[meal.id] = hide
        popWithOwnHaptic { appRouter.closeEntryDetail() }
        // The zoom looks landed well inside a push (~0.25 s), as the prototype's row fades while
        // Today comes back. UIKit reports the end of the pop (`onLeft`, then `onDisappear`) only
        // ~0.9 s in, once its spring has settled below a pixel: waiting for it left the deleted row
        // sitting on Today for half a second. Those events stay as a backstop; the first one wins.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(BakerMotion.push))
            finishLeaving(meal.id)
        }
        return true
    }

    /// The deleted meal's page has left (or the fallback fired): its row goes now, once,
    /// unless Undo restored the meal.
    @MainActor
    func finishLeaving(_ id: String) {
        guard let hide = leavingMeals.removeValue(forKey: id) else { return }
        hide()
    }

    /// "Today · 13:05" for a meal on today's log, else its date and time.
    func entryDetailWhen(_ date: Date, snapshot: TodaySurfaceSnapshot, l10n: BakerLocalization) -> String {
        if snapshot.isSelectedToday, LedgerDay.string(for: date) == snapshot.dateString {
            return l10n.text("camera.todayAt", values: ["time": EntryTimestampFormatter.clockString(for: date)])
        }
        return EntryTimestampFormatter.dayClockString(for: date)
    }

    func dayOperations(_ seed: DevRouteSeed, source: TodaySurfaceSnapshot) -> NativeDayOperations {
        NativeDayOperations(ledger: todayModel.isLive ? diaryLedger : nil, today: seed.todayLog.date, source: source,
            fixture: { SavedMealContents(fixture: $0, items: fixtureItems(for: $0, seed: seed)) },
            applyFixture: { contents, day in
                var meal = contents.displayMeal
                meal.dailyLogId = todaySnapshot(for: seed, day: day).log.id
                locallySavedMeals.removeAll { $0.id == meal.id }
                locallySavedMeals.append(meal)
                repeatedFixtureItems[meal.id] = contents.items
            },
            didFinish: { day, key, closeDetail in
                let l10n = BakerLocalization()
                let today = seed.todayLog.date
                let title = day == today ? l10n.text("training.today") : day == YouDates.adding(-1, to: today)
                    ? l10n.text("history.yesterday") : YouFormat.dayMonth(day)
                if closeDetail { popWithOwnHaptic { appRouter.closeEntryDetail() } }
                todayModel.refresh(profile: environment.profile, mealChanged: true)
                todayMutation += 1
                BakerHaptic.success.fire()
                let go = l10n.text("day.go", values: ["day": title])
                raiseNotice(.destination(day: day, title: go, message: l10n.text(key)), on: source.dateString)
                UIAccessibility.post(notification: .announcement, argument: l10n.text(key) + ". " + go)
            })
    }

    func appRouteSeed(
        for branch: AppBranch,
        appearance: BakerAppearance
    ) -> DevRouteSeed {
        // Fixtures/history own meal data; the current persisted profile owns
        // identity and targets. A profile edit must not wait for a diary reload.
        var seed = todayModel.liveSeed
            ?? environment.currentDevRouteSeed
            ?? LiveTodaySeedBuilder.loadingSeed(profile: environment.profile, isLoading: todayModel.isLive)
        if let profile = environment.profile {
            seed.profile = profile
        }
        return seed
    }

    func todayRootScreen(
        seed: DevRouteSeed, day: String?, appearance: BakerAppearance, palette: BakerPalette,
        l10n: BakerLocalization, formatter: NutritionFormatter, router: BakerRouter
    ) -> some View {
        let snapshot = todaySnapshot(for: seed, day: day ?? seed.todayLog.date)
        let errored = (seed.todayErrorMessage != nil || TodayDevFixture.refreshFailed) && (todayModel.isLive || !todayErrorRecovered)
        // A day that already shows meals keeps them through a failed refresh, with a quiet Retry.
        let failed = errored && snapshot.meals.isEmpty
        let retry = { if todayModel.isLive { todayModel.refresh(profile: environment.profile) } else { todayErrorRecovered = true } }
        let addFood = { router.present(.manualEntry(ManualEntryPayload())) }
        let card = trainingModel.liftCard(on: snapshot.dateString)
        return ZStack {
            if failed {
                TodayReadFailure(palette: palette, l10n: l10n, retry: retry)
            } else if seed.isLoading {
                ProgressView().padding(20).bakerGroupCard()
                    .accessibilityLabel(l10n.text(.commonLoading))
                    .accessibilityIdentifier("native-today-loading")
            } else {
                TodayReflowGate(snapshot: snapshot, mutation: todayMutation + todayModel.visibility.mutation,
                                covered: router.sheet != nil || router.cover != nil, dismissals: modalDismissals) { snapshot, mutation in
                NativeTodayV2Surface(
                    mealZoom: mealZoom, snapshot: snapshot, mutation: mutation,
                    undo: undoReflow, reference: referenceTarget,
                    palette: palette, l10n: l10n, formatter: formatter,
                    dayActions: dayOperations(seed, source: snapshot), onAddFood: addFood,
                    onRepeat: { meal in
                        guard let operations = savedMealOperations(for: meal, seed: seed) else { return false }
                        let editor = SavedMealEditor(operations: operations) { _ in }
                        await editor.load()
                        guard let basket = editor.repeatBasket, router.selectedDay == day,
                              router.sheet == nil, router.cover == nil else { return false }
                        router.present(.manualEntry(.init(repeatBasket: basket, prefill: basket.isEmpty ? NewMeal(prefilling: meal) : nil)))
                        return true
                    },
                    onDelete: { await deleteEntry($0) }, onSelectEntry: { router.push(.entryDetail(id: $0)) },
                    leavingIDs: Set(leavingMeals.keys), toastShown: todayUndo?.day == snapshot.dateString
                )
                }
                .safeAreaInset(edge: .top, spacing: 0) { if errored { TodayRefreshRetry(palette: palette, l10n: l10n, retry: retry) } }.todayRetryInset(errored, reduceMotion: reduceMotion)
            }
        }
        .id("today-root")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(TodayToastSlot(notice: $todayUndo, day: snapshot.dateString,
                                 visible: day.map { router.path.last == .day($0) } ?? router.path.isEmpty,
                                 covered: router.sheet != nil || router.cover != nil, onUndo: undoTodayChange))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !seed.isLoading && !failed {
                NativeTodayActionTrayV2(mealZoom: mealZoom, isToday: day == nil, card: card,
                    onCamera: { barcode in
                        if !NativeScannerFixture.isActive { NativeCaptureSession.shared.open() }
                        cameraEntry = barcode ? .todayBarcode : .today
                        let moment = day.map { FoodLogMoment(day: $0, time: MealEntryDate.initialDate(selectedDay: $0)) }
                        router.cover(moment.map(BakerCover.logCamera) ?? .cameraCapture)
                    },
                    onFood: addFood,
                    onTraining: { router.openTraining(card: card, isToday: day == nil) },
                    onWorkout: {
                        Task {
                            if trainingModel.state.active == nil, !(await trainingModel.start()) { return }
                            router.openTraining(fromToday: .active)
                        }
                    })
            }
        }
        .task {
            #if DEBUG
            if !didShowSavedFixture, day == nil, environment.currentDevRoute?.screenName == "TodaySample",
               CommandLine.arguments.contains("-feTodaySaved"), let saved = snapshot.meals.last {
                didShowSavedFixture = true
                todayUndo = DayNotice(day: snapshot.dateString, action: .saved(saved), holdsForCapture: true)
            }
            #endif
            if !trainingModel.loaded { await trainingModel.load() }
            if trainingProofScreen != nil && !launchedTrainingProof && router.path.isEmpty { router.push(.training(.hub)) }
        }
        .onChange(of: workoutLanding.settledID, initial: true) { _, id in
            guard let id, day == nil, router.path.isEmpty else { return }
            raiseNotice(.workout(id: id, message: workoutLanding.message), on: snapshot.dateString)
            UIAccessibility.post(notification: .announcement, argument: workoutLanding.message)
            workoutLanding.reset()
        }
        .alert(l10n.text("camera.undoFailed"), isPresented: $todayUndoFailed) {
            Button(l10n.text("common.ok"), role: .cancel) {}
        }
        .bakerPaperGround()
        .accessibilityElement(children: .contain)  // The day's identifier leaves its controls' own intact.
        .accessibilityIdentifier(day == nil ? "native-today-root" : "native-past-day")
        .modifier(TodayBar(snapshot: snapshot, l10n: l10n, onCalendar: { router.openCalendar() },
                           onProfile: { router.replacePath(with: [.profile]) }))
    }

    // Today-surface composition (seed + runtime overlays) lives in BakerCore's
    // `TodaySurfaceComposer` so it is pure and unit-tested; these thin wrappers
    // thread the view's runtime state (`selectedTodayDateString`,
    // `locallySavedMeals`, `deletedEntryIDs`) into it and return the platform-free
    // `TodaySurfaceSnapshot` the Today views render from.
    /// The day logging and editing act on: the pushed past day, else today.
    func todaySnapshot(for seed: DevRouteSeed) -> TodaySurfaceSnapshot {
        todaySnapshot(for: seed, day: selectedTodayDateString ?? seed.todayLog.date)
    }

    func todaySnapshot(for seed: DevRouteSeed, day: String) -> TodaySurfaceSnapshot {
        TodaySurfaceComposer.snapshot(
            seed: seed,
            selectedDateString: day,
            locallySavedMeals: locallySavedMeals,
            deletedEntryIDs: deletedEntryIDs
        )
    }

    @ViewBuilder
    func nativeManualEntrySheet(
        payload: ManualEntryPayload,
        appearance: BakerAppearance,
        l10n: BakerLocalization,
        formatter: NutritionFormatter
    ) -> some View {
        let seed = appRouteSeed(for: .today, appearance: appearance)
        let today = seed.todayLog.date
        let day = payload.moment?.day ?? (payload.repeatBasket == nil ? todaySnapshot(for: seed).dateString : today)
        let loggedAt = payload.moment?.time ?? MealEntryDate.initialDate(selectedDay: day, existingTimestamp: payload.loggedAt, now: NativeCaptureFixture.logOpenedAt ?? Date())
        let finish = {
            if payload.repeatBasket != nil { popWithOwnHaptic { appRouter.popToRoot() } }
            appRouter.dismissPresented()
        }
        let quickAdd = { (model: FoodLogModel?, prefill: NewMeal?, onFinished: (() -> Void)?) in
            let time = model?.loggedAt ?? loggedAt
            return NativeManualEntrySheet(
                initialDraft: NativeManualEntryDraft(prefill: prefill, loggedAt: time),
                isEditing: payload.editingMealId != nil, defaultLoggedAt: time,
                l10n: l10n,
                formatter: formatter,
                onSave: { draft in await saveManualEntry(draft, editingMealId: payload.editingMealId, seed: seed, day: model?.destinationDay ?? day, returningToRoot: payload.repeatBasket != nil) },
                onFinished: onFinished,
                when: payload.editingMealId.flatMap { mealForEntryDetail($0, seed: seed) }.map { _ in
                    { entryDetailWhen($0, snapshot: todaySnapshot(for: seed), l10n: l10n) }
                }
            )
        }
        if payload.startsWithFoodSearch, let foodService {
            NativeFoodSearchView(
                model: FoodLogModel(service: foodService, day: day, loggedAt: loggedAt, basket: payload.repeatBasket ?? [], today: today),
                fixtureCalories: todayModel.isLive ? nil : { todaySnapshot(for: seed, day: $0).summary.consumedCalories },
                reference: referenceTarget, reservesAgain: seed.hasRecentMealsForLog,
                devStage: payload.foodStage, initialFood: payload.selectedFood, initialGrams: payload.selectedGrams, cameraProvider: selectedPhotoAnalysisProvider,
                onCapturedImage: { uri, moment in appRouter.dismissSheetThenCover(.scanProcessing(localImageID: uri, moment: moment)) },
                describe: describeContext(foodService: foodService),
                l10n: l10n, formatter: formatter,
                quickAdd: { model, prefill in quickAdd(model, prefill, finish) },
                onSaved: { saved in
                    finish()
                    mealSavedFromSheet(saved, seed: seed, day: saved.dailyLogId)
                })
        } else if payload.editingMealId == nil, let foodService {
            DatedQuickAddSheet(model: FoodLogModel(service: foodService, day: day, loggedAt: loggedAt, today: today)) {
                quickAdd($0, payload.prefill, finish)
            }
        } else {
            quickAdd(nil, payload.prefill, nil)
        }
    }

    /// A meal saved through the food bank, by search or a reviewed analysis, lands on Today.
    func mealSavedFromSheet(_ saved: Meal, seed: DevRouteSeed, day: String) {
        var meal = saved
        if !todayModel.isLive { meal.dailyLogId = todaySnapshot(for: seed, day: day).log.id }
        refreshTodayAfterSave(meal, dateString: day, seed: seed)
    }

    func manualEntryLoggedAt(payload: ManualEntryPayload, seed: DevRouteSeed) -> Date {
        let snapshot = todaySnapshot(for: seed)
        return MealEntryDate.initialDate(selectedDay: snapshot.dateString, existingTimestamp: payload.loggedAt,
                                         isSelectedToday: snapshot.isSelectedToday)
    }

    @MainActor
    func saveManualEntry(
        _ draft: NativeManualEntryDraft,
        editingMealId: String? = nil,
        seed: DevRouteSeed, day: String, returningToRoot: Bool
    ) async -> String? {
        let snapshot = todaySnapshot(for: seed, day: day)
        let title = draft.displayName()
        let existingMeal = editingMealId.flatMap { mealForEntryDetail($0, seed: seed) }
        let meal = Meal(
            id: editingMealId ?? draft.id,
            userId: existingMeal?.userId ?? seed.profile.id,
            dailyLogId: existingMeal?.dailyLogId ?? snapshot.log.id,
            scanEventId: existingMeal?.scanEventId,
            mealType: draft.storageMealType,
            name: title,
            photoURL: existingMeal?.photoURL,
            totals: draft.totals,
            portionDescription: draft.portionDescriptionValue(),
            source: existingMeal?.source ?? .manual,
            confidence: existingMeal?.confidence,
            createdAt: ISO8601DateFormatter().string(from: TodayDevFixture.loggedAt(draft.loggedAt))
        )
        do {
            let saved = todayModel.isLive
                ? try await todayModel.saveManualMeal(meal, isEditing: editingMealId != nil, dateString: day)
                : meal
            if returningToRoot { popWithOwnHaptic { appRouter.popToRoot() } }
            refreshTodayAfterSave(saved, dateString: day, seed: seed, editing: editingMealId != nil)
        } catch { return "meals.saveFailed" }
        return nil
    }

    func refreshTodayAfterSave(_ meal: Meal, dateString: String, seed: DevRouteSeed, editing: Bool = false) {
        todayErrorRecovered = true
        let visibleDay = todaySnapshot(for: seed).dateString
        let visible = visibleDay == dateString
        undoReflow = false
        if editing {
            // Undo of an edit would delete the meal: an edit raises no toast.
            todayUndo = nil
        } else {
            let otherDay = visible ? nil : FoodLogMoment.label(dateString, today: seed.todayLog.date, l10n: BakerLocalization())
            raiseNotice(.saved(meal, otherDay: otherDay), on: visibleDay)
        }

        if todayModel.isLive {
            // Live mode: the meal was already persisted through the service. Pull
            // the authoritative log/meals back rather than carrying an optimistic
            // overlay (which would double-count against the diary rows).
            todayModel.refresh(profile: environment.profile, mealChanged: true)
            return
        }

        locallySavedMeals.removeAll { $0.id == meal.id }
        locallySavedMeals.insert(meal, at: 0)
        todayMutation += 1
    }

    /// Undo's delete of a saved meal. `-proofUndoFails` (dev builds) fails it the way a real failure
    /// does: after the list has finished closing.
    func deleteForUndoOfSave(_ meal: Meal) async -> Bool {
        if DevRouteGate.isEnabled && CommandLine.arguments.contains("-proofUndoFails") {
            try? await Task.sleep(for: .seconds(BakerMotion.micro))
            return false
        }
        return await deleteEntry(meal, undoingSave: true)
    }

    var noticeToday: String { YouDates.today(fixtureDay: environment.currentDevRouteSeed?.todayLog.date) }

    func raiseNotice(_ action: TodayUndo, on day: String, restore: (@Sendable () async throws -> Meal)? = nil) {
        let notice = DayNotice(day: day, action: action, restore: restore)
        // Detail can publish the deletion immediately before popping back to its source day.
        if case .entryDetail = appRouter.path.last, day == (appRouter.selectedDay ?? noticeToday) { todayUndo = notice }
        else if notice.isVisible(on: appRouter.path, today: noticeToday) { todayUndo = notice }
    }

    func restoreFailedUndo(_ notice: DayNotice) {
        guard todayUndo == nil, notice.isVisible(on: appRouter.path, today: noticeToday) else { return }
        todayUndo = notice
        todayUndoFailed = true
    }

    func undoTodayChange(_ notice: DayNotice) async -> Bool {
        let today = noticeToday
        guard todayUndo == notice, notice.isVisible(on: appRouter.path, today: today) else { return false }
        switch notice.action {
        case let .saved(meal, otherDay):
            BakerHaptic.light.fire()
            todayUndo = nil
            if otherDay != nil {
                if await deleteForUndoOfSave(meal) { return true }
                restoreFailedUndo(notice)
                return true
            }
            undoReflow = true
            todayModel.visibility.hide(meal.id)
            guard await deleteForUndoOfSave(meal) else {
                undoReflow = false
                todayModel.visibility.didRestore(meal.id)
                todayModel.visibility.publishedSeed()
                restoreFailedUndo(notice)
                return true  // The failure is Today's to show: the toast that asked has gone.
            }
            return true
        case let .deleted(meal, wasOverlay):
            undoReflow = true
            BakerHaptic.light.fire()
            if todayModel.isLive {
                do {
                    guard let restore = notice.restore else { return false }
                    _ = try await restore()
                    todayModel.visibility.didRestore(meal.id)
                    todayModel.refresh(profile: environment.profile)
                } catch { return false }
            } else {
                // An Undo during the pop finds the meal not yet hidden: never add it twice.
                if wasOverlay, !locallySavedMeals.contains(where: { $0.id == meal.id }) { locallySavedMeals.insert(meal, at: 0) }
                todayModel.visibility.didRestore(meal.id)
                todayModel.visibility.publishedSeed()
            }
            // Restored before its page left: the row stays, and takes taps again.
            leavingMeals[meal.id] = nil
        case let .destination(day, _, _):
            todayUndo = nil
            BakerHaptic.selection.fire()
            popWithOwnHaptic {
                if day != today { appRouter.openCalendar() }
                appRouter.openDay(day, today: today)
            }
            return true
        case .workout: return true
        }
        if todayUndo == notice { todayUndo = nil }
        return true
    }


    func mealForEntryDetail(_ entryID: String, seed: DevRouteSeed) -> Meal? {
        TodaySurfaceComposer.mealForEntryDetail(
            entryID,
            seed: seed,
            locallySavedMeals: locallySavedMeals,
            deletedEntryIDs: deletedEntryIDs
        )
    }

}

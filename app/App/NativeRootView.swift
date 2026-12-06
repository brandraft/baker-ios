import BakerLedger
import SwiftUI
import UIKit

struct NativeRootView: View {
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) var accessibilityReduceTransparency
    @Environment(\.colorSchemeContrast) var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.diaryLedger) var diaryLedger
    @Environment(\.barcodeLookup) var barcodeLookup
    @EnvironmentObject var environment: BakerAppEnvironment
    /// Which of Today's dock buttons opened the camera: the camera itself, or the barcode glyph.
    @State var cameraEntry: CaptureEntry = .today
    @State var trainingDraft = TrainingFinishDraft()
    @Namespace var trainingZoom
    @State var trainingToasts = TrainingToasts()
    @State var launchedTrainingProof = false
    @State var workoutLanding = WorkoutLanding()
    @State var trainingModel: TrainingModel
    @State var appRouter = BakerRouter()
    @State var appBackHapticSuppressed = false
    @State var mealStatusOverPhoto = false
    @State var todayMutation = 0
    @State var modalDismissals = 0
    @State var todayUndo: DayNotice?
    #if DEBUG
    @State var didShowSavedFixture = false
    #endif
    /// Undo of a save failed. The toast that asked left at the tap, so Today says it.
    @State var todayUndoFailed = false
    /// Deleted meals whose page is still zooming back into their row, with how each row goes.
    @State var leavingMeals: [String: @MainActor () -> Void] = [:]
    @State var todaySwipeExclusion: CGRect = .null
    /// The past day the visible stack shows, or nil on Today; it follows the router's path.
    var selectedTodayDateString: String? { appRouter.selectedDay }
    var referenceTarget: Int? {
        // D1: one gate for every reader; a skipped diary has no profile, so no target anywhere.
        (environment.profile ?? environment.currentDevRouteSeed?.profile).flatMap { $0.hasReferenceTarget ? $0.calorieGoal : nil }
    }
    @State var todayErrorRecovered = false
    @Namespace var mealZoom
    @State var undoReflow = false
    var deletedEntryIDs: Set<String> { todayModel.visibility.hidden }
    /// Items of meals copied over fixtures (Copy day, Log today), which the seed doesn't hold.
    @State var repeatedFixtureItems: [String: [MealItem]] = [:]
    @State var locallySavedMeals: [Meal] = []
    @State var pendingSheetAfterCoverDismiss: BakerSheet?
    @State var settingsSaveFailed = false
    @State var settingsSaveTask: Task<Void, Never>?
    /// Backups' and About's counts, loaded when Settings opens so both pages paint them from the push's first frame.
    @State var settingsColophon: SettingsColophon?
    let devAccessibilityOptions: DevAccessibilityOptions
    let settingsStore: (any AppSettingsStore)?
    let profileService: (any ProfileService)?
    let analysisService: (any MealAnalyzing)?
    /// Present when the diary lives on the device; Settings offers export/import.
    let backupService: LocalLedgerBackupService?
    let foodService: FoodBankMealService?
    @State var subscription: BakerPlusModel?
    @State var todayModel: TodayViewModel

    init(
        trainingModel: TrainingModel? = nil,
        settingsStore: (any AppSettingsStore)? = nil,
        profileService: (any ProfileService)? = nil,
        analysisService: (any MealAnalyzing)? = nil,
        dailyLogService: (any DailyLogService)? = nil,
        mealService: (any MealService)? = nil,
        backupService: LocalLedgerBackupService? = nil,
        foodService: FoodBankMealService? = nil,
        subscription: BakerPlusModel? = nil,
        devAccessibilityOptions: DevAccessibilityOptions = .standard
    ) {
        _trainingModel = State(initialValue: trainingModel ?? TrainingModel(ledger: .onDevice()))
        self.settingsStore = settingsStore
        self.profileService = profileService
        self.analysisService = analysisService
        self.backupService = backupService
        self.foodService = foodService
        _subscription = State(initialValue: subscription)
        self.devAccessibilityOptions = devAccessibilityOptions
        _todayModel = State(initialValue: TodayViewModel(
            dailyLogService: dailyLogService,
            mealService: mealService
        ))
    }

    var body: some View {
        @Bindable var appRouter = appRouter
        let appearance = resolvedAppearance
        let palette = BakerColors.palette(for: appearance)
        let l10n = BakerLocalization.shared
        let formatter = NutritionFormatter.shared

        Group {
            if let appRoute = currentAppShellRoute {
                appShell(
                    appRoute,
                    appearance: appearance,
                    palette: palette,
                    l10n: l10n,
                    formatter: formatter,
                    router: appRouter,
                    path: $appRouter.path,
                    sheet: $appRouter.sheet,
                    cover: $appRouter.cover
                )
            } else if environment.rootDestination.isOnboardingFlow {
                NativeEntryFlow(profileService: profileService, subscription: subscription) {
                    updateSettings { $0.photoAnalysisProvider = .cloud }
                }
            } else {
                NativeAppLoading()
            }
        }
        .environment(\.locale, Locale(identifier: "en"))
        .dynamicTypeSize(devAccessibilityOptions.dynamicTypeSize ?? dynamicTypeSize)
        .environment(\.colorScheme, appearance == .dark ? .dark : .light)
        .preferredColorScheme(preferredColorScheme)
        .onPreferenceChange(MealPhotoStatusPreference.self) { mealStatusOverPhoto = $0 }
        .mealPhotoStatusBar(overPhoto: mealStatusOverPhoto)
    }

    var resolvedAppearance: BakerAppearance {
        switch environment.settings.theme {
        case .dark:
            return .dark
        case .light:
            return .light
        case .system:
            return colorScheme == .dark ? .dark : .light
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch environment.settings.theme {
        case .dark:
            return .dark
        case .light:
            return .light
        case .system:
            return nil
        }
    }

    var usesIncreasedContrast: Bool {
        colorSchemeContrast == .increased || devAccessibilityOptions.increaseContrast
    }

    var currentAppShellRoute: AppRoute? {
        guard case .app(let appRoute) = environment.rootDestination else {
            return nil
        }

        return appRoute
    }

    func appShell(
        _ appRoute: AppRoute,
        appearance: BakerAppearance,
        palette: BakerPalette,
        l10n: BakerLocalization,
        formatter: NutritionFormatter,
        router: BakerRouter,
        path: Binding<[BakerRoute]>,
        sheet: Binding<BakerSheet?>,
        cover: Binding<BakerCover?>
    ) -> some View {
        let seed = appRouteSeed(for: .today, appearance: appearance)
        let hasPresentedModal = sheet.wrappedValue != nil || cover.wrappedValue != nil

        return NavigationStack(path: path) {
            Group {
                // The Today surface stays rendered behind sheets/covers so a
                // half-height sheet dims the dashboard instead of floating over
                // a flat void (QA: "half way doesn't make sense"). It stays
                // hidden from accessibility and hit testing while covered.
                todayRootScreen(
                        seed: seed,
                        day: nil,
                        appearance: appearance,
                        palette: palette,
                        l10n: l10n,
                        formatter: formatter,
                        router: router
                    )
                    // Live-mode load trigger: without it the dashboard shimmers
                    // forever with no request ever issued. No-ops in mock/dev mode.
                    .task(id: environment.profile?.id) {
                        todayModel.loadIfNeeded(profile: environment.profile)
                    }
                    .refreshable {
                        guard todayModel.isLive else { return }
                        todayModel.refresh(profile: environment.profile)
                        await todayModel.awaitCurrentLoad()
                    }
                    // A decisive horizontal swipe on the dashboard opens the
                    // profile (QA request); simultaneous so vertical scrolling
                    // is untouched, and dominance check ignores diagonal drags.
                    // Drags that start on a meal belong to its swipe-to-delete.
                    .onPreferenceChange(TodaySwipeExclusionKey.self) { todaySwipeExclusion = $0 }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 40, coordinateSpace: .named(TodaySwipeExclusionKey.space))
                            .onEnded { value in
                                let dx = value.translation.width
                                let dy = value.translation.height
                                // Forward-navigation direction only: swipe right to left.
                                guard dx < -80, abs(dx) > abs(dy) * 2,
                                      !todaySwipeExclusion.contains(value.startLocation) else { return }
                                withAnimation(BakerMotion.resolved(.easeInOut(duration: 0.25), reduceMotion: reduceMotion)) {
                                    router.replacePath(with: [.profile])
                                }
                            }
                    )
                    .coordinateSpace(.named(TodaySwipeExclusionKey.space))
            }
            .navigationDestination(for: BakerRoute.self) { route in
                routeDestination(
                    route,
                    appearance: appearance,
                    palette: palette,
                    l10n: l10n,
                    formatter: formatter
                )
                .scrollContentBackground(.hidden)
                .bakerPaperGround()
            }
        }
        .onChange(of: appRouter.path.count) { previous, current in
            // motion.md: back is impact-light, by the bar's Back or the edge swipe alike.
            // Pops that fire their own haptic (a delete, a repeat, today's row) suppress it.
            guard current < previous else {
                appBackHapticSuppressed = false
                return
            }
            if appBackHapticSuppressed {
                appBackHapticSuppressed = false
            } else {
                BakerHaptic.light.fire()
            }
        }
        .accessibilityHidden(hasPresentedModal)
        .allowsHitTesting(!hasPresentedModal)
        .sheet(item: sheet, onDismiss: {
            modalDismissals += 1  // Releases Today's held reflow, if its frame watch hasn't already.
            _ = router.finishSheetDismissal()
        }) { sheet in
            sheetDestination(
                sheet,
                appearance: appearance,
                palette: palette,
                l10n: l10n,
                formatter: formatter
            )
            // Sheets/covers are separate presentation trees: the root's
            // preferredColorScheme and locale do NOT inherit. Without
            // re-applying, an in-app dark theme presents light modals and
            // system controls (DatePicker) format per device locale.
            .scrollContentBackground(.hidden)
            .bakerPaperGround()
            .environment(\.locale, Locale(identifier: "en"))
            .preferredColorScheme(preferredColorScheme)
            .background(TodayDismissalProbe())
        }
        .fullScreenCover(isPresented: Binding(get: { cover.wrappedValue != nil }, set: { showing in
            if !showing { cover.wrappedValue = nil }
        }), onDismiss: { modalDismissals += 1; coverDismissed() }) {
            if let active = router.cover {
                coverDestination(active, appearance: appearance, palette: palette, l10n: l10n, formatter: formatter)
                    .id(active.id)
                    // A cover doesn't inherit the root's dev text size override.
                    .dynamicTypeSize(devAccessibilityOptions.dynamicTypeSize ?? dynamicTypeSize)
                    .environment(\.locale, Locale(identifier: "en"))
                    .background(TodayDismissalProbe())
            }
        }
        .environment(router)
        .modifier(TodayCanvas())
        .tint(palette.textPrimary.color)
        .background(BakerSemanticColor.page.color.ignoresSafeArea())
        .onAppear {
            applyInitialRoute(appRoute, to: router)
        }
        .onChange(of: appRoute) { _, newRoute in
            applyInitialRoute(newRoute, to: router)
        }
        .onChange(of: router.path) { _, newPath in
            if !newPath.isEmpty { workoutLanding.reset() }
            if let notice = todayUndo, !notice.isVisible(on: newPath, today: noticeToday) { todayUndo = nil }
            if newPath.last == .training(.active), let toast = trainingToasts.current { trainingToasts.dismiss(toast) }
        }
    }

    var trainingProofScreen: String? {
        environment.currentDevRoute.flatMap { TrainingScreens.names.contains($0.screenName) ? $0.screenName : nil }
    }

    @ViewBuilder
    func routeDestination(
        _ route: BakerRoute,
        appearance: BakerAppearance,
        palette: BakerPalette,
        l10n: BakerLocalization,
        formatter: NutritionFormatter
    ) -> some View {
        switch route {
        case .training(let page):
            NativeTrainingView(model: trainingModel, proofScreen: launchedTrainingProof ? nil : trainingProofScreen, route: page,
                               router: appRouter, draft: trainingDraft, zoom: trainingZoom, toasts: trainingToasts,
                               discardLogger: {
                                   guard appRouter.path.last == .training(.active) else { return }
                                   popWithOwnHaptic { appRouter.path.removeLast() }
                               },
                               finishDisappeared: {
                                   if appRouter.path.isEmpty { workoutLanding.didPop() }
                               }) { id in
                workoutLanding.prepare(id: id, model: trainingModel, draft: trainingDraft)
                popWithOwnHaptic { appRouter.popToRoot() }
            }
            .onDisappear { if page == .hub { launchedTrainingProof = true } }
        case .calendar:
            calendarPage(appearance: appearance, l10n: l10n, formatter: formatter)
        case .day(let day):
            pastDayPage(day, appearance: appearance, palette: palette, l10n: l10n, formatter: formatter)
        case .entryDetail(let id):
            pushedEntryDetailScreen(
                entryID: id,
                appearance: appearance,
                palette: palette,
                l10n: l10n,
                formatter: formatter
            )
        case .profile:
            nativeProfileScreen(seed: appRouteSeed(for: .profile, appearance: appearance), l10n: l10n, formatter: formatter)
        case .settings:
            nativeSettingsScreen(l10n: l10n)
        case .settingsPage(let page):
            NativeSettingsPageView(
                page: page, l10n: l10n, photoAnalysisProvider: setting(\.photoAnalysisProvider),
                appleAnalysisAvailable: ApplePhotoAnalysis.isAvailable || ApplePhotoAnalysis.isTextAvailable, diaryBackup: diaryBackupActions,
                subscription: subscription, dailyCopy: environment.settings.iCloudSnapshots, colophon: settingsColophon
            )
            .task { if settingsColophon == nil { await loadSettingsColophon() } }
        }
    }

    @ViewBuilder
    func sheetDestination(
        _ sheet: BakerSheet,
        appearance: BakerAppearance,
        palette: BakerPalette,
        l10n: BakerLocalization,
        formatter: NutritionFormatter
    ) -> some View {
        let content = NavigationStack {
            Group {
                switch sheet {
                case .nutrients(let day, let summary):
                    NativeNutrientsSheet(day: day, summary: summary, palette: palette, l10n: l10n, formatter: formatter)
                case .manualEntry(let payload):
                    nativeManualEntrySheet(payload: payload, appearance: appearance, l10n: l10n, formatter: formatter)
                case .editProfile:
                    NativeEditProfileSheet(profile: editableProfile(appearance: appearance), l10n: l10n,
                                           formatter: formatter, onSave: saveEditedProfile)
                }
            }
            
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: BakerRoute.self) { route in
                routeDestination(
                    route,
                    appearance: appearance,
                    palette: palette,
                    l10n: l10n,
                    formatter: formatter
                )
                .toolbar(.visible, for: .navigationBar)
                .scrollContentBackground(.hidden)
                .bakerPaperGround()
            }
        }
        .presentationDragIndicator(.visible)
        .dynamicTypeSize(devAccessibilityOptions.dynamicTypeSize ?? dynamicTypeSize)

        content
            .presentationDetents([.large])
    }

    @ViewBuilder
    func coverDestination(
        _ cover: BakerCover,
        appearance: BakerAppearance,
        palette: BakerPalette,
        l10n: BakerLocalization,
        formatter: NutritionFormatter
    ) -> some View {
        switch cover {
        case .cameraCapture:
            nativeCameraCaptureCover(
                appearance: appearance,
                l10n: l10n,
                formatter: formatter
            )
            .mealZoomDestination(id: "camera", namespace: mealZoom)
        case .logCamera(let moment):
            nativeCameraCaptureCover(moment: moment, appearance: appearance, l10n: l10n, formatter: formatter)
        case .scanProcessing(let localImageID, let moment):
            nativeScanProcessingCover(
                localImageID: localImageID, moment: moment,
                appearance: appearance,
                l10n: l10n,
                formatter: formatter
            )
        case .scanResult(let payload):
            nativeScanResultCover(
                payload: payload,
                appearance: appearance,
                l10n: l10n,
                formatter: formatter
            )
        }
    }

    func applyInitialRoute(_ appRoute: AppRoute, to router: BakerRouter) {
        router.replacePath(with: appRoute.initialPath)
        if let cover = appRoute.initialCover {
            if case .cameraCapture = cover { cameraEntry = .today }
            router.cover(cover)
        } else if let sheet = appRoute.initialSheet {
            router.present(sheet)
        } else {
            router.dismissPresented()
        }
    }

    /// The Calendar, pushed over Today. A day pushes that past day; today's row and Today go back.
    func calendarPage(appearance: BakerAppearance, l10n: BakerLocalization, formatter: NutritionFormatter) -> some View {
        let seed = appRouteSeed(for: .today, appearance: appearance)
        let today = YouDates.today(fixtureDay: environment.currentDevRoute == nil ? nil : seed.todayLog.date)
        return NativeCalendarLedger(
            today: today, target: referenceTarget, ledger: diaryLedger,
            fixture: environment.currentDevRoute != nil && !todayModel.isLive ? YouDevFixtures.history(seed: seed, gaps: environment.currentDevRoute?.screenName == "CalendarGaps") : nil,
            l10n: l10n, formatter: formatter,
            onSelect: { day in popWithOwnHaptic { appRouter.openDay(day, today: today) } },
            onToday: { appRouter.popToRoot() }
        )
    }

    /// A past day, pushed from the Calendar: Today's surface for that day under the system bar,
    /// with Back and a + that logs to it.
    /// Runs a navigation change whose caller already fired a haptic; a pop it causes skips Back's.
    func popWithOwnHaptic(_ change: () -> Void) {
        let depth = appRouter.path.count
        change()
        if appRouter.path.count < depth { appBackHapticSuppressed = true }
    }

    func pastDayPage(
        _ day: String,
        appearance: BakerAppearance,
        palette: BakerPalette,
        l10n: BakerLocalization,
        formatter: NutritionFormatter
    ) -> some View {
        todayRootScreen(
            seed: appRouteSeed(for: .today, appearance: appearance),
            day: day,
            appearance: appearance,
            palette: palette,
            l10n: l10n,
            formatter: formatter,
            router: appRouter
        )
        .task(id: day) { todayModel.open(day: day, profile: environment.profile ?? environment.currentDevRouteSeed?.profile) }
    }

    func dismissCoverThenPresent(_ sheet: BakerSheet) {
        pendingSheetAfterCoverDismiss = sheet
        appRouter.dismissPresented()
    }

    func coverDismissed() {
        guard let pendingSheet = pendingSheetAfterCoverDismiss else { return }

        pendingSheetAfterCoverDismiss = nil
        Task { @MainActor in
            await Task.yield()
            appRouter.present(pendingSheet)
        }
    }

}

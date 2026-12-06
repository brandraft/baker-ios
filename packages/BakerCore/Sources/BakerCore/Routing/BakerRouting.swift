import Foundation
import BakerNutrition
import Observation

public enum RootDestination: Equatable, Sendable {
    case loading
    case welcome
    case onboarding(OnboardingRoute)
    case app(AppRoute)

    /// Welcome and the onboarding steps, which share one navigation stack.
    public var isOnboardingFlow: Bool {
        switch self {
        case .welcome, .onboarding: return true
        case .loading, .app: return false
        }
    }
}

public enum AppBootstrapPhase: Equatable, Sendable {
    case idle
    case loading
    case ready
    case failed(AppBootstrapFailure)
}

public enum AppBootstrapFailure: String, Codable, Equatable, Sendable {
    case profileLoadFailed
}

public enum OnboardingRoute: String, Codable, CaseIterable, Sendable {
    case gender = "Gender"
    case birthYear = "BirthYear"
    case body = "Body"
    case activity = "Activity"
    case goal = "Goal"
    case goalValidation = "GoalValidation"
    case progressProjection = "ProgressProjection"
    case summary = "Summary"
    /// Ready (08): where Skip lands. Its Start saves no profile (D1).
    case ready = "Ready"
}

public enum AppBranch: String, Codable, CaseIterable, Sendable {
    case today = "Dashboard"
    case profile = "Profile"
    /// The Calendar pushed over Today; with `previousDay` the past day is pushed over it.
    case calendar = "Calendar"

    /// The navigation path a branch opens on. Today is the root, so its path is empty.
    public func path(previousDay: String? = nil) -> [BakerRoute] {
        switch self {
        case .today: return previousDay.map { [.calendar, .day($0)] } ?? []
        case .profile: return [.profile]
        case .calendar: return [.calendar] + (previousDay.map { [.day($0)] } ?? [])
        }
    }
}

/// The initial route handed to `BakerRouter` when entering the app shell.
public struct AppRoute: Equatable, Sendable {
    public var branch: AppBranch
    public var initialPath: [BakerRoute]
    public var initialSheet: BakerSheet?
    public var initialCover: BakerCover?

    public init(
        branch: AppBranch = .today,
        path: [BakerRoute]? = nil,
        sheet: BakerSheet? = nil,
        cover: BakerCover? = nil
    ) {
        self.branch = branch
        self.initialPath = path ?? branch.path()
        self.initialSheet = sheet
        self.initialCover = cover
    }
}

@MainActor
@Observable
public final class BakerRouter {
    public var path: [BakerRoute] {
        didSet {
            if seatedTrainingHub && !path.contains(.training(.hub)) { seatedTrainingHub = false }
        }
    }
    public private(set) var seatedTrainingHub = false
    public var sheet: BakerSheet?
    public var cover: BakerCover?
    private var coverAfterSheetDismissal: BakerCover?

    public init(
        path: [BakerRoute] = [],
        sheet: BakerSheet? = nil,
        cover: BakerCover? = nil
    ) {
        self.path = path
        self.sheet = sheet
        self.cover = cover
    }

    public func push(_ route: BakerRoute) {
        path.append(route)
    }

    public func replacePath(with routes: [BakerRoute]) {
        path = routes
    }

    public func present(_ sheet: BakerSheet) {
        coverAfterSheetDismissal = nil
        self.sheet = sheet
        cover = nil
    }

    public func cover(_ cover: BakerCover) {
        coverAfterSheetDismissal = nil
        self.cover = cover
        sheet = nil
    }

    public func dismissPresented() {
        coverAfterSheetDismissal = nil
        sheet = nil
        cover = nil
    }

    /// Wait for the actual sheet dismissal before presenting a photo-processing cover.
    public func dismissSheetThenCover(_ next: BakerCover) {
        guard sheet != nil else { cover(next); return }
        coverAfterSheetDismissal = next
        sheet = nil
    }

    @discardableResult
    public func finishSheetDismissal() -> Bool {
        guard let next = coverAfterSheetDismissal else { return false }
        coverAfterSheetDismissal = nil
        cover(next)
        return true
    }

    public func popToRoot() {
        path.removeAll()
    }

    /// Closes a meal page that tops the stack and keeps the page under it, so deleting a meal
    /// from a past day stays on that day rather than jumping back to Today.
    public func closeEntryDetail() {
        guard case .entryDetail = path.last else { return }
        path.removeLast()
    }

    /// Today's calendar button pushes the Calendar onto Today's stack.
    public func openCalendar() {
        path = [.calendar]
    }

    /// A day from the Calendar pushes that past day. Today's own row goes back to Today,
    /// the page that already shows it, rather than pushing a second copy.
    public func openDay(_ day: String, today: String) {
        guard day != today else { popToRoot(); return }
        if let calendar = path.lastIndex(of: .calendar) { path.removeSubrange((calendar + 1)...) }
        path.append(.day(day))
    }

    /// Today's dock always opens the Training hub. A past day's dock opens that day's workout: its receipt
    /// once finished, the logger while it still runs.
    public func openTraining(card: TodayLiftCard?, isToday: Bool) {
        guard !isToday, let card else { openTraining(fromToday: nil); return }
        openTraining(fromToday: card.isFinished ? .saved(card.workoutID) : .active)
    }

    public func openTraining(fromToday page: TrainingRoute?) {
        seatedTrainingHub = page != nil
        var routes = path + [.training(.hub)]
        if let page { routes.append(.training(page)) }
        replacePath(with: routes)
    }

    /// The dumbbell in All sets returns to Training, including from a direct lift-card entry.
    public func returnToTrainingHub() {
        if let hub = path.lastIndex(of: .training(.hub)) {
            path.removeSubrange((hub + 1)...)
        } else if let first = path.firstIndex(where: { if case .training = $0 { return true }; return false }) {
            path.replaceSubrange(first..., with: [.training(.hub)])
        }
    }

    public func removeMissingRoutine(from ids: [String]) {
        guard let index = path.firstIndex(where: {
            if case .training(.routine(let id)) = $0 { return !ids.contains(id) }
            return false
        }) else { return }
        path.removeSubrange(index...)
    }

    /// The day the visible stack shows: the deepest pushed past day, or nil for Today.
    /// Logging, editing and deleting from a past day act on this day.
    public var selectedDay: String? {
        BakerRoute.selectedDay(in: path)
    }

    /// Pushes a Settings page on top of whatever is showing.
    public func open(_ page: SettingsPage) {
        push(.settingsPage(page))
    }
}

public enum TrainingRoute: Hashable, Sendable {
    case hub
    case routine(String)
    case active, finish, history
    case saved(String)
    case exercise(String)
}

public enum BakerRoute: Hashable, Sendable {
    case training(TrainingRoute)
    case calendar
    /// A past day, as its `yyyy-MM-dd` key.
    case day(String)
    case entryDetail(id: String)
    case profile
    case settings
    case settingsPage(SettingsPage)

    public static func selectedDay(in path: [BakerRoute]) -> String? {
        for route in path.reversed() { if case .day(let day) = route { return day } }
        return nil
    }
}

public enum BakerSheet: Identifiable, Equatable, Sendable {
    case nutrients(day: String, summary: DayNutrientSummary)
    case manualEntry(ManualEntryPayload)
    case editProfile

    public var id: String {
        switch self {
        case .nutrients(let day, _): return "nutrients-\(day)"
        case .manualEntry(let payload):
            return "manual-entry-\(payload.editingMealId ?? payload.prefill?.scanEventId ?? payload.prefill?.id ?? "new")"
        case .editProfile:
            return "edit-profile"
        }
    }
}

public enum BakerCover: Identifiable, Equatable, Sendable {
    case cameraCapture
    case logCamera(FoodLogMoment)
    case scanProcessing(localImageID: String, moment: FoodLogMoment? = nil)
    case scanResult(ScanReviewPayload)

    public var id: String {
        switch self {
        case .cameraCapture, .logCamera:
            return "camera-capture"
        case .scanProcessing(let localImageID, _):
            return "scan-processing-\(localImageID)"
        case .scanResult(let payload):
            return "scan-result-\(payload.analysis.id)"
        }
    }
}

/// An analysis waiting for review: the photo it came from (nil for a typed description).
public struct ScanReviewPayload: Equatable, Sendable {
    public var moment: FoodLogMoment?
    public var analysis: MealAnalysis
    public var imageURI: String?
    public var storageMealType: MealType
    /// Dev routes only: opens the review with a stage presented over offline fixtures.
    public var devStage: ScanReviewDevStage?
    /// Where each analysed item sits in the photo, by its position in `analysis.items`.
    /// Live perception has no locations, so only offline fixtures fill this.
    public var regions: [Int: ScanPhotoRegion]

    public init(analysis: MealAnalysis, imageURI: String?, storageMealType: MealType = .lunch, devStage: ScanReviewDevStage? = nil,
                regions: [Int: ScanPhotoRegion] = [:]) {
        self.analysis = analysis
        self.imageURI = imageURI
        self.storageMealType = storageMealType
        self.devStage = devStage
        self.regions = regions
    }
}

public enum ScanProcessingPresentationState: Equatable, Sendable {
    case analyzing
    case failed(messageKey: String)
}

public enum ScanProcessingPolicy {
    /// Per-photo confirmation is not shown once one-time Cloud Scan consent has been granted.
    public static func requiresPhotoConsent(hasDevRoute: Bool, provider: PhotoAnalysisProvider = .cloud) -> Bool {
        false
    }

    public static func startsAutomatically(hasDevRoute: Bool) -> Bool {
        !hasDevRoute
    }

    public static func canUseOfflineFixtures(hasDevRoute: Bool) -> Bool {
        hasDevRoute
    }
}

public struct ManualEntryPayload: Equatable, Sendable {
    public var moment: FoodLogMoment?
    public var repeatBasket: [FoodSelection]?
    public var prefill: NewMeal?
    public var editingMealId: String?
    public var loggedAt: String?
    /// Dev routes only: opens the food search at a captured stage over offline fixtures.
    public var selectedFood: Food?
    /// The grams chosen on a barcode product before its portion sheet opens.
    public var selectedGrams: Double?
    public var foodStage: FoodSearchStage?

    public init(moment: FoodLogMoment? = nil, repeatBasket: [FoodSelection]? = nil, prefill: NewMeal? = nil, editingMealId: String? = nil, loggedAt: String? = nil, foodStage: FoodSearchStage? = nil, selectedFood: Food? = nil, selectedGrams: Double? = nil) {
        self.moment = moment
        self.repeatBasket = repeatBasket
        self.prefill = prefill
        self.editingMealId = editingMealId
        self.loggedAt = loggedAt
        self.foodStage = foodStage
        self.selectedFood = selectedFood
        self.selectedGrams = selectedGrams
    }

    /// A new meal with nothing prefilled starts at the food search; edits and scan fallbacks
    /// open the numeric form.
    public var startsWithFoodSearch: Bool { prefill == nil && editingMealId == nil }
}

// MARK: - Settings pages

/// The pages Settings and You push. Each is a `BakerRoute` on the root stack's path, so a page
/// opened from inside another one (a legal page from Privacy or About) always lands on top,
/// and one Back returns to the page it was opened from.
public enum SettingsPage: String, CaseIterable, Hashable, Sendable {
    case plus = "BakerPlus"
    case appIcon = "SettingsAppIcon"
    case provider = "SettingsProvider"
    case backups = "SettingsBackups"
    case privacy = "SettingsPrivacy"
    case about = "SettingsAbout"
    case licences = "Licences"
    case privacyPolicy = "PrivacyPolicy"
    case terms = "Terms"

    /// Dev screens that open Settings: each page by its name.
    public static let devScreenNames: Set<String> = Set(allCases.map(\.rawValue)).union(["BakerPlusActive", "SettingsDiagnostics", "MacroFactorReview"])

    /// The root path a Settings dev screen opens with: You, Settings, then the page it names.
    /// Any other screen (and the live app) opens Settings itself.
    public static func path(opening screenName: String?) -> [BakerRoute] {
        let settings: [BakerRoute] = [.profile, .settings]
        if screenName == "BakerPlusActive" { return settings + [.settingsPage(.plus)] }
        if screenName == "MacroFactorReview" { return settings + [.settingsPage(.backups)] }
        guard let screenName, let page = SettingsPage(rawValue: screenName) else { return settings }
        return settings + [.settingsPage(page)]
    }
}

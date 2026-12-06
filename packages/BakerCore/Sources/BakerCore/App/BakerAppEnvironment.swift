import Combine
import Foundation

public struct AppSettings: Codable, Equatable, Sendable {
    public var theme: ThemePreference
    public var fontPreference: FontPreference
    public var textSizePreference: TextSizePreference
    /// Nil follows device availability until the user explicitly chooses.
    public var photoAnalysisProvider: PhotoAnalysisProvider?
    // Keep the original inventory keys for settings and backup compatibility.
    public var trainingPlates: TrainingPlateSettings
    /// Daily diary copies in the user's iCloud Drive; off until the user turns them on.
    public var iCloudSnapshots: Bool

    public init(
        theme: ThemePreference = .system,
        fontPreference: FontPreference = .editorial,
        textSizePreference: TextSizePreference = .system,
        photoAnalysisProvider: PhotoAnalysisProvider? = nil,
        trainingPlates: TrainingPlateSettings = .init(),
        iCloudSnapshots: Bool = false
    ) {
        self.theme = theme
        self.fontPreference = fontPreference
        self.textSizePreference = textSizePreference
        self.photoAnalysisProvider = photoAnalysisProvider
        self.trainingPlates = trainingPlates
        self.iCloudSnapshots = iCloudSnapshots
    }

    /// Backups written before baker became English-only also carry `language` and
    /// `numeralStyle`, and ones written before every analysis was reviewed carry
    /// `reviewEstimatesBeforeSave`; they are not keys here, so decoding ignores them.
    private enum CodingKeys: String, CodingKey {
        case theme, fontPreference, textSizePreference, photoAnalysisProvider, trainingPlates, iCloudSnapshots
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        theme = try c.decode(ThemePreference.self, forKey: .theme)
        fontPreference = try c.decodeIfPresent(FontPreference.self, forKey: .fontPreference) ?? .editorial
        textSizePreference = try c.decodeIfPresent(TextSizePreference.self, forKey: .textSizePreference) ?? .system
        photoAnalysisProvider = try c.decodeIfPresent(PhotoAnalysisProvider.self, forKey: .photoAnalysisProvider)
        trainingPlates = try c.decodeIfPresent(TrainingPlateSettings.self, forKey: .trainingPlates) ?? .init()
        if !trainingPlates.valid { trainingPlates = .init() }
        iCloudSnapshots = try c.decodeIfPresent(Bool.self, forKey: .iCloudSnapshots) ?? false
    }
}

@MainActor
public final class BakerAppEnvironment: ObservableObject {
    @Published public var rootDestination: RootDestination
    @Published public var settings: AppSettings
    @Published public var profile: Profile?
    @Published public var onboardingDraft: OnboardingDraft
    @Published public var currentDevRoute: DevRouteRequest?
    @Published public var currentDevRouteSeed: DevRouteSeed?
    @Published public private(set) var bootstrapPhase: AppBootstrapPhase
    @Published public private(set) var lastBootstrapFailure: AppBootstrapFailure?
    /// Setup opened from inside the app (D1): where leaving About you returns. Nil for first-run setup.
    @Published public private(set) var referenceSetupReturn: AppRoute?
    private var routeOperationID = 0

    public init(
        rootDestination: RootDestination = .loading,
        settings: AppSettings = AppSettings(),
        profile: Profile? = nil,
        onboardingDraft: OnboardingDraft = OnboardingDraft(),
        currentDevRoute: DevRouteRequest? = nil,
        currentDevRouteSeed: DevRouteSeed? = nil,
        bootstrapPhase: AppBootstrapPhase = .idle,
        lastBootstrapFailure: AppBootstrapFailure? = nil
    ) {
        self.rootDestination = rootDestination
        self.settings = settings
        self.profile = profile
        self.onboardingDraft = profile.map(OnboardingDraft.init(profile:)) ?? onboardingDraft
        self.currentDevRoute = currentDevRoute
        self.currentDevRouteSeed = currentDevRouteSeed
        self.bootstrapPhase = bootstrapPhase
        self.lastBootstrapFailure = lastBootstrapFailure
    }

    public func apply(devRoute: DevRouteRequest) {
        _ = beginRouteOperation()
        guard let destination = DevRouteParser.rootDestination(for: devRoute) else {
            return
        }

        let seed = SwiftUIDevFixtures.seed(for: devRoute)
        currentDevRoute = devRoute
        currentDevRouteSeed = seed
        profile = seed.profile
        onboardingDraft = OnboardingDraft(profile: seed.profile)
        if devRoute.screenName == "Activity" { onboardingDraft.goal = nil }
        // About you opened from Profile (D1 proofs): no Welcome beneath, no Skip, Back leaves setup.
        referenceSetupReturn = devRoute.screenName == DevRouteParser.setupFromAppScreenName ? AppRoute(branch: .profile) : nil
        settings.theme = devRoute.appearance == .dark ? .dark : .light

        rootDestination = destination
        bootstrapPhase = .ready
        lastBootstrapFailure = nil
    }

    public func loadPersistedSettings(from store: any AppSettingsStore) async throws {
        settings = try await store.load()
    }

    public func saveSettings(to store: any AppSettingsStore) async throws {
        try await store.save(settings)
    }

    public func showWelcome() {
        _ = beginRouteOperation()
        lastBootstrapFailure = nil
        bootstrapPhase = .ready
        rootDestination = .welcome
    }

    public func replayOnboarding() {
        _ = beginRouteOperation()
        referenceSetupReturn = nil
        onboardingDraft = OnboardingDraft()
        lastBootstrapFailure = nil
        bootstrapPhase = .ready
        rootDestination = .welcome
    }

    public func showOnboardingRoute(_ route: OnboardingRoute) {
        _ = beginRouteOperation()
        rootDestination = .onboarding(route)
    }

    public func selectOnboardingGender(_ gender: Gender) {
        onboardingDraft.gender = gender
    }

    public func setOnboardingBirthYear(_ birthYear: Int) {
        onboardingDraft.setBirthYear(birthYear)
    }

    public func setOnboardingHeightCm(_ heightCm: Double) {
        onboardingDraft.setHeightCm(heightCm)
    }

    public func setOnboardingWeightKg(_ weightKg: Double) {
        onboardingDraft.setWeightKg(weightKg)
    }

    public func ensureOnboardingBodyDefaults() {
        OnboardingMeasurementControlPolicy.ensureBodyDefaults(&onboardingDraft)
    }

    public func selectOnboardingActivityLevel(_ activityLevel: ActivityLevel) {
        onboardingDraft.activityLevel = activityLevel
    }

    public func setOnboardingPace(_ pace: Double) { onboardingDraft.setPace(pace) }

    public func selectOnboardingGoal(_ goal: Goal) {
        onboardingDraft.goal = goal
    }

    public func canAdvanceOnboarding(from route: OnboardingRoute) -> Bool {
        onboardingDraft.canAdvance(from: route)
    }

    public func completeOnboarding(
        profileService: (any ProfileService)? = nil,
        allowLocalCompletion: Bool = false
    ) async throws {
        let operationID = beginRouteOperation()
        let userId = profile?.id ?? LocalLedger.userId
        guard let completedProfile = onboardingDraft.completedProfile(
            userId: userId,
            name: profile?.name ?? "",
            theme: .system
        ) else {
            throw OnboardingCompletionError.incompleteDraft
        }
        if let input = onboardingDraft.calorieInput, PaceFloor.holds(input) {
            throw OnboardingCompletionError.heldAtFloor
        }

        let savedProfile: Profile
        if let profileService {
            savedProfile = try await profileService.saveProfile(completedProfile)
        } else {
            guard allowLocalCompletion else {
                throw OnboardingCompletionError.missingProfileService
            }
            savedProfile = completedProfile
        }
        guard isCurrentRouteOperation(operationID) else {
            return
        }

        self.profile = savedProfile
        onboardingDraft = OnboardingDraft(profile: savedProfile)
        referenceSetupReturn = nil
        currentDevRoute = nil
        currentDevRouteSeed = nil
        rootDestination = .app(AppRoute(branch: .today))
        bootstrapPhase = .ready
        lastBootstrapFailure = nil
    }

    /// Ready's Start (D1): writes `onboarding = "skipped"`, saves no profile, discards the draft
    /// (its prefilled body values aren't the user's) and opens Today.
    public func skipOnboarding(
        profileService: (any ProfileService)? = nil,
        allowLocalCompletion: Bool = false
    ) async throws {
        let operationID = beginRouteOperation()
        if let profileService {
            try await profileService.markOnboardingSkipped()
        } else if !allowLocalCompletion {
            throw OnboardingCompletionError.missingProfileService
        }
        guard isCurrentRouteOperation(operationID) else {
            return
        }

        onboardingDraft = OnboardingDraft()
        referenceSetupReturn = nil
        currentDevRoute = nil
        currentDevRouteSeed = nil
        rootDestination = .app(AppRoute(branch: .today))
        bootstrapPhase = .ready
        lastBootstrapFailure = nil
    }

    /// Setup from inside the app (D1): a weigh-in, a profile edit or "Set a reference target" on a
    /// diary with no profile. Opens About you as the first screen, with no Welcome beneath it and a
    /// blank draft; leaving it returns to the app route it was opened from. `from` names the branch
    /// on screen when the root route doesn't (Profile pushed over Today).
    public func beginReferenceSetup(from branch: AppBranch? = nil) {
        _ = beginRouteOperation()
        referenceSetupReturn = AppRoute(branch: branch ?? currentAppRoute?.branch ?? .today)
        onboardingDraft = OnboardingDraft()
        rootDestination = .onboarding(.gender)
    }

    /// Back from About you when setup was opened from the app: the app again, nothing saved.
    public func cancelReferenceSetup() {
        guard let back = referenceSetupReturn else { return }
        _ = beginRouteOperation()
        referenceSetupReturn = nil
        onboardingDraft = profile.map(OnboardingDraft.init(profile:)) ?? OnboardingDraft()
        rootDestination = .app(back)
    }

    public func bootstrap(
        settingsStore: any AppSettingsStore,
        profileLoader: any StoredProfileLoading
    ) async {
        let operationID = beginRouteOperation()
        rootDestination = .loading
        bootstrapPhase = .loading
        currentDevRoute = nil
        currentDevRouteSeed = nil

        try? await loadPersistedSettings(from: settingsStore)
        guard isCurrentRouteOperation(operationID) else {
            return
        }

        do {
            let storedProfile = try await profileLoader.storedProfile()
            guard isCurrentRouteOperation(operationID) else {
                return
            }
            let skipped = storedProfile == nil ? ((try? await profileLoader.onboardingSkipped()) ?? false) : false
            guard isCurrentRouteOperation(operationID) else {
                return
            }
            completeBootstrap(profile: storedProfile, skipped: skipped)
        } catch {
            guard isCurrentRouteOperation(operationID) else {
                return
            }
            failBootstrap(.profileLoadFailed)
        }
    }

    /// `skipped`: the ledger says setup was skipped (D1), so a missing profile opens Today, never onboarding.
    public func completeBootstrap(profile: Profile?, skipped: Bool = false) {
        self.profile = profile
        referenceSetupReturn = nil
        currentDevRoute = nil
        currentDevRouteSeed = nil
        bootstrapPhase = .ready
        lastBootstrapFailure = nil

        guard let profile else {
            onboardingDraft = OnboardingDraft()
            rootDestination = skipped ? .app(AppRoute(branch: .today)) : .welcome
            return
        }

        if profile.onboardingComplete {
            onboardingDraft = OnboardingDraft(profile: profile)
            rootDestination = .app(AppRoute(branch: .today))
        } else {
            onboardingDraft = OnboardingDraft(profile: profile)
            rootDestination = .onboarding(.gender)
        }
    }

    private var currentAppRoute: AppRoute? {
        if case .app(let appRoute) = rootDestination {
            return appRoute
        }
        return nil
    }

    private func beginRouteOperation() -> Int {
        routeOperationID += 1
        return routeOperationID
    }

    private func isCurrentRouteOperation(_ operationID: Int) -> Bool {
        routeOperationID == operationID
    }

    private func failBootstrap(_ failure: AppBootstrapFailure) {
        clearProfile(to: .welcome)
        bootstrapPhase = .failed(failure)
        lastBootstrapFailure = failure
    }

    private func clearProfile(to destination: RootDestination) {
        profile = nil
        onboardingDraft = OnboardingDraft()
        currentDevRoute = nil
        currentDevRouteSeed = nil
        rootDestination = destination
    }
}
